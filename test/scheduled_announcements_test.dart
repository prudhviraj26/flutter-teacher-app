import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_teacher_app/screens/scheduled_announcements.dart';

void main() {
  testWidgets('scheduled time uses IST across midnight and can be cleared', (tester) async {
    DateTime? value = DateTime.utc(2027, 1, 31, 20, 15);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ScheduleField(
      value: value, onChange: (date) => value = date,
    ))));
    expect(find.text('01/02/2027  01:45 IST'), findsOneWidget);
    await tester.tap(find.byTooltip('Send immediately instead'));
    expect(value, isNull);
  });

  testWidgets('dismissing the schedule picker leaves the form unchanged', (tester) async {
    bool changed = false;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ScheduleField(
      value: null, onChange: (_) => changed = true,
    ))));
    await tester.tap(find.text('Schedule for later'));
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
    Navigator.of(tester.element(find.byType(DatePickerDialog))).pop();
    await tester.pumpAndSettle();
    expect(changed, isFalse);
  });
}
