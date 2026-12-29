import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../constants/colors.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../services/examinations_service.dart';
import '../state/app_state.dart';

typedef Translate = String Function(String);

class ExaminationsScreen extends StatelessWidget {
  const ExaminationsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    if (!state.examinationsEnabled) {
      return Scaffold(
          appBar: _header(state.translate("examinations"), state.teacher?.name),
          body: Center(child: Text(state.translate("examDisabled"))));
    }
    return ExamList(
        key: ValueKey(state.teacher?.id),
        teacher: state.teacher?.name,
        t: state.translate);
  }
}

AppBar _header(String title, String? subtitle, {List<Widget>? actions}) =>
    AppBar(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                  color: Colors.white)),
          if (subtitle != null && subtitle.isNotEmpty)
            Text(subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12, color: Colors.white.withValues(alpha: .85)))
        ]),
        actions: actions);

Widget _badge(ExamSummary e, Translate t) {
  final (color, icon) = switch (e.status) {
    'published' => (AppColors.success, Icons.check_circle_outline),
    'submitted' => (AppColors.secondary, Icons.schedule),
    _ when e.feedback != null => (
        AppColors.secondary,
        Icons.warning_amber_rounded
      ),
    _ => (AppColors.primary, Icons.edit_outlined),
  };
  return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
          color: color.withValues(alpha: .13),
          borderRadius: BorderRadius.circular(12)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, color: color, size: 16),
        const SizedBox(width: 6),
        Flexible(
            child: Text(_status(e, t),
                style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.text,
                    fontWeight: FontWeight.w600)))
      ]));
}

String _scoring(ExamPaper p, Translate t) => p.maximum == null
    ? '${t("examGrade")} · ${p.grades.join(", ")}'
    : '${t("examMax")} · ${p.maximum}';

Widget _footer(String label, IconData icon, VoidCallback? action, bool busy,
        {String? hint}) =>
    SafeArea(
        top: false,
        child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (hint != null)
                    Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(hint, textAlign: TextAlign.center)),
                  FilledButton.icon(
                      style: FilledButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 48),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12))),
                      onPressed: action,
                      icon: busy
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: AppColors.primary))
                          : Icon(icon, size: 19),
                      label: Text(label))
                ])));

String _status(ExamSummary e, Translate t) => t(switch (e.status) {
      'published' => 'examPublished',
      'submitted' => 'examSubmitted',
      _ => e.feedback == null ? 'examOpen' : 'examReturned'
    });
Widget _card(Widget child) => Card(
    color: AppColors.card,
    elevation: 0,
    margin: const EdgeInsets.only(bottom: 10),
    shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.border)),
    child: child);
Widget _progress(int entered, int total, Translate t) =>
    Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(
          '$entered / $total ${t("examEntered")}${entered < total ? " · ${t('examPending')} ${total - entered}" : ""}',
          style: const TextStyle(fontSize: 13, color: AppColors.textMuted)),
      const SizedBox(height: 7),
      LinearProgressIndicator(
          value: total == 0 ? 0 : entered / total,
          borderRadius: BorderRadius.circular(5),
          color: entered == total ? AppColors.primary : AppColors.secondary,
          backgroundColor: AppColors.border)
    ]);
void _message(BuildContext context, String text, {bool success = false}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
        backgroundColor: success ? AppColors.primary : AppColors.destructive,
        content: Text(text)));
}

Future<bool> _confirm(
        BuildContext context, Translate t, String question, String action,
        {String? title}) async =>
    await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: title == null ? null : Text(title),
                content: Text(t(question)),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: Text(t(action == 'examDiscard'
                          ? 'examContinue'
                          : 'cancel'))),
                  FilledButton(
                      style: FilledButton.styleFrom(
                          backgroundColor: action == "examDiscard"
                              ? AppColors.destructive
                              : AppColors.primary),
                      onPressed: () => Navigator.pop(ctx, true),
                      child: Text(t(action)))
                ])) ??
    false;

class ExamList extends StatefulWidget {
  final Translate t;
  final ExaminationsService api;
  final String? teacher;
  const ExamList(
      {super.key,
      this.teacher,
      required this.t,
      this.api = const ExaminationsService()});
  @override
  State<ExamList> createState() => _ExamListState();
}

