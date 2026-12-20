import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../constants/colors.dart';
import '../models/models.dart';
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
          appBar: AppBar(),
          body: const Center(child: Icon(Icons.lock_outline)));
    }
    return ExamList(key: ValueKey(state.teacher?.id), t: state.translate);
  }
}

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
      Text('$entered / $total ${t("examEntered")}',
          style: const TextStyle(fontSize: 13, color: AppColors.textMuted)),
      const SizedBox(height: 7),
      LinearProgressIndicator(
          value: total == 0 ? 0 : entered / total,
          borderRadius: BorderRadius.circular(5),
          color: entered == total ? AppColors.primary : AppColors.secondary,
          backgroundColor: AppColors.border)
    ]);
void _message(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

Future<bool> _confirm(BuildContext context, Translate t, String question,
        String action) async =>
    await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(content: Text(t(question)), actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(t('cancel'))),
              FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(t(action)))
            ])) ??
    false;

class ExamList extends StatefulWidget {
  final Translate t;
  final ExaminationsService api;
  const ExamList(
      {super.key, required this.t, this.api = const ExaminationsService()});
  @override
  State<ExamList> createState() => _ExamListState();
}

class _ExamListState extends State<ExamList> {
  List<AcademicYearItem> years = [];
  String? year;
  List<ExamSummary> items = [];
  bool loading = true, failed = false;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      failed = false;
    });
    try {
      if (years.isEmpty) {
        years = await widget.api.years();
        if (years.isNotEmpty) {
          year = years
              .firstWhere((y) => y.isCurrent, orElse: () => years.first)
              .id;
        }
      }
      if (year != null) items = await widget.api.list(year!);
    } catch (_) {
      failed = true;
    }
    if (mounted) setState(() => loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.t;
    return Scaffold(
        appBar: AppBar(title: Text(t('examinations')), actions: [
          IconButton(
              tooltip: t('examRefresh'),
              onPressed: loading ? null : load,
              icon: const Icon(Icons.refresh))
        ]),
        body: loading
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: load,
                child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(16),
                    children: [
                      if (years.isNotEmpty)
                        _card(Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: DropdownButtonHideUnderline(
                                child: DropdownButton<String>(
                                    isExpanded: true,
                                    value: year,
                                    items: [
                                      for (final y in years)
                                        DropdownMenuItem(
                                            value: y.id, child: Text(y.name))
                                    ],
                                    onChanged: (value) {
                                      year = value;
                                      load();
                                    })))),
                      if (failed)
                        TextButton(onPressed: load, child: Text(t('examRetry')))
                      else if (items.isEmpty)
                        Padding(
                            padding: const EdgeInsets.only(top: 60),
                            child: Column(children: [
                              const Icon(Icons.fact_check_outlined,
                                  color: AppColors.primary, size: 44),
                              const SizedBox(height: 12),
                              Text(t(years.isEmpty ? 'examYears' : 'examNone'),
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
                                    Text(_status(e, t),
                                        style: const TextStyle(
                                            color: AppColors.primary,
                                            fontWeight: FontWeight.w600)),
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

class _ExamReviewState extends State<ExamReview> {
  ExamDetail? exam;
  bool loading = true, submitting = false;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() => loading = true);
    try {
      exam = await widget.api.detail(widget.id);
    } catch (_) {
      exam = null;
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> submit(ExamDetail current) async {
    if (!await _confirm(context, widget.t, 'examConfirm', 'examSubmit') ||
        !mounted) {
      return;
    }
    setState(() => submitting = true);
    try {
      await widget.api.submit(current);
      if (mounted) _message(context, widget.t('examSubmitted'));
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
        appBar: AppBar(title: Text(t('examinations')), actions: [
          IconButton(
              tooltip: t('examRefresh'),
              onPressed: loading || submitting ? null : load,
              icon: const Icon(Icons.refresh))
        ]),
        body: loading
            ? const Center(child: CircularProgressIndicator())
            : e == null
                ? Center(
                    child: TextButton(
                        onPressed: load, child: Text(t('examRetry'))))
                : RefreshIndicator(
                    onRefresh: () async {
                      if (!submitting) await load();
                    },
                    child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(16),
                        children: [
                          Text(e.name,
                              style: Theme.of(context).textTheme.titleLarge),
                          Text(e.section),
                          const SizedBox(height: 6),
                          Text(_status(e, t),
                              style: const TextStyle(
                                  color: AppColors.primary,
                                  fontWeight: FontWeight.w700)),
                          if (e.feedback != null)
                            Container(
                                margin: const EdgeInsets.only(top: 12),
                                decoration: BoxDecoration(
                                    color: AppColors.secondary
                                        .withValues(alpha: 0.13),
                                    borderRadius: BorderRadius.circular(12)),
                                padding: const EdgeInsets.all(12),
                                child: Text(e.feedback!)),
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
                                          : '${t(p.canEdit ? "examEdit" : "examRead")} · ${p.maximum == null ? p.grades.join(", ") : "/ ${p.maximum}"}'),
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
                          if (e.canSubmit) ...[
                            const SizedBox(height: 8),
                            if (e.missing > 0)
                              Text('${t("examMissing")} · ${e.missing}',
                                  textAlign: TextAlign.center),
                            FilledButton.icon(
                                onPressed: e.ready && !submitting
                                    ? () => submit(e)
                                    : null,
                                icon: const Icon(Icons.send_outlined),
                                label: Text(t('examSubmit')))
                          ]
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

class _PaperScreenState extends State<PaperScreen> {
  late ExamDetail exam = widget.exam;
  late ExamPaper paper = widget.paper;
  final edits = <String, String>{};
  final conflicts = <String>{};
  bool saving = false;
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
    FocusScope.of(context).unfocus();
    setState(() => saving = true);
    try {
      final latest = await widget.api.detail(exam.id);
      if (!mounted) return;
      if (latest.revision != exam.revision) {
        final next = latest.papers.where((p) => p.id == paper.id).firstOrNull;
        if (next == null || !next.canEdit || latest.status != 'open') {
          _message(context, widget.t('examChanged'));
          Navigator.pop(context);
          return;
        }
        final old = {for (final m in paper.marks) m.id: m.value};
        for (final m in next.marks) {
          if (edits.containsKey(m.id) && old[m.id] != m.value) {
            if (edits[m.id] == m.value) {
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
        if (conflicts.isNotEmpty) {
          _message(context, widget.t('examChanged'));
          return;
        }
      }
      if (edits.isNotEmpty) await widget.api.save(exam, paper, edits);
      if (mounted) {
        _message(context, widget.t('examSaved'));
        Navigator.pop(context);
      }
    } catch (_) {
      if (mounted) _message(context, widget.t('examFailure'));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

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
    return _card(Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
          if (!editable)
            Text(shown,
                style: const TextStyle(
                    color: AppColors.primary, fontWeight: FontWeight.bold))
          else ...[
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
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                              textInputAction: TextInputAction.next,
                              onChanged: (v) => change(m, v.trim()),
                              decoration: InputDecoration(
                                  isDense: true,
                                  hintText: t('examPending'),
                                  suffixText: '/ ${paper.maximum}',
                                  border: const OutlineInputBorder(),
                                  errorMaxLines: 3,
                                  errorText: paper.accepts(value)
                                      ? null
                                      : t('examInvalid')))
                          : DropdownButtonFormField<String>(
                              key: ValueKey((m.id, value)),
                              initialValue: value,
                              decoration: const InputDecoration(
                                  isDense: true, border: OutlineInputBorder()),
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
                  onSelected: (v) => change(
                      m, v ? 'Absent' : (m.value == 'Absent' ? '' : m.value)),
                  selectedColor: AppColors.secondary.withValues(alpha: 0.22))
            ]),
            if (conflict) ...[
              Text(
                  '${t("examLatest")} · ${m.value.isEmpty ? t("examPending") : m.value}',
                  style: const TextStyle(color: AppColors.destructive)),
              Wrap(children: [
                TextButton(
                    onPressed: () => change(m, m.value),
                    child: Text(t('examDiscard'))),
                TextButton(
                    onPressed: () => change(m, value),
                    child: Text('${t("save")} $shown'))
              ])
            ]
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
            appBar: AppBar(title: Text(paper.name)),
            body: AbsorbPointer(
                absorbing: saving,
                child: Column(children: [
                  Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('${exam.name} · ${exam.section}'),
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
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          itemCount: paper.marks.length,
                          itemBuilder: (_, i) => student(paper.marks[i])))
                ])),
            bottomNavigationBar: editable
                ? SafeArea(
                    child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 8),
                        child: FilledButton.icon(
                            onPressed: valid && edits.isNotEmpty && !saving
                                ? save
                                : null,
                            icon: const Icon(Icons.save_outlined),
                            label: Text(saving ? '…' : t('examSave')))))
                : null));
  }
}
