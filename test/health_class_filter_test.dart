import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:school_teacher_app/state/app_state.dart';
import 'package:school_teacher_app/models/models.dart';
import 'package:school_teacher_app/screens/health_records_screen.dart';
import 'package:school_teacher_app/widgets/class_selector_dropdown.dart';

ClassSectionAssignment section(String id) => ClassSectionAssignment(
    sectionId: id, className: id, sectionName: 'A', displayName: '$id A');

Student student(String id) => Student(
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
  String translate(String key) => key == 'all' ? 'All' : key;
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
    expect(find.text('2 students'), findsOneWidget);
    expect(find.text('Child 4'), findsNothing);
    await choose(t, '5 A');
    expect(find.text('Child 5'), findsOneWidget);
    expect(find.text('Child LKG'), findsNothing);
    await t.enterText(find.byType(TextField), 'LKG');
    await t.pump();
    expect(find.text('0 students'), findsOneWidget);
    await choose(t, 'LKG A');
    expect(find.text('Child LKG'), findsOneWidget);
    await t.enterText(find.byType(TextField), '');
    await choose(t, 'All');
    expect(find.text('2 students'), findsOneWidget);
  });

  testWidgets('single class hides the selector', (t) async {
    final state = _State();
    state.teacher =
        state.teacher.copyWith(classTeacherSections: [section('5')]);
    await open(t, state);
    expect(find.byType(ClassSelectorDropdown), findsNothing);
    expect(find.text('1 student'), findsOneWidget);
  });
}