mixin _RefreshOnResume<T extends StatefulWidget> on State<T> {
  late final AppLifecycleListener _listener;
  void refreshOnResume();
  @override
  void initState() {
    super.initState();
    _listener = AppLifecycleListener(onResume: () {
      if (ModalRoute.of(context)?.isCurrent == true) refreshOnResume();
    });
  }

  @override
  void dispose() {
    _listener.dispose();
    super.dispose();
  }
}

class _ExamListState extends State<ExamList> with _RefreshOnResume<ExamList> {
  @override
  void refreshOnResume() {
    if (!loading) load();
  }

  String? year;
  List<ExamSummary> items = [];
  List<Map<String, dynamic>> timetables = [];
  bool loading = false, failed = false;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (loading) return;
    setState(() {
      loading = true;
      failed = false;
    });
    try {
      final result = await widget.api.loadCurrent();
      year = result.year;
      items = result.exams;
      timetables = result.timetables;
    } catch (_) {
      items = [];
      year = null;
      failed = true;
    }
    if (mounted) setState(() => loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.t;
    return Scaffold(
        backgroundColor: AppColors.background,
        appBar: _header(
            t('examinations'),
            [
              if (widget.teacher != null) widget.teacher!,
              if (year != null) '($year)'
            ].join(' '),
            actions: [
              IconButton(
                  tooltip: t('examRefresh'),
                  onPressed: loading ? null : load,
                  icon: const Icon(LucideIcons.refreshCw, size: 20))
            ]),
        body: loading
            ? const Center(
                child: CircularProgressIndicator(color: AppColors.primary))
            : RefreshIndicator(
                color: AppColors.primary,
                onRefresh: load,
                child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(16),
                    children: [
                      if (!failed)
                        for (final table in timetables)
                          Card(child: ExpansionTile(
                            title: Text("Timetable / ${table['name']}"),
                            subtitle: Text("${table['section']} / IST"),
                            children: [
                              for (final slot in table['slots'] as List)
                                ListTile(
                                  title: Text(slot['name']),
                                  subtitle: Text("${(slot['date'] as String).split('-').reversed.join('-')}   ${slot['start']} - ${slot['end']}"),
                                ),
                              if ((table['instructions'] ?? '').isNotEmpty)
                                Padding(padding: const EdgeInsets.all(12), child: Text(table['instructions'])),
                            ],
                          )),
                      if (failed)
                        TextButton(onPressed: load, child: Text(t('examRetry')))
                      else if (items.isEmpty && timetables.isEmpty)
                        Padding(
                            padding: const EdgeInsets.only(top: 60),
                            child: Column(children: [
                              const Icon(Icons.fact_check_outlined,
                                  color: AppColors.primary, size: 44),
                              const SizedBox(height: 12),
                              Text(t(year == null ? 'examYears' : 'examNone'),
                                  textAlign: TextAlign.center)
                            ]))
                      else
                        for (final e in items)
                          _card(ListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 8),
                              title: Text(e.name,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700)),
                              subtitle: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(e.section),
                                    const SizedBox(height: 6),
                                    _badge(e, t),
                                    if (e.correctionCount > 0)
                                      Text('Corrections due: ${e.correctionCount}'),
                                    const SizedBox(height: 8),
                                    _progress(e.total - e.pending, e.total, t)
                                  ]),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () async {
                                await Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                        builder: (_) => ExamReview(
                                            id: e.id, t: t, api: widget.api)));
                                if (mounted) await load();
                              }))
                    ])));
  }
}

class ExamReview extends StatefulWidget {
  final String id;
  final Translate t;
  final ExaminationsService api;
  const ExamReview(
      {super.key, required this.id, required this.t, required this.api});
  @override
  State<ExamReview> createState() => _ExamReviewState();
}

