import 'dart:convert';
import 'dart:io';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:school_teacher_app/services/attendance_draft_store.dart';
import 'package:school_teacher_app/screens/student_roster_screen.dart';
import 'package:school_teacher_app/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'teacher_refresh_test.dart' show Fixture;

class AttendanceFixture extends Fixture {
  bool offline = false, lostReply = false, changedRoster = false, empty = false;
  String? blockedReason;
  int posts = 0;
  Map<String, dynamic>? record;
  String revision = 'version1';
  @override
  Future<http.Response> respond(http.Request request) async {
    if (offline) throw const SocketException('disconnected');
    final path = request.url.path;
    if (path.endsWith('/students') && empty) {
      calls.add(request.url);
      return http.Response('{"items":[],"total":0}', 200);
    }
    if (path.endsWith('/attendance/sessions')) {
      posts++;
      final body = jsonDecode(request.body);
      expect(body['expectedSessionRevision'], record == null ? null : revision);
      expect(body['academicYearId'], 'year');
      record = body['records'].single;
      if (lostReply) throw const SocketException('lost reply');
      return http.Response(jsonEncode({'updatedAt': revision}), 201);
    }
    if (path.contains('/attendance/sessions/')) {
      return http.Response(
          jsonEncode({
            'academicYearId': 'year',
            'blockedReason': blockedReason,
            'session': record == null ? null : {'updatedAt': revision},
            'students': [
              {'studentId': 'student-teacher', 'currentRecord': record},
              if (changedRoster) {'studentId': 'added'},
            ],
          }),
          200);
    }
    return super.respond(request);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<void> exercise(
      Future<void> Function(AppState, AttendanceFixture) check) async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues(
        {'veyho_active_academic_year_id_school_teacher': 'year'});
    final f = AttendanceFixture();
    await http.runWithClient(() async {
      final s = AppState();
      await s.ensureInitialized();
      expect(await s.login('fixture', 'fixture'), isTrue);
      await s.loadLiveData();
      expect(s.attendanceStudents(sectionId: 's1'), hasLength(1));
      s.updateTempAttendance('student-teacher', 'A');
      s.updateTempAttendanceReason('student-teacher', 'Sick');
      await AttendanceDraftStore.settled;
      await check(s, f);
      await AttendanceDraftStore.settled;
    }, () => MockClient(f.respond));
  }

  test('an event during offline edits prevents submission and preserves the draft',
      () => exercise((s, f) async {
        f.blockedReason = 'School trip';
        expect(await s.submitAttendance('teacher', sectionId: 's1'), isFalse);
        expect(s.attendanceBlockFor('s1'), 'School trip');
        expect(s.attendanceBlockFor('s2'), isNull);
        expect(f.posts, 0);
        expect(s.tempAttendanceReasonsForSection('s1')['student-teacher'], 'Sick');
      }));

  test('blank absence reasons cannot be submitted', () => exercise((s, f) async {
    s.updateTempAttendanceReason('student-teacher', '   ');
    expect(await s.submitAttendance('teacher', sectionId: 's1'), isFalse);
    expect(f.posts, 0);
  }));

