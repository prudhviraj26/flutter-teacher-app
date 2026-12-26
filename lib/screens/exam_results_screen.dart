import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import '../constants/colors.dart';
import '../models/marksheet.dart';
import '../services/api_service.dart';
import '../services/exam_results_service.dart';
import '../state/app_state.dart';
import '../utils/date_formatter.dart';
import '../widgets/class_selector_dropdown.dart';

typedef _Translate = String Function(String);
const _accent = AppColors.secondary;

class ExamResultsScreen extends StatelessWidget {
  const ExamResultsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final teacher = state.teacher;
    final t = state.translate;
    if (!state.examinationsEnabled || teacher == null) {
      return Scaffold(
          appBar: _header(t('examResults'), ''),
          body: Center(child: Text(t('examDisabled'))));
    }
    return ResultsRosterScreen(
        key: ValueKey((teacher.id, teacher.designation)),
        teacher: teacher.name,
        classTeacher: teacher.designation == 'Class Teacher',
        t: t);
  }
}

AppBar _header(String title, String subtitle,
        {List<Widget>? actions, PreferredSizeWidget? bottom}) =>
    AppBar(
        backgroundColor: _accent,
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold)),
          if (subtitle.isNotEmpty)
            Text(subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 12))
        ]),
        actions: actions,
        bottom: bottom);

Widget _notice(String message) =>
    ListView(padding: const EdgeInsets.all(20), children: [
      Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: .09),
              borderRadius: BorderRadius.circular(14),
              border:
                  Border.all(color: AppColors.primary.withValues(alpha: .25))),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.info_outline, color: AppColors.primary, size: 22),
            const SizedBox(width: 12),
            Expanded(
                child: Text(message,
                    style: TextStyle(
                        fontSize: 13,
                        height: 1.4,
                        color: Colors.teal.shade900,
                        fontWeight: FontWeight.w500)))
          ]))
    ]);

Widget _refresh(_Translate t, VoidCallback? load) => IconButton(
    tooltip: t('examRefresh'),
    icon: const Icon(LucideIcons.refreshCw, size: 20),
    onPressed: load);
const _loading = Center(child: CircularProgressIndicator(color: _accent));
Widget _retry(_Translate t, VoidCallback load) =>
    Center(child: TextButton(onPressed: load, child: Text(t('examRetry'))));
Widget _empty(String message) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 60, 16, 16),
    child: Column(children: [
      const Icon(Icons.assessment_outlined, color: _accent, size: 44),
      const SizedBox(height: 12),
      Text(message,
          textAlign: TextAlign.center,
          style: const TextStyle(color: AppColors.textMuted))
    ]));
final _shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(16),
    side: const BorderSide(color: AppColors.border));

class ResultsRosterScreen extends StatefulWidget {
  final String teacher;
  final bool classTeacher;
  final String Function(String) t;
  final ExamResultsService api;
  const ResultsRosterScreen(
      {super.key,
      required this.teacher,
      required this.classTeacher,
      required this.t,
      this.api = const ExamResultsService()});
  @override
  State<ResultsRosterScreen> createState() => _RosterState();
}

