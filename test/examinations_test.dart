import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_teacher_app/screens/examinations_screen.dart';
import 'package:school_teacher_app/services/examinations_service.dart';

ExamDetail data(
        {int revision = 1,
        String? score,
        bool editable = true,
        bool grades = false,
        bool lead = false,
        String status = 'open'}) =>
    ExamDetail({
      'id': 'exam',
      'name': 'Term 1',
      'revision': revision,
      'section': {
        'class': {'name': 'Grade 1'},
        'name': 'A'
      },
      'status': status,
      'canSubmit': lead,
      'papers': [
        {
          'id': 'p',
          'name': 'English',
          'maximum': grades ? null : 40,
          'grades': grades ? ['A', 'B'] : [],
          'canEdit': editable,
          'marks': [
            {
              'enrollmentId': 's',
              'value': score,
              'enrollment': {
                'rollNumber': 1,
                'student': {'firstName': 'Sam'}
              }
            }
          ]
        }
      ]
    });

class FakeApi extends ExaminationsService {
  int writes = 0;
  Completer<void>? pending;
  bool interrupt = false;
  ExamDetail current = data();
  Map<String, String>? saved;
  int? version;
  bool submitted = false;
  bool inaccessible = false;
  String? year = '2026-27';
  @override
  Future<({String? year, List<ExamSummary> exams, List<Map<String,dynamic>> timetables})> loadCurrent() async =>
      (year: year, timetables: <Map<String,dynamic>>[], exams: <ExamSummary>[if (year != null) current]);
  @override
  Future<ExamDetail> detail(String id) async =>
      inaccessible ? throw ExamUnavailable() : current;
  @override
  Future<void> save(
      ExamDetail exam, ExamPaper paper, Map<String, String> edits) async {
    saved = Map.of(edits);
    version = exam.revision;
    writes++;
    await pending?.future;
    if (interrupt) throw Exception('connection interrupted');
  }

  @override
  Future<void> submit(ExamDetail exam) async {
    submitted = true;
    current = data(status: 'submitted', editable: false, score: '0');
  }
}

