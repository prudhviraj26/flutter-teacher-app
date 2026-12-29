import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_teacher_app/constants/colors.dart';
import 'package:school_teacher_app/constants/translations.dart';
import 'package:school_teacher_app/models/marksheet.dart';
import 'package:school_teacher_app/screens/exam_results_screen.dart';
import 'package:school_teacher_app/services/api_service.dart';
import 'package:school_teacher_app/services/exam_results_service.dart';
import 'package:school_teacher_app/widgets/class_selector_dropdown.dart';

Marksheet sheet({String score = '8.25'}) => Marksheet.fromJson({
      'id': 'exam',
      'name': 'Mid Term',
      'year': '2026-27',
      'className': 'Grade 1',
      'section': 'A',
      'publishedAt': '2026-08-15T09:00:00Z',
      'subjects': [
        {'name': 'Math', 'maximum': 20, 'passMark': 10, 'value': score},
        {'name': 'Art', 'value': 'A1'},
      ]
    });

class FakeResults extends ExamResultsService {
  Completer<void>? delay;
  int count = 2, calls = 0, opens = 0;
  bool active = true, revoked = false;
  List<Marksheet> published = [sheet()];
  @override
  Future<ResultRoster> roster() async {
    calls++;
    await delay?.future;
    return ResultRoster({
      'year': active ? {'id': 'year', 'name': '2026-27'} : null,
      'sections': [
        for (var i = 1; i <= count; i++)
          {
            'id': 's$i',
            'name': 'A',
            'class': {'name': 'Grade $i'},
            'enrollments': [
              {
                'id': 'student$i',
                'rollNumber': i == 1 ? null : 10 + i,
                'student': {'firstName': i == 1 ? 'Sam' : 'Mira'}
              }
            ]
          }
      ]
    });
  }

  @override
  Future<List<Marksheet>?> results(ResultStudent student, String yearId) async {
    opens++;
    if (revoked) throw const ApiResponseException(404, 'Not Found');
    return published;
  }
}

Future<void> show(WidgetTester tester, FakeResults api,
    {bool assigned = true,
    Map<String, String> labels = AppTranslations.en}) async {
  await tester.pumpWidget(MaterialApp(
      home: ResultsRosterScreen(
          teacher: 'Anjali',
          classTeacher: assigned,
          t: (key) => labels[key]!,
          api: api)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('repeated resumes share a pending roster refresh',
      (tester) async {
    final api = FakeResults();
    await show(tester, api);
    api.delay = Completer<void>();
    for (var i = 0; i < 2; i++) {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    }
    expect(api.calls, 2);
    api.delay!.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('Sam'), findsOneWidget);
  });
  testWidgets('subject teachers get a warm note without any roster request',
      (tester) async {
    final api = FakeResults();
    await show(tester, api, assigned: false);
    expect(api.calls, 0);
    expect(find.textContaining('Please connect'), findsOneWidget);
    expect(find.byType(ClassSelectorDropdown), findsNothing);
    expect(find.byTooltip('Search'), findsNothing);
  });
  testWidgets(
      'unassigned class teachers see the note, inactive year clears the roster',
      (tester) async {
    final api = FakeResults()..count = 0;
    await show(tester, api);
    expect(find.textContaining('Please connect'), findsOneWidget);
    api.active = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text(AppTranslations.en['examYears']!), findsOneWidget);
  });
  testWidgets('All, search and section filters are local and retained on back',
      (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = FakeResults();
    await show(tester, api);
    expect(tester.widget<AppBar>(find.byType(AppBar)).backgroundColor,
        AppColors.secondary);
    expect(find.text('Sam'), findsOneWidget);
    expect(find.text('Mira'), findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(CircleAvatar), matching: find.text('S')),
        findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(CircleAvatar), matching: find.text('M')),
        findsOneWidget);
    expect(find.text('–'), findsNothing);
    await tester.tap(find.byType(ClassSelectorDropdown));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Grade 2 A').last);
    await tester.pumpAndSettle();
    expect(find.text('Sam'), findsNothing);
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '11');
    await tester.pumpAndSettle();
    expect(find.text('Mira'), findsNothing);
    await tester.enterText(find.byType(TextField), '12');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mira'));
    await tester.pumpAndSettle();
    expect(find.text('Mid Term'), findsOneWidget);
    expect(find.text('Math'), findsNothing);
    expect(find.textContaining('Grade 1 · A'), findsOneWidget);
    await tester.tap(find.text('Mid Term'));
    await tester.pumpAndSettle();
    expect(find.text('8.25 / 20'), findsNWidgets(2));
    expect(find.text('A1'), findsOneWidget);
    expect(find.text('Below passing marks'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('12'), findsOneWidget);
    expect(find.text('Roll No 12'), findsOneWidget);
    expect(find.text('Sam'), findsNothing);
    expect(api.calls, 1);
    expect(api.opens, 1);
  });
  testWidgets(
      'one class has no dropdown and no published results is distinct from an error',
      (tester) async {
    final api = FakeResults()
      ..count = 1
      ..published = [];
    await show(tester, api);
    expect(find.byType(ClassSelectorDropdown), findsNothing);
    await tester.tap(find.text('Sam'));
    await tester.pumpAndSettle();
    expect(find.text('No results published yet.'), findsOneWidget);
    api.revoked = true;
    api.count = 0;
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Please connect'), findsOneWidget);
    expect(api.calls, 2);
  });
  test('zero, absence, and grades match the parent total rules', () {
    expect(sheet(score: '0').total, '0 / 20');
    expect(sheet(score: 'Absent').total, isNull);
    expect(sheet().total, '8.25 / 20');
  });
}