class _RosterState extends State<ResultsRosterScreen> {
  final search = TextEditingController();
  final scroll = ScrollController();
  late final AppLifecycleListener lifecycle;
  ResultRoster? roster;
  bool searching = false,
      loading = false,
      denied = false,
      refreshOnReturn = false;
  String section = '';
  int request = 0;
  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onResume: () {
      if (ModalRoute.of(context)?.isCurrent == true) {
        load();
      } else {
        refreshOnReturn = true;
      }
    });
    load();
  }

  @override
  void dispose() {
    lifecycle.dispose();
    search.dispose();
    scroll.dispose();
    super.dispose();
  }

  void resetScroll() {
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  Future<void> load() async {
    if (!widget.classTeacher) return;
    final version = ++request;
    final old = roster;
    setState(() {
      loading = true;
      denied = false;
    });
    ResultRoster? next;
    bool forbidden = false;
    try {
      next = await widget.api.roster();
    } on ApiResponseException catch (e) {
      forbidden = e.statusCode == 403;
    } catch (_) {
      next = null;
    }
    if (!mounted || version != request) return;
    setState(() {
      if (next == null ||
          next.yearId != old?.yearId ||
          next.sections.isEmpty ||
          (section.isNotEmpty && !next.sections.containsKey(section))) {
        section = '';
        search.clear();
        searching = false;
        resetScroll();
      }
      if (next != null && next.sections.length <= 1) section = '';
      denied = forbidden;
      roster = next;
      loading = false;
    });
  }

  Future<void> open(ResultStudent student, ResultRoster data) async {
    final changed = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
            builder: (_) => _StudentResults(
                student: student,
                year: data.year!,
                yearId: data.yearId!,
                t: widget.t,
                api: widget.api)));
    if (mounted && (changed == true || refreshOnReturn)) {
      refreshOnReturn = false;
      await load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.t;
    final data = roster;
    final restricted = !widget.classTeacher ||
        denied ||
        (!loading && data?.year != null && data!.sections.isEmpty);
    final canFilter =
        !restricted && !loading && data != null && data.sections.isNotEmpty;
    final multiple = canFilter && data.sections.length > 1;
    final subtitle = [
      if (canFilter && !multiple)
        data.sections.values.first
      else
        widget.teacher,
      if (data?.year != null) '(${data!.year})'
    ].join(' ');
    final query = search.text.trim().toLowerCase();
    final students = canFilter
        ? data.students
            .where((s) =>
                (section.isEmpty || s.sectionId == section) &&
                (query.isEmpty ||
                    s.name.toLowerCase().contains(query) ||
                    (s.roll?.toString().contains(query) ?? false)))
            .toList()
        : <ResultStudent>[];
    return Scaffold(
        backgroundColor: AppColors.background,
        appBar: _header(t('examResults'), subtitle,
            actions: [
              if (canFilter)
                IconButton(
                    tooltip: t(searching ? 'close' : 'search'),
                    icon: Icon(searching ? LucideIcons.x : LucideIcons.search,
                        size: 20),
                    onPressed: () => setState(() {
                          searching = !searching;
                          search.clear();
                          resetScroll();
                        })),
              if (!restricted) _refresh(t, loading ? null : load)
            ],
            bottom: multiple
                ? PreferredSize(
                    preferredSize: const Size.fromHeight(48),
                    child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                        child: Row(children: [
                          Expanded(
                              child: Text(t('assignedClass'),
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w600,
                                      fontSize: 12))),
                          Flexible(
                              child: ClassSelectorDropdown(
                                  classes: ['', ...data.sections.keys],
                                  labels: {'': t('all'), ...data.sections},
                                  selectedClass: section,
                                  accentColor: _accent,
                                  onChanged: (id) => setState(() {
                                        section = id;
                                        resetScroll();
                                      })))
                        ])))
                : null),
        body: restricted
            ? _notice(t('resultsNote'))
            : loading
                ? _loading
                : data == null
                    ? _retry(t, load)
                    : Column(children: [
                        if (searching)
                          Padding(
                              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                              child: TextField(
                                  controller: search,
                                  autofocus: true,
                                  decoration: InputDecoration(
                                      hintText: t('searchStudents'),
                                      prefixIcon: const Icon(LucideIcons.search,
                                          size: 18),
                                      filled: true,
                                      fillColor: AppColors.card,
                                      focusedBorder: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(12),
                                          borderSide: const BorderSide(
                                              color: _accent))),
                                  onChanged: (_) => setState(resetScroll))),
                        Expanded(
                            child: RefreshIndicator(
                                color: _accent,
                                onRefresh: load,
                                child: ListView.builder(
                                    controller: scroll,
                                    physics:
                                        const AlwaysScrollableScrollPhysics(),
                                    padding: const EdgeInsets.all(16),
                                    itemCount: students.isEmpty
                                        ? 1
                                        : students.length + 1,
                                    itemBuilder: (_, i) {
                                      if (students.isEmpty) {
                                        return _empty(t(data.year == null
                                            ? 'examYears'
                                            : query.isEmpty
                                                ? 'resultsNoStudents'
                                                : 'resultsNoMatch'));
                                      }
                                      if (i == 0) {
                                        return Padding(
                                            padding: const EdgeInsets.only(
                                                bottom: 12),
                                            child: Text(
                                                '${t("students")} (${students.length})',
                                                style: const TextStyle(
                                                    fontWeight:
                                                        FontWeight.w600)));
                                      }
                                      final student = students[i - 1];
                                      return Card(
                                          color: AppColors.card,
                                          margin:
                                              const EdgeInsets.only(bottom: 10),
                                          shape: _shape,
                                          elevation: 0,
                                          child: ListTile(
                                              onTap: () => open(student, data),
                                              shape: _shape,
                                              leading: CircleAvatar(
                                                  radius: 18,
                                                  backgroundColor: _accent
                                                      .withValues(alpha: .15),
                                                  foregroundColor:
                                                      AppColors.text,
                                                  child: Text(student.roll?.toString().padLeft(2, '0') ?? '–',
                                                      style: const TextStyle(
                                                          fontSize: 13,
                                                          fontWeight: FontWeight
                                                              .bold))),
                                              title: Text(student.name,
                                                  style: const TextStyle(
                                                      fontSize: 14,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: AppColors.text)),
                                              subtitle:
                                                  multiple && section.isEmpty ? Text(student.section, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)) : null,
                                              trailing: const Icon(LucideIcons.chevronRight, size: 18, color: AppColors.textMuted)));
                                    })))
                      ]));
  }
}