Future<void> open(WidgetTester tester, FakeApi api) async {
  await tester.pumpWidget(
      MaterialApp(home: ExamReview(id: 'exam', api: api, t: (s) => s)));
  await tester.pumpAndSettle();
  await tester.tap(find.text('English'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('double tap while saving sends one paper update', (tester) async {
    final api = FakeApi()..pending = Completer<void>();
    await open(tester, api);
    await tester.enterText(find.byType(TextFormField), '8');
    await tester.pump();
    await tester.tap(find.text('examSave'));
    await tester.tap(find.text('examSave'));
    await tester.pump();
    expect(api.writes, 1);
    api.pending!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(PaperScreen), findsNothing);
  });
  testWidgets('same-revision reassignment blocks save and keeps discard prompt',
      (tester) async {
    final api = FakeApi();
    await open(tester, api);
    await tester.enterText(find.byType(TextFormField), '12');
    await tester.pump();
    api.current = data(editable: false);
    await tester.tap(find.text('examSave'));
    await tester.pumpAndSettle();
    expect(api.writes, 0);
    expect(find.text('examUnavailable'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('examDiscard'), findsOneWidget);
  });

  testWidgets('resume hides a revoked paper even with unsaved edits',
      (tester) async {
    final api = FakeApi();
    await open(tester, api);
    await tester.enterText(find.byType(TextFormField), '11');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    api.current = data(editable: false);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('examUnavailable'), findsOneWidget);
    expect(find.byType(TextFormField), findsNothing);
    expect(api.writes, 0);
  });

  for (final committed in [true, false]) {
    testWidgets(
        'interrupted save, committed = $committed, retries only missing marks',
        (tester) async {
      final api = FakeApi()..interrupt = true;
      await open(tester, api);
      await tester.enterText(find.byType(TextFormField), '10.00');
      await tester.pump();
      await tester.tap(find.text('examSave'));
      await tester.pumpAndSettle();
      expect(api.writes, 1);
      expect(find.text('10.00'), findsOneWidget);
      api.interrupt = false;
      if (committed) api.current = data(revision: 2, score: '10');
      await tester.tap(find.text('examSave'));
      await tester.pumpAndSettle();
      expect(api.writes, committed ? 1 : 2);
      expect(find.byType(PaperScreen), findsNothing);
    });
  }
  testWidgets('shows only the current year and clears old results on refresh',
      (tester) async {
    final api = FakeApi();
    await tester.pumpWidget(
        MaterialApp(home: ExamList(teacher: 'Teacher', t: (s) => s, api: api)));
    await tester.pumpAndSettle();
    expect(find.text('Teacher (2026-27)'), findsOneWidget);
    expect(find.text('Term 1'), findsOneWidget);
    expect(find.byType(DropdownButton<String>), findsNothing);
    api.year = null;
    await tester.tap(find.byTooltip('examRefresh'));
    await tester.pumpAndSettle();
    expect(find.text('examYears'), findsOneWidget);
    expect(find.text('Term 1'), findsNothing);
  });
  testWidgets('a rollover blocks stale saves and prompts before discarding',
      (tester) async {
    final api = FakeApi();
    await open(tester, api);
    await tester.enterText(find.byType(TextFormField), '8');
    await tester.pump();
    api.inaccessible = true;
    await tester.tap(find.text('examSave'));
    await tester.pumpAndSettle();
    expect(api.saved, isNull);
    expect(find.text('examUnavailable'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('examDiscard'), findsOneWidget);
  });
  testWidgets('rechecks the paper on resume after a year switch',
      (tester) async {
    final api = FakeApi();
    await open(tester, api);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    api.inaccessible = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('examUnavailable'), findsOneWidget);
    expect(find.byType(TextFormField), findsNothing);
  });
  test('blank, absent, zero and grades have separate meanings', () {
    final p = data().papers.first;
    for (final v in ['0', '39.50', '40', 'Absent', '']) {
      expect(p.accepts(v), isTrue);
    }
    for (final v in ['-1', '40.1', '0.123', 'A']) {
      expect(p.accepts(v), isFalse);
    }
    expect(data(grades: true).papers.first.accepts('A'), isTrue);
    expect(data(grades: true).papers.first.accepts('C'), isFalse);
    expect(data(lead: true).ready, isFalse);
    expect(data(lead: true, score: '0').ready, isTrue);
  });
  testWidgets(
      'rejects excessive marks and saves zero against latest unrelated revision',
      (tester) async {
    final api = FakeApi();
    await open(tester, api);
    await tester.enterText(find.byType(TextFormField), '41');
    await tester.pump();
    expect(find.text('examInvalid'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '0');
    await tester.pump();
    api.current = data(revision: 2);
    await tester.tap(find.text('examSave'));
    await tester.pumpAndSettle();
    expect(api.saved, {'s': '0'});
    expect(api.version, 2);
  });
  testWidgets('does not silently overwrite another teacher', (tester) async {
    final api = FakeApi();
    await open(tester, api);
    await tester.enterText(find.byType(TextFormField), '10');
    await tester.pump();
    api.current = data(revision: 2, score: '15');
    await tester.tap(find.text('examSave'));
    await tester.pumpAndSettle();
    expect(api.saved, isNull);
    expect(find.textContaining('examLatest'), findsOneWidget);
    await tester.tap(find.text('examUseSaved'));
    await tester.pumpAndSettle();
    expect(find.text('15'), findsOneWidget);
  });
  testWidgets('saves a configured grade', (tester) async {
    final api = FakeApi()..current = data(grades: true);
    await open(tester, api);
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('B').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('examSaveGrades'));
    await tester.pumpAndSettle();
    expect(api.saved, {'s': 'B'});
  });
  testWidgets('saves absence independent of grade', (tester) async {
    final api = FakeApi()..current = data(grades: true);
    await open(tester, api);
    await tester.tap(find.text('absent'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('examSaveGrades'));
    await tester.pumpAndSettle();
    expect(api.saved, {'s': 'Absent'});
  });
  testWidgets('requires confirmation and locks submitted results',
      (tester) async {
    final api = FakeApi()..current = data(lead: true, score: '0');
    await tester.pumpWidget(
        MaterialApp(home: ExamReview(id: 'exam', api: api, t: (s) => s)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('examSubmit'));
    await tester.pumpAndSettle();
    expect(api.submitted, isFalse);
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('examSubmit')));
    await tester.pumpAndSettle();
    expect(api.submitted, isTrue);
    expect(find.text('examSubmit'), findsNothing);
    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(find.byType(TextFormField), findsNothing);
    expect(find.text('0 / 40'), findsOneWidget);
  });
}