  test(
      'offline restart restores only the roll and reasons, then manual submit clears draft',
      () => exercise((s, f) async {
            f.offline = true;
            final restored = AppState();
            await restored.ensureInitialized();
            expect(restored.students, isEmpty);
            expect(restored.attendanceStudents(sectionId: 's1').single.name,
                'Fixture');
            expect(restored.tempAttendance['student-teacher'], 'A');
            expect(restored.tempAttendanceReasons['student-teacher'], 'Sick');
            expect(restored.attendanceStudents(sectionId: 's2'), isEmpty);
            expect(await restored.submitAttendance('teacher', sectionId: 's1'),
                isFalse);
            expect(restored.lastAttendanceError, contains('Internet'));
            f.offline = false;
            await restored.refreshRoster();
            expect(f.posts, 0);
            expect(await restored.submitAttendance('teacher', sectionId: 's1'),
                isTrue);
            expect(f.posts, 1);
            expect(f.record?['reason'], 'Sick');
            await AttendanceDraftStore.settled;
            final next = AppState();
            await next.ensureInitialized();
            expect(next.attendanceStudents(sectionId: 's1'), isEmpty);
          }));
  test(
      'lost reply does not cause a second write',
      () => exercise((s, f) async {
            f.lostReply = true;
            expect(
                await s.submitAttendance('teacher', sectionId: 's1'), isFalse);
            expect(f.posts, 1);
            expect(
                await s.submitAttendance('teacher', sectionId: 's1'), isTrue);
            expect(f.posts, 1);
          }));
  test(
      'changed server roster or existing different attendance blocks stale draft',
      () => exercise((s, f) async {
            f.changedRoster = true;
            expect(
                await s.submitAttendance('teacher', sectionId: 's1'), isFalse);
            f.changedRoster = false;
            f.record = {'status': 'present'};
            expect(
                await s.submitAttendance('teacher', sectionId: 's1'), isFalse);
            expect(f.posts, 0);
            await s.refreshRoster();
            expect(s.attendanceConflict, isTrue);
            final student = s.students.firstWhere((row) => row.id == 'student-teacher');
            expect(s.recordedToday(student), 'present');
            expect(s.tempAttendanceReasons['student-teacher'], 'Sick');
            await s.useServerAttendance('s1');
            expect(s.attendanceConflict, isFalse);
            expect(s.tempAttendance['student-teacher'], 'P');
            expect(s.isAttendanceSubmittedToday, isTrue);
          }));
  test('profile and roster only display a confirmed status', () {
    expect(RosterAttendance.fromStatus(null).label, 'Not marked');
    expect(RosterAttendance.fromStatus('unmarked').label, 'Not marked');
    expect(RosterAttendance.fromStatus('present').label, 'Present Today');
    expect(RosterAttendance.fromStatus('absent').label, 'Absent Today');
    expect(RosterAttendance.fromStatus('late').label, 'Late Today');
    expect(RosterAttendance.fromStatus('half_day').label, 'Half Day');
  });
  test(
      'a subsequent server revision blocks a correction',
      () => exercise((s, f) async {
            final student = s.students.firstWhere((row) => row.id == 'student-teacher');
            expect(s.recordedToday(student), isNull);
            expect(
                await s.submitAttendance('teacher', sectionId: 's1'), isTrue);
            expect(s.recordedToday(student), 'absent');
            s.updateTempAttendance('student-teacher', 'P');
            expect(s.recordedToday(student), 'absent');
            f.revision = 'updated-elsewhere';
            expect(
                await s.submitAttendance('teacher', sectionId: 's1'), isFalse);
            expect(f.posts, 1);
            expect(s.lastAttendanceError, contains('changed'));
          }));
  test(
      'reassignment prevents offline roll reuse and submission',
      () => exercise((s, f) async {
            f.role = 'subject_teacher';
            await s.refreshRoster();
            expect(s.attendanceStudents(sectionId: 's1'), isEmpty);
            expect(
                await s.submitAttendance('teacher', sectionId: 's1'), isFalse);
            expect(f.posts, 0);
            await AttendanceDraftStore.settled;
            final stored = await AttendanceDraftStore(
                    'school_teacher', 'year', AttendanceDraftStore.today())
                .restore({'s1'});
            expect(stored, isEmpty);
          }));
  test(
      'only one double-tap submit writes',
      () => exercise((s, f) async {
            final results = await Future.wait([
              s.submitAttendance('teacher', sectionId: 's1'),
              s.submitAttendance('teacher', sectionId: 's1')
            ]);
            expect(results.where((x) => x), hasLength(1));
            expect(f.posts, 1);
          }));
  test(
      'date and owner isolation, authorized diary months',
      () => exercise((s, f) async {
            final today = AttendanceDraftStore.today();
            final tomorrow = DateTime.parse(today)
                .add(const Duration(days: 1))
                .toIso8601String()
                .substring(0, 10);
            expect(
                await AttendanceDraftStore('school_other', 'year', today)
                    .restore({'s1'}),
                isEmpty);
            expect(
                await AttendanceDraftStore(
                        'school_teacher', 'year', tomorrow)
                    .restore({'s1'}),
                isEmpty);
            expect(s.canViewMonth(DateTime(2026, 5)), isFalse);
            expect(s.canViewMonth(DateTime(2026, 6)), isTrue);
            expect(s.canViewMonth(DateTime(2027, 6)), isFalse);
            f.calls.clear();
            await s.fetchMonthlyAttendance('2026-05');
            expect(f.calls, isEmpty);
          }));
  test(
      'empty class never retries without explicit sections',
      () => exercise((s, f) async {
            f.empty = true;
            f.calls.clear();
            await s.refreshRoster();
            expect(
                f.calls
                    .where((u) => u.path.endsWith('/students'))
                    .every((u) => u.queryParameters.containsKey('sectionId')),
                isTrue);
            expect(s.attendanceStudents(sectionId: 's1'), isEmpty);
          }));
}
