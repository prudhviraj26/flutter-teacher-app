import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:school_teacher_app/state/app_state.dart';
import 'package:school_teacher_app/models/models.dart';
import 'package:school_teacher_app/screens/health_records_screen.dart';
import 'package:school_teacher_app/widgets/class_selector_dropdown.dart';
import 'package:school_teacher_app/screens/student_roster_screen.dart';
import 'package:school_teacher_app/constants/translations.dart';
import 'package:school_teacher_app/constants/colors.dart';

ClassSectionAssignment section(String id) => ClassSectionAssignment(
    sectionId: id, className: id, sectionName: 'A', displayName: '$id A');

Student student(String id, {double percent = 100}) => Student(
    attendancePercentage: percent,
    id: id,
    name: 'Child $id',
    studentClass: '$id A',
    sectionId: id,
    rollNo: id,
    enrollmentNo: id,
    dateOfBirth: '',
    gender: '',
    parentName: '',
    parentMobile: '',
    address: '',
    bloodGroup: '',
    emergencyContact: '');

class _State extends ChangeNotifier implements AppState {
  @override
  Teacher teacher = Teacher(
      id: 't',
      name: 'Teacher',
      employeeId: '',
      mobile: '',
      email: '',
      designation: 'Class Teacher',
      subjects: [],
      joiningDate: '',
      classTeacherSections: [section('5'), section('LKG')],
      subjectTeacherSections: [section('4')]);
  @override
  List<Student> students = [student('5'), student('LKG'), student('4')];
  @override
  String translate(String key) => labels[key] ?? key;
  Map<String, String> labels = AppTranslations.en;
  @override
  bool get isLoadingStudents => false;
  @override
  String? get rosterError => null;
  int refreshes = 0;
  @override
  Future<void> refreshRoster() async {
    refreshes++;
  }

  final marks = <String, String>{'5': 'absent'};
  @override
  String? recordedToday(Student student) => marks[student.id];
  @override
  bool isAttendanceSubmittedForSection(String? sectionId) =>
      marks.containsKey(sectionId);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  Future<void> open(WidgetTester t, _State state) =>
      t.pumpWidget(ChangeNotifierProvider<AppState>.value(
          value: state, child: const MaterialApp(home: HealthRecordsScreen())));
  Future<void> choose(WidgetTester t, String label) async {
    await t.tap(find.byType(ClassSelectorDropdown));
    await t.pumpAndSettle();
    await t.tap(find.text(label).last);
    await t.pumpAndSettle();
  }

  testWidgets(
      'All respects existing access and search intersects the selected class',
      (t) async {
    await open(t, _State());
    expect(find.text('2 Total Students'), findsOneWidget);
    expect(
        t
            .widget<DropdownButton<String>>(find.byType(DropdownButton<String>))
            .dropdownColor,
        AppColors.primary);
    expect(find.text('Child 4'), findsNothing);
    await choose(t, '5 A');
    expect(find.text('Child 5'), findsOneWidget);
    expect(find.text('Child LKG'), findsNothing);
    await t.enterText(find.byType(TextField), 'LKG');
    await t.pump();
    expect(find.text('0 Total Students'), findsOneWidget);
    await choose(t, 'LKG A');
    expect(find.text('Child LKG'), findsOneWidget);
    await t.enterText(find.byType(TextField), '');
    await choose(t, 'All');
    expect(find.text('2 Total Students'), findsOneWidget);
  });

  testWidgets('single class hides the selector', (t) async {
    final state = _State();
    state.teacher =
        state.teacher.copyWith(classTeacherSections: [section('5')]);
    await open(t, state);
    expect(find.byType(ClassSelectorDropdown), findsNothing);
    expect(find.text('5 A • 1 Total Students'), findsOneWidget);
  });

  Future<void> roster(WidgetTester t, _State state) =>
      t.pumpWidget(ChangeNotifierProvider<AppState>.value(
          value: state, child: const MaterialApp(home: StudentRosterScreen())));

  testWidgets('All keeps confirmed absences when another section is pending',
      (t) async {
    final state = _State();
    await roster(t, state);
    expect(find.text('2 Total Students'), findsOneWidget);
    expect(find.text('Child 4'), findsNothing);
    expect(
        t
            .widget<DropdownButton<String>>(find.byType(DropdownButton<String>))
            .dropdownColor,
        AppColors.secondary);
    await t.tap(find.text('Absent Today'));
    await t.pumpAndSettle();
    expect(find.text('Child 5'), findsOneWidget);
    expect(find.text('Child LKG'), findsNothing);
    expect(find.text(state.translate('directoryPending')), findsOneWidget);
    await t.enterText(find.byType(TextField), 'LKG');
    await t.pump();
    expect(find.text(state.translate('directoryNoMatches')), findsOneWidget);
    await t.tap(find.byIcon(Icons.clear));
    await t.pumpAndSettle();
    await choose(t, 'LKG A');
    expect(find.text(state.translate('markAttendance')), findsOneWidget);
    await choose(t, '5 A');
    expect(find.text('Child 5'), findsOneWidget);
    expect(state.refreshes, 1);
  });

  testWidgets('single class roster keeps pending distinct from no absences',
      (t) async {
    final state = _State();
    state.teacher =
        state.teacher.copyWith(classTeacherSections: [section('5')]);
    state.marks['5'] = 'present';
    await roster(t, state);
    expect(find.byType(ClassSelectorDropdown), findsNothing);
    await t.tap(find.text('Absent Today'));
    await t.pumpAndSettle();
    expect(find.text(state.translate('directoryNoAbsences')), findsOneWidget);
    expect(find.text(state.translate('directoryPending')), findsNothing);
  });

  testWidgets('low attendance and class search respect section scope',
      (t) async {
    final state = _State()
      ..students = [
        student('5', percent: 74),
        student('LKG', percent: 75),
        student('4', percent: 30)
      ];
    await roster(t, state);
    await t.tap(find.text(state.translate('directoryLow')));
    await t.pumpAndSettle();
    expect(find.text('Child 5'), findsOneWidget);
    expect(find.text('Child LKG'), findsNothing);
    expect(find.text('Child 4'), findsNothing);
    await t.enterText(find.byType(TextField), 'Grade 5 A');
    await t.pump();
    expect(find.text('Child 5'), findsOneWidget);
    await choose(t, 'LKG A');
    expect(find.text(state.translate('directoryNoMatches')), findsOneWidget);
  });

  testWidgets(
      'both headers fit small screens in each language and allow pull refresh',
      (t) async {
    await t.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => t.binding.setSurfaceSize(null));
    for (final labels in [
      AppTranslations.en,
      AppTranslations.hi,
      AppTranslations.mr
    ]) {
      for (final screen in [open, roster]) {
        final state = _State()..labels = labels;
        await screen(t, state);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        final before = state.refreshes;
        await t.drag(find.byType(ListView), const Offset(0, 360));
        await t.pumpAndSettle();
        expect(state.refreshes, before + 1);
      }
    }
  });
}