class _ExamReviewState extends State<ExamReview>
    with _RefreshOnResume<ExamReview> {
  @override
  void refreshOnResume() {
    if (!loading && !submitting) load();
  }

  ExamDetail? exam;
  bool loading = false, submitting = false, unavailable = false;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (loading || submitting) return;
    setState(() => loading = true);
    try {
      unavailable = false;
      exam = await widget.api.detail(widget.id);
    } on ExamUnavailable {
      unavailable = true;
      exam = null;
    } catch (_) {
      exam = null;
    }
    if (mounted) setState(() => loading = false);
  }

  Widget correctionCard(ExamDetail current, Map<String, dynamic> task) {
    final paper = current.papers.firstWhere((p) => p.id == task['paperId']);
    final mark = paper.marks.firstWhere((m) => m.id == task['enrollmentId']);
    final assigned = current.canSubmitCorrection && task['status'] == 'assigned';
    return _card(ListTile(
      title: Text('${mark.name} / ${paper.name}'),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text("Correction ${task['status']} / Original ${task['original']}"),
        if (task['proposed'] != null) Text("Proposed: ${task['proposed']}"),
        Text("${task['kind']} - ${task['reason']}"),
        if (task['feedback'] != null) Text("Feedback: ${task['feedback']}"),
        if (assigned)
          TextButton(
            onPressed: submitting ? null : () => correct(current, paper, mark, task['id']),
            child: const Text('Enter correction'),
          ),
      ]),
    ));
  }

  Future<void> correct(ExamDetail current, ExamPaper paper, StudentMark mark, String id) async {
    var input = '';
    var absent = false;
    final result = await showDialog<String>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (context, update) {
        final value = absent ? 'Absent' : input.trim();
        final unchanged = value == mark.value ||
            (paper.maximum != null && value != 'Absent' &&
             double.tryParse(value) == double.tryParse(mark.value));
        final valid = value.isNotEmpty && paper.accepts(value) && !unchanged;
        return AlertDialog(
          title: Text('${mark.name} / ${paper.name}'),
          scrollable: true,
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('Published: ${mark.value}. The school will review your correction before publication.'),
            if (paper.maximum != null)
              TextField(
                enabled: !absent,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Revised marks / ${paper.maximum}',
                  errorText: value.isNotEmpty && !valid ? 'Enter a different valid mark' : null,
                ),
                onChanged: (v) => update(() => input = v),
              )
            else
              DropdownButton<String>(
                isExpanded: true,
                hint: const Text('Revised grade'),
                value: input.isEmpty ? null : input,
                items: [for (final grade in paper.grades)
                  DropdownMenuItem(value: grade, child: Text(grade))],
                onChanged: absent ? null : (v) => update(() => input = v ?? ''),
              ),
            CheckboxListTile(
              title: const Text('Absent'),
              value: absent,
              onChanged: (v) => update(() => absent = v ?? false),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Cancel')),
            FilledButton(
              onPressed: valid ? () => Navigator.pop(dialog, value) : null,
              child: const Text('Submit for review'),
            ),
          ],
        );
      }),
    );
    if (!mounted || result == null || submitting) return;
    setState(() => submitting = true);
    try {
      await widget.api.submitCorrection(current, id, result);
      if (mounted) _message(context, 'Correction submitted for review', success: true);
    } catch (_) {
      if (mounted) _message(context, widget.t('examFailure'));
    }
    if (mounted) {
      setState(() => submitting = false);
      await load();
    }
  }

  Future<void> submit(ExamDetail current) async {
    if (submitting || loading) return;
    if (!await _confirm(context, widget.t, 'examConfirm', 'examSubmit',
            title: '${current.name} · ${current.section}') ||
        !mounted) {
      return;
    }
    setState(() => submitting = true);
    try {
      await widget.api.submit(current);
      if (mounted) _message(context, widget.t('examSubmitted'), success: true);
    } catch (_) {
      if (mounted) _message(context, widget.t('examFailure'));
    }
    if (mounted) {
      setState(() => submitting = false);
      await load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final e = exam;
    final t = widget.t;
    return Scaffold(
        backgroundColor: AppColors.background,
        bottomNavigationBar: !loading && e != null && e.canSubmit
            ? _footer(t('examSubmit'), Icons.send_outlined,
                e.ready && !submitting ? () => submit(e) : null, submitting,
                hint:
                    e.missing > 0 ? '${t("examMissing")} · ${e.missing}' : null)
            : null,
        appBar: _header(e?.name ?? t('examinations'), e?.section, actions: [
          IconButton(
              tooltip: t('examRefresh'),
              onPressed: loading || submitting ? null : load,
              icon: const Icon(LucideIcons.refreshCw, size: 20))
        ]),
        body: loading
            ? const Center(
                child: CircularProgressIndicator(color: AppColors.primary))
            : e == null
                ? Center(
                    child: unavailable
                        ? Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(t("examUnavailable"),
                                textAlign: TextAlign.center))
                        : TextButton(
                            onPressed: load, child: Text(t('examRetry'))))
                : RefreshIndicator(
                    color: AppColors.primary,
                    onRefresh: () async {
                      if (!submitting) await load();
                    },
                    child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(16),
                        children: [
                          _badge(e, t),
                          for (final task in e.corrections)
                            correctionCard(e, task),
                          const SizedBox(height: 12),
                          Builder(builder: (_) {
                            final total = e.papers
                                .fold<int>(0, (n, p) => n + p.marks.length);
                            return _progress(total - e.missing, total, t);
                          }),
                          if (e.feedback != null)
                            Container(
                                margin: const EdgeInsets.only(top: 12),
                                decoration: BoxDecoration(
                                    color: AppColors.secondary
                                        .withValues(alpha: 0.13),
                                    borderRadius: BorderRadius.circular(12)),
                                padding: const EdgeInsets.all(12),
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(t('examFeedback'),
                                          style: const TextStyle(
                                              fontWeight: FontWeight.bold)),
                                      Text(e.feedback!)
                                    ])),
                          const SizedBox(height: 16),
                          for (final p in e.papers)
                            _card(ListTile(
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 8),
                                title: Text(p.name,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w600)),
                                subtitle: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(p.marks.isEmpty
                                          ? t('examNoStudents')
                                          : '${t(p.canEdit ? "examEdit" : "examRead")} · ${_scoring(p, t)}'),
                                      if (p.marks.isNotEmpty) ...[
                                        const SizedBox(height: 8),
                                        _progress(p.marks.length - p.missing,
                                            p.marks.length, t)
                                      ]
                                    ]),
                                trailing: Icon(
                                    p.canEdit
                                        ? Icons.edit_outlined
                                        : Icons.visibility_outlined,
                                    color: AppColors.primary),
                                onTap: submitting || p.marks.isEmpty
                                    ? null
                                    : () async {
                                        await Navigator.push(
                                            context,
                                            MaterialPageRoute(
                                                builder: (_) => PaperScreen(
                                                    exam: e,
                                                    paper: p,
                                                    t: t,
                                                    api: widget.api)));
                                        if (mounted) await load();
                                      })),
                        ])));
  }
}