class _StudentResults extends StatefulWidget {
  const _StudentResults(
      {required this.student,
      required this.year,
      required this.yearId,
      required this.api,
      required this.t});
  final ResultStudent student;
  final String year, yearId;
  final ExamResultsService api;
  final _Translate t;
  @override
  State<_StudentResults> createState() => _StudentResultsState();
}

class _StudentResultsState extends State<_StudentResults> {
  late final AppLifecycleListener lifecycle;
  bool loading = true;
  int request = 0;
  List<Marksheet>? sheets;
  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onResume: load);
    load();
  }

  @override
  void dispose() {
    lifecycle.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final version = ++request;
    setState(() {
      loading = true;
      sheets = null;
    });
    try {
      final data = await widget.api.results(widget.student, widget.yearId);
      if (!mounted || version != request) return;
      if (data == null) {
        returnToRoster();
        return;
      }
      sheets = data;
    } on ApiResponseException catch (e) {
      if ([403, 404].contains(e.statusCode) && mounted && version == request) {
        returnToRoster();
        return;
      }
    } catch (_) {
      if (version != request) return;
      sheets = null;
    }
    if (mounted && version == request) setState(() => loading = false);
  }

  void returnToRoster() {
    if (ModalRoute.of(context)?.isCurrent == true) Navigator.pop(context, true);
  }

  Widget row(String label, String value,
      {bool emphasis = false, String? note}) {
    final style = TextStyle(
        color: AppColors.text,
        fontSize: 13,
        fontWeight: emphasis ? FontWeight.bold : FontWeight.w500);
    return Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
        decoration: BoxDecoration(
            color: emphasis ? _accent.withValues(alpha: .11) : AppColors.card,
            border: const Border(top: BorderSide(color: AppColors.border))),
        child: Row(children: [
          Expanded(flex: 3, child: Text(label, style: style)),
          const SizedBox(width: 8),
          Expanded(
              flex: 2,
              child:
                  Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(value, textAlign: TextAlign.end, style: style),
                if (note != null)
                  Text(note,
                      textAlign: TextAlign.end,
                      style: const TextStyle(
                          color: AppColors.destructive, fontSize: 11))
              ]))
        ]));
  }

  Widget card(Marksheet sheet) {
    final t = widget.t;
    return Card(
        key: ValueKey(sheet.id),
        elevation: 0,
        margin: const EdgeInsets.only(bottom: 12),
        shape: _shape,
        color: AppColors.card,
        clipBehavior: Clip.antiAlias,
        child: ExpansionTile(
            initiallyExpanded: false,
            shape: const Border(),
            collapsedShape: const Border(),
            iconColor: _accent,
            collapsedIconColor: AppColors.textMuted,
            title: Text(sheet.name,
                style: const TextStyle(
                    color: AppColors.text,
                    fontWeight: FontWeight.bold,
                    fontSize: 15)),
            subtitle: Text(
                [
                  if (sheet.section.replaceAll(' · ', ' ').trim() !=
                      widget.student.section)
                    sheet.section,
                  '${t("published")} · ${DateFormatter.formatDisplayDate(sheet.publishedAt)}'
                ].join('\n'),
                style:
                    const TextStyle(fontSize: 12, color: AppColors.textMuted)),
            children: [
              row(t('subject'), t('resultValue'), emphasis: true),
              for (final subject in sheet.subjects)
                row(
                    subject.name,
                    subject.absent
                        ? t('absent')
                        : subject.maximum == null
                            ? subject.value
                            : '${subject.value} / ${subject.maximum}',
                    note: subject.belowPass ? t('resultBelowPass') : null),
              if (sheet.total != null)
                row(t('resultTotal'), sheet.total!, emphasis: true)
              else if (sheet.subjects.any((s) => s.absent && s.maximum != null))
                Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(t('resultNoTotal'),
                        style: const TextStyle(color: AppColors.textMuted)))
            ]));
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.t;
    return Scaffold(
        backgroundColor: AppColors.background,
        appBar: _header(t('examResults'),
            '${widget.student.section} • ${widget.student.name} (${widget.year})',
            actions: [_refresh(t, loading ? null : load)]),
        body: loading
            ? _loading
            : sheets == null
                ? _retry(t, load)
                : RefreshIndicator(
                    color: _accent,
                    onRefresh: load,
                    child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(16),
                        children: [
                          if (sheets!.isEmpty)
                            _empty(t('resultsEmpty'))
                          else
                            for (final sheet in sheets!) card(sheet)
                        ])));
  }
}
