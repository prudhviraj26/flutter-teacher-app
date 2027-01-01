import 'package:flutter/material.dart';
import '../services/api_service.dart';
import '../state/app_state.dart';

const _offset = Duration(hours: 5, minutes: 30);
String _label(DateTime utc) {
  final d = utc.toUtc().add(_offset);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year}  ${two(d.hour)}:${two(d.minute)} IST';
}

class ScheduleField extends StatelessWidget {
  final DateTime? value;
  final ValueChanged<DateTime?>? onChange;
  const ScheduleField({super.key, required this.value, required this.onChange});

  Future<void> _pick(BuildContext context) async {
    final now = DateTime.now().toUtc().add(_offset);
    final initial = (value ?? DateTime.now().add(const Duration(hours: 1))).toUtc().add(_offset);
    final start = initial.isBefore(now) ? now : initial;
    final date = await showDatePicker(context: context, firstDate: now, initialDate: start,
      lastDate: DateTime(start.year + 2), helpText: 'Schedule date (IST)');
    if (date == null || !context.mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(start), helpText: 'Send time (IST)');
    if (time == null || !context.mounted) return;
    final result = DateTime.utc(date.year, date.month, date.day, time.hour, time.minute).subtract(_offset);
    if (!result.isAfter(DateTime.now())) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Choose a future time in IST')));
      return;
    }
    onChange?.call(result);
  }

  @override
  Widget build(BuildContext context) => Row(children: [
    Expanded(child: TextButton.icon(icon: const Icon(Icons.schedule),
      onPressed: onChange == null ? null : () => _pick(context),
      label: Text(value == null ? 'Schedule for later' : _label(value!)))),
    if (value != null && onChange != null) IconButton(tooltip: 'Send immediately instead',
      onPressed: () => onChange!(null), icon: const Icon(Icons.close)),
  ]);
}

class ScheduledAnnouncements extends StatefulWidget {
  final AppState state;
  const ScheduledAnnouncements({super.key, required this.state});
  @override
  State<ScheduledAnnouncements> createState() => _ScheduledAnnouncementsState();
}

class _ScheduledAnnouncementsState extends State<ScheduledAnnouncements> {
  late final int scope = widget.state.academicContext;
  late Future<List<Map<String, dynamic>>> items = load();
  bool get current => mounted && scope == widget.state.academicContext;

  Future<List<Map<String, dynamic>>> load() async {
    final staff = widget.state.teacher?.id;
    if (staff == null || staff.isEmpty) throw StateError('No teacher');
    final rows = <Map<String,dynamic>>[];
    for (var page = 1; current; page++) {
      final data = await ApiService.get('/communication/broadcasts?status=scheduled&staffId=$staff&page=$page&pageSize=50');
      if (!current) return [];
      final batch = (data['items'] as List).cast<Map<String,dynamic>>();
      rows.addAll(batch.where((r) => r['composedByStaffId'] == staff && r['status'] == 'scheduled'));
      if (batch.isEmpty || page * 50 >= (data['total'] as int)) break;
    }
    rows.sort((a,b) => (a['scheduledFor'] as String).compareTo(b['scheduledFor']));
    return rows;
  }

  void refresh() => setState(() => items = load());

  Future<void> manage(Map<String,dynamic> item, bool cancel) async {
    if (!current) return;
    final result = await showDialog<bool>(context: context, barrierDismissible: false,
      builder: (_) => _ScheduleEditor(item: item, cancel: cancel, current: () => current));
    if (current && result == true) refresh();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Scheduled announcements'), actions: [
      IconButton(tooltip: 'Refresh', onPressed: refresh, icon: const Icon(Icons.refresh))]),
    body: ListenableBuilder(listenable: widget.state, builder: (_, __) => !current
      ? const Center(child: Text('School changed. Reopen this screen.'))
      : FutureBuilder<List<Map<String,dynamic>>>(future: items, builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
        if (snapshot.hasError) return Center(child: TextButton(onPressed: refresh, child: const Text('Could not load schedules. Retry')));
        final rows = snapshot.requireData;
        if (rows.isEmpty) return const Center(child: Text('No scheduled announcements'));
        return ListView.builder(padding: const EdgeInsets.all(12), itemCount: rows.length, itemBuilder: (_, i) {
          final item = rows[i];
          return Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(
            crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(item['title'], style: Theme.of(context).textTheme.titleMedium),
              Text(_label(DateTime.parse(item['scheduledFor']))),
              Text(item['targetSectionName'] ?? item['targetType']),
              const SizedBox(height: 8), Text(item['body']),
              Wrap(children: [
                TextButton(onPressed: () => manage(item, false), child: const Text('Edit schedule')),
                TextButton(onPressed: () => manage(item, true), child: const Text('Cancel announcement')),
              ]),
            ])));
        });
      })));
}

class _ScheduleEditor extends StatefulWidget {
  final Map<String,dynamic> item;
  final bool cancel;
  final bool Function() current;
  const _ScheduleEditor({required this.item, required this.cancel, required this.current});
  @override
  State<_ScheduleEditor> createState() => _ScheduleEditorState();
}

class _ScheduleEditorState extends State<_ScheduleEditor> {
  late String title = widget.item['title'];
  late String body = widget.item['body'];
  late DateTime time = DateTime.parse(widget.item['scheduledFor']);
  bool busy = false;
  String? error;
  Future<void> submit() async {
    if (busy || !widget.current()) return;
    if (!widget.cancel && (title.trim().isEmpty || body.trim().isEmpty || !time.isAfter(DateTime.now()))) {
      setState(() => error = 'Enter a title, message and future send time.');
      return;
    }
    setState(() => busy = true);
    final path = '/communication/broadcasts/${widget.item['id']}';
    try {
      if (widget.cancel) {
        await ApiService.post('$path/cancel', {'reason': 'Cancelled by teacher'});
      } else {
        await ApiService.patch(path, {'title': title.trim(), 'body': body.trim(), 'scheduledFor': time.toUtc().toIso8601String()});
      }
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) setState(() { busy = false; error = 'Could not confirm the change. Refresh your schedules.'; });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.cancel ? 'Cancel announcement?' : 'Edit schedule'),
    content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
      if (widget.cancel) Text('Cancel the scheduled delivery of "$title"?') else ...[
        TextFormField(initialValue: title, enabled: !busy, maxLength: 200, onChanged: (v) => title = v, decoration: const InputDecoration(labelText: 'Title')),
        TextFormField(initialValue: body, enabled: !busy, maxLines: 5, onChanged: (v) => body = v, decoration: const InputDecoration(labelText: 'Message')),
        ListTile(contentPadding: EdgeInsets.zero, title: Text(_label(time)), trailing: const Icon(Icons.schedule),
          onTap: busy ? null : () async {
            await ScheduleField(value: time, onChange: (v) { if (mounted && v != null) setState(() => time = v); })._pick(context);
          }),
      ],
      if (error != null) Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
    ])),
    actions: [
      TextButton(onPressed: busy ? null : () => Navigator.pop(context), child: const Text('Back')),
      FilledButton(onPressed: busy ? null : submit, child: Text(widget.cancel ? 'Confirm cancellation' : 'Save changes')),
    ]);
}