class PaperScreen extends StatefulWidget {
  final ExamDetail exam;
  final ExamPaper paper;
  final Translate t;
  final ExaminationsService api;
  const PaperScreen(
      {super.key,
      required this.exam,
      required this.paper,
      required this.t,
      required this.api});
  @override
  State<PaperScreen> createState() => _PaperScreenState();
}

class _PaperScreenState extends State<PaperScreen>
    with _RefreshOnResume<PaperScreen> {
  bool checking = false;
  @override
  Future<void> refreshOnResume() async {
    if (saving || unavailable || checking) return;
    setState(() => checking = true);
    try {
      final latest = await widget.api.detail(exam.id);
      if (!mounted || saving || unavailable) return;
      final next = latest.papers.where((p) => p.id == paper.id).firstOrNull;
      setState(() {
        if (next == null || (edits.isNotEmpty && (!next.canEdit ||
            latest.status != 'open' ||
            !next.marks.map((m) => m.id).toSet().containsAll(edits.keys)))) {
          unavailable = true;
        } else if (edits.isEmpty) {
          exam = latest;
          paper = next;
        } else if (latest.revision != exam.revision) {
          _message(context, widget.t('examChanged'));
        }
      });
    } on ExamUnavailable {
      if (mounted) setState(() => unavailable = true);
    } catch (_) {
      // Preserve the local draft on connectivity loss. Save rechecks access.
      if (mounted) _message(context, widget.t('examStale'));
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  late ExamDetail exam = widget.exam;
  late ExamPaper paper = widget.paper;
  final edits = <String, String>{};
  final conflicts = <String>{};
  bool saving = false, unavailable = false;
  final nodes = <String, FocusNode>{};
  FocusNode node(String id) => nodes.putIfAbsent(id, () => FocusNode());
  @override
  void dispose() {
    for (final n in nodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  Future<void> nextMark(StudentMark m) async {
    final next = paper.marks
        .skipWhile((row) => row.id != m.id)
        .skip(1)
        .where((row) => current(row) != 'Absent')
        .firstOrNull;
    if (next == null) {
      FocusScope.of(context).unfocus();
      return;
    }
    final target = node(next.id);
    // A long run of absences can place the next field outside the built rows.
    final scrollable = node(m.id).context;
    if (target.context == null && scrollable != null) {
      final position = Scrollable.of(scrollable).position;
      for (var i = 0;
          i < paper.marks.length &&
              target.context == null &&
              position.extentAfter > 0 &&
              position.viewportDimension > 0;
          i++) {
        position.jumpTo((position.pixels + position.viewportDimension * .75)
            .clamp(0.0, position.maxScrollExtent));
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted ||
            unavailable ||
            !editable ||
            position.context.notificationContext?.mounted != true) {
          return;
        }
      }
    }
    target.requestFocus();
    if (target.context != null) {
      await Scrollable.ensureVisible(target.context!, alignment: .3);
    }
  }

  bool get editable => exam.status == 'open' && paper.canEdit;
  String current(StudentMark m) => edits[m.id] ?? m.value;
  void change(StudentMark m, String value) {
    setState(() {
      conflicts.remove(m.id);
      if (value == m.value) {
        edits.remove(m.id);
      } else {
        edits[m.id] = value;
      }
    });
  }

  // A different subject can advance the same section revision. Keep local edits
  // and require a fresh decision for any student changed by another teacher.
  Future<void> save() async {
    if (saving || checking || unavailable || !editable || edits.isEmpty || conflicts.isNotEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() => saving = true);
    try {
      final latest = await widget.api.detail(exam.id);
      if (!mounted) return;
      final next = latest.papers.where((p) => p.id == paper.id).firstOrNull;
      if (next == null || !next.canEdit || latest.status != 'open') {
        setState(() => unavailable = true);
        return;
      }
      final old = {for (final m in paper.marks) m.id: m.value};
      final active = next.marks.map((m) => m.id).toSet();
      final changedRoster = active.length != old.length || !active.containsAll(old.keys);
      if (edits.keys.any((id) => !active.contains(id))) {
        setState(() => unavailable = true);
        return;
      }
      for (final m in next.marks) {
        if (edits.containsKey(m.id) && old[m.id] != m.value) {
          final value = edits[m.id]!;
          if (value == m.value || (next.maximum != null &&
              num.tryParse(value) != null && num.tryParse(value) == num.tryParse(m.value))) {
            edits.remove(m.id);
          } else {
            conflicts.add(m.id);
          }
        }
      }
      setState(() {
        exam = latest;
        paper = next;
      });
      if (changedRoster || conflicts.isNotEmpty || !edits.values.every(next.accepts)) {
        _message(context, widget.t('examChanged'));
        return;
      }
      if (edits.isNotEmpty) await widget.api.save(exam, paper, edits);
      if (mounted) {
        _message(context, widget.t('examSaved'), success: true);
        Navigator.pop(context);
      }
    } on ExamUnavailable {
      if (mounted) setState(() => unavailable = true);
    } catch (_) {
      if (mounted) _message(context, widget.t('examFailure'));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  static const _inputBorder = OutlineInputBorder(
      borderRadius: BorderRadius.all(Radius.circular(12)),
      borderSide: BorderSide(color: AppColors.border));
  Widget student(StudentMark m) {
    final t = widget.t;
    final value = current(m);
    final absent = value == 'Absent';
    final conflict = conflicts.contains(m.id);
    final label = [if (m.roll != null) '${m.roll}.', m.name].join(' ');
    final shown = value.isEmpty
        ? t('examPending')
        : absent
            ? t('absent')
            : value;
    if (!editable) {
      return Container(
          color: AppColors.card,
          child: Column(children: [
            ListTile(
                dense: true,
                title: Text(label),
                trailing: Text(
                    absent || value.isEmpty || paper.maximum == null
                        ? shown
                        : '$shown / ${paper.maximum}',
                    style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: absent || value.isEmpty
                            ? AppColors.textMuted
                            : AppColors.primary))),
            const Divider(height: 1, color: AppColors.border)
          ]));
    }
    return _card(Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
                child: absent
                    ? Text(t('absent'),
                        style: const TextStyle(color: AppColors.textMuted))
                    : paper.maximum != null
                        ? TextFormField(
                            key: ValueKey((m.id, exam.revision, conflict)),
                            initialValue: value,
                            focusNode: node(m.id),
                            onEditingComplete: () => nextMark(m),
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            textInputAction: TextInputAction.next,
                            onChanged: (v) => change(m, v.trim()),
                            decoration: InputDecoration(
                                isDense: true,
                                hintText: t('examPending'),
                                suffixText: '/ ${paper.maximum}',
                                border: _inputBorder,
                                enabledBorder: _inputBorder,
                                errorMaxLines: 3,
                                errorText: paper.accepts(value)
                                    ? null
                                    : t('examInvalid')))
                        : DropdownButtonFormField<String>(
                            key: ValueKey((m.id, value)),
                            initialValue: value,
                            decoration: const InputDecoration(
                                isDense: true,
                                border: _inputBorder,
                                enabledBorder: _inputBorder),
                            isExpanded: true,
                            items: [
                              DropdownMenuItem(
                                  value: '', child: Text(t('examPending'))),
                              for (final grade in paper.grades)
                                DropdownMenuItem(
                                    value: grade, child: Text(grade))
                            ],
                            onChanged: (v) => change(m, v ?? ''))),
            const SizedBox(width: 10),
            FilterChip(
                label: Text(t('absent')),
                selected: absent,
                checkmarkColor: AppColors.text,
                side: BorderSide(
                    color: absent ? AppColors.secondary : AppColors.border),
                onSelected: (v) => change(
                    m, v ? 'Absent' : (m.value == 'Absent' ? '' : m.value)),
                selectedColor: AppColors.secondary.withValues(alpha: 0.22))
          ]),
          if (conflict) ...[
            Text(
                '${t("examLatest")} · ${m.value.isEmpty ? t("examPending") : m.value == "Absent" ? t("absent") : m.value}\n${t("examMine")} · $shown',
                style: const TextStyle(color: AppColors.destructive)),
            Wrap(children: [
              TextButton(
                  onPressed: () => change(m, m.value),
                  child: Text(t('examUseSaved'))),
              TextButton(
                  onPressed: () => change(m, value), child: Text(t('examKeep')))
            ])
          ]
        ])));
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.t;
    final valid = conflicts.isEmpty && edits.values.every(paper.accepts);
    return PopScope(
        canPop: edits.isEmpty && !saving,
        onPopInvokedWithResult: (didPop, result) async {
          if (!didPop &&
              !saving &&
              await _confirm(context, t, 'examUnsaved', 'examDiscard') &&
              context.mounted) {
            Navigator.pop(context);
          }
        },
        child: Scaffold(
            backgroundColor: AppColors.background,
            appBar: _header(paper.name, '${exam.section} · ${exam.name}'),
            bottomNavigationBar: editable && !unavailable
                ? _footer(
                    saving
                        ? t('examSaving')
                        : t(paper.maximum == null ? 'examSaveGrades' : 'examSave'),
                    Icons.save_outlined,
                    valid && edits.isNotEmpty && !saving && !checking ? save : null,
                    saving)
                : null,
            body: unavailable
                ? Center(
                    child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(t("examUnavailable"),
                            textAlign: TextAlign.center)))
                : AbsorbPointer(
                    absorbing: saving,
                    child: Column(children: [
                      Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                    '${editable ? t("examEdit") : t("examRead")} · ${_scoring(paper, t)}',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w600)),
                                const SizedBox(height: 8),
                                _progress(
                                    paper.marks
                                        .where((m) =>
                                            current(m).isNotEmpty &&
                                            paper.accepts(current(m)))
                                        .length,
                                    paper.marks.length,
                                    t)
                              ])),
                      Expanded(
                          child: ListView.builder(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 16),
                              itemCount: paper.marks.length,
                              itemBuilder: (_, i) => student(paper.marks[i]))),
                    ]))));
  }
}
