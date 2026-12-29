import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:school_teacher_app/services/api_service.dart';
import 'package:school_teacher_app/services/notification_navigation_service.dart';
import 'package:school_teacher_app/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

class Fixture {
  final calls = <Uri>[];
  String teacher = 'teacher';
  String role = 'class_teacher';
  bool failRoster = false;
  bool failYear = false;
  bool failBroadcasts = false;
  Object Function(http.Request)? communication;
  String school = 'school';
  Completer<void>? hold;
  final started = Completer<void>();
  List<String> years = ['year'];
  int count(String path) =>
      calls.where((uri) => uri.path.endsWith(path)).length;
  Future<http.Response> respond(http.Request request) async {
    final uri = request.url;
    calls.add(uri);
    final path = uri.path.substring(3);
    if (communication != null && path.startsWith('/communication/')) {
      return http.Response(jsonEncode(communication!(request)), 200,
          headers: {'content-type': 'application/json'});
    }
    final user = {
      'id': teacher,
      'schoolId': school,
      'role': role,
      'employeeId': teacher,
      'subjects': ['Math'],
      if (role == 'class_teacher') 'sectionId': 's1',
      'subjectTeacherSections': [
        {'sectionId': 's2', 'className': 'Math'}
      ],
    };
    Object body = [];
    switch (path) {
      case '/auth/me':
      case '/auth/login':
        body = {
          'user': user,
          'accessToken': 'fixture',
          'refreshToken': 'refresh',
          'enabledModules': ['examinations']
        };
      case '/auth/refresh':
        body = {'accessToken': 'fixture', 'refreshToken': 'refresh'};
      case '/academic/years':
        if (failYear) throw const SocketException('unavailable');
        body = [
          for (final id in years)
            {
              'id': id,
              'status': 'active',
              'isCurrent': true,
              'startDate': '2026-06-01',
              'endDate': '2027-05-31'
            },
          {
            'id': 'prior',
            'isCurrent': false,
            'startDate': '2025-06-01',
            'endDate': '2026-05-31'
          }
        ];
      case '/students':
        if (failRoster) throw const SocketException('unavailable');
        body = {
          'items': [
            {
              'id': 'student-$teacher',
              'sectionId': 's1',
              'firstName': 'Fixture'
            }
          ],
          'total': 1
        };
        if (hold != null) {
          if (!started.isCompleted) started.complete();
          await hold!.future;
        }
      case '/attendance/reports/student-list':
        body = {'items': [], 'total': 0};
      case '/staff-attendance/my-attendance':
        throw const SocketException('unavailable');
      case '/communication/broadcasts':
        if (failBroadcasts) throw const SocketException('unavailable');
        body = {
          'items': [],
          'hasMore': false,
          'checkpoint': '2026-06-02T00:00:00Z'
        };
      default:
        if (path.startsWith('/attendance/sessions/')) body = {'session': null};
        if (path.startsWith('/students/')) body = {'id': 'student-$teacher'};
    }
    return http.Response(jsonEncode(body), 200,
        headers: {'content-type': 'application/json'});
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('read deadline reports timeout without replaying the request', () async {
    FlutterSecureStorage.setMockInitialValues({});
    var calls = 0;
    final held = Completer<http.Response>();
    final request = http.runWithClient(
        () => ApiService.get('/synthetic'),
        () => MockClient((_) {
              calls++;
              return held.future;
            }));
    await expectLater(request, throwsA(isA<TimeoutException>()));
    held.complete(http.Response('{}', 200));
    expect(calls, 1);
  });
  Future<void> run(Future<void> Function(AppState, Fixture) check,
      {String role = 'class_teacher'}) async {
    SharedPreferences.setMockInitialValues(
        {'veyho_active_academic_year_id_school_teacher': 'year'});
    FlutterSecureStorage.setMockInitialValues({});
    final f = Fixture()..role = role;
    await http.runWithClient(() async {
      final state = AppState();
      await state.ensureInitialized();
      expect(await state.login('fixture', 'fixture'), isTrue);
      await state.loadLiveData();
      expect(state.selectedAcademicYearId, 'year');
      expect(state.students.single.id, 'student-teacher');
      await check(state, f);
    }, () => MockClient(f.respond));
  }

  test(
      'calendar entry shares home data and explicit refresh remains available',
      () => run((s, f) async {
            f.calls.clear();
            await s.openHolidays();
            await s.openEvents();
            expect(f.count('/school-holidays'), 0);
            expect(f.count('/school-events'), 0);
            await Future.wait([
              s.refreshEvents(),
              s.refreshEvents(),
              s.fetchGallery(),
              s.fetchGallery()
            ]);
            expect(f.count('/school-events'), 1);
            expect(f.count('/communication/gallery'), 1);
            await s.refreshHolidays();
            expect(f.count('/school-holidays'), 1);
          }));

  test(
      'gallery needs current metadata and never previews a video original',
      () => run((s, f) async {
            f.communication = (_) => [
                  {
                    'id': 'album',
                    'media': [
                      {
                        'id': 'video',
                        'type': 'video',
                        'url': 'https://fixture.invalid/video.mp4'
                      },
                      {
                        'id': 'photo',
                        'url': 'https://fixture.invalid/image.jpg',
                        'thumbnailUrl': 'https://fixture.invalid/preview.jpg'
                      }
                    ]
                  }
                ];
            await s.fetchGallery();
            final access = s.mediaScope!;
            expect(s.currentGalleryUrl('video', true), isNull);
            expect(s.currentGalleryUrl('video', false),
                'https://fixture.invalid/video.mp4');
            expect(s.currentGalleryUrl('photo', true),
                'https://fixture.invalid/preview.jpg');
            f.communication = (_) => [];
            await s.fetchGallery();
            expect(s.currentGalleryUrl('photo', false), isNull);
            await s.logout();
            expect(access.valid(), isFalse);
            expect(s.mediaScope, isNull);
          }));

  test(
      'interrupted notice pages resume together and receipts are batched',
      () => run((s, f) async {
            const key = 'veyho_last_broadcast_sync_school_teacher';
            final prefs = await SharedPreferences.getInstance();
            final before = prefs.getString(key);
            var fail = true;
            var empty = false;
            final receipts = <int>[];
            f.communication = (request) {
              if (request.url.path.endsWith('/read-batch')) {
                receipts.add((jsonDecode(request.body)['ids'] as List).length);
                return {'success': true};
              }
              final q = request.url.queryParameters;
              final page = int.tryParse(q['afterId'] ?? '') ?? 0;
              if (fail && page == 1) throw const SocketException('interrupted');
              return {
                'items': [
                  if (!empty)
                    for (var i = page * 100;
                        i < (page == 2 ? 201 : (page + 1) * 100);
                        i++)
                      {
                        'id': 'notice-$i',
                        'createdAt': '2026-07-02T00:00:00Z',
                        'targetType': 'school'
                      }
                ],
                'checkpoint': '2026-07-03T00:00:00Z',
                'hasMore': !empty && page < 2,
                'afterId': '${page + 1}',
                'afterTime': '2026-07-02T00:00:00Z',
              };
            };
            await s.syncBroadcasts();
            expect(s.broadcastStale, isTrue);
            expect(s.notices, isEmpty);
            expect(prefs.getString(key), before);
            fail = false;
            f.calls.clear();
            await Future.wait([s.refreshBroadcasts(), s.refreshClassUpdates()]);
            expect(f.count('/broadcasts'), 3);
            expect(s.broadcastStale, isFalse);
            expect(s.notices, hasLength(201));
            expect(prefs.getString(key), '2026-07-03T00:00:00.000Z');
            await s.markAllSchoolNoticesAsRead();
            await s.markAllSchoolNoticesAsRead();
            expect(receipts, [200, 1]);
            empty = true;
            await s.refreshBroadcasts(forceFull: true);
            expect(s.notices, isEmpty);
          }));

  test(
      'tied chat pages recover without mixing siblings or duplicating messages',
      () => run((s, f) async {
            var fail = true;
            const at = '2026-07-02T00:00:00Z';
            f.communication = (request) {
              if (request.url.path.endsWith('/threads')) {
                return [
                  for (final id in ['first', 'second'])
                    {
                      'id': id,
                      'parentId': 'shared',
                      'lastMessage': 'preview',
                      'lastMessagePreview': 'preview'
                    }
                ];
              }
              final after = request.url.queryParameters['afterId'];
              if (after == '099' && fail) {
                throw const SocketException('offline');
              }
              return {
                'threadId': 'second',
                'hasMore': after == null,
                'messages': [
                  for (var i = after == null
                          ? 0
                          : after == '099'
                              ? 100
                              : 101;
                      i < (after == null ? 100 : 101);
                      i++)
                    {
                      'id': i.toString().padLeft(3, '0'),
                      'createdAt': at,
                      'body': 'message $i',
                      'senderType': 'parent'
                    }
                ]
              };
            };
            await s.fetchParentConversations();
            await s.fetchTeacherThreadMessages('second');
            expect(s.chatStale('second'), isTrue);
            expect(s.parentConversations.last.messages, isEmpty);
            fail = false;
            f.calls.clear();
            await Future.wait([
              s.pollTeacherChatDelta('second'),
              s.pollTeacherChatDelta('second')
            ]);
            expect(f.count('/messages'), 2);
            expect(s.chatStale('second'), isFalse);
            await s.pollTeacherChatDelta('second');
            expect(f.calls.last.queryParameters['afterId'], '100');
            expect(s.parentConversations.first.messages, isEmpty);
            expect(s.parentConversations.last.messages.map((m) => m.id).toSet(),
                hasLength(101));
          }));

  test('push matching prioritizes thread over shared parent', () {
    NotificationNavigationService.activeChatThreadId = 'first';
    NotificationNavigationService.activeChatParentId = 'shared';
    addTearDown(() {
      NotificationNavigationService.activeChatThreadId = null;
      NotificationNavigationService.activeChatParentId = null;
    });
    expect(NotificationNavigationService.matchesOpenChat('second', 'shared'),
        isFalse);
    expect(NotificationNavigationService.matchesOpenChat('first', 'shared'),
        isTrue);
    expect(
        NotificationNavigationService.matchesOpenChat(null, 'shared'), isTrue);
  });

  test(
      'an unconfirmed send remains recoverable without automatic resend',
      () => run((s, f) async {
            var writes = 0;
            f.communication = (request) {
              if (request.url.path.endsWith('/threads')) {
                return [
                  {
                    'threadId': 'thread',
                    'parentId': 'parent',
                    'lastMessage': 'preview'
                  }
                ];
              }
              if (request.method == 'POST') {
                writes++;
                throw const SocketException('disconnected');
              }
              return {'threadId': 'thread', 'hasMore': false, 'messages': []};
            };
            await s.fetchParentConversations();
            s.addParentMessage('thread', 'Review this', 'teacher');
            final messages = s.parentConversations.single.messages;
            for (var i = 0; i < 50 && !messages.single.failed; i++) {
              await Future<void>.delayed(const Duration(milliseconds: 10));
            }
            expect(messages.single.failed, isTrue);
            await s.pollTeacherChatDelta('thread');
            expect(messages.single.text, 'Review this');
            expect(writes, 1);
            s.removeUnconfirmedMessage('thread', messages.single.id);
            expect(messages, isEmpty);
          }));

  test(
      'failed receipt leaves a notice available for manual retry',
      () => run((s, f) async {
            var attempts = 0;
            f.communication = (request) {
              if (request.method == 'POST') {
                if (++attempts == 1) throw const SocketException('offline');
                return {'success': true};
              }
              return {
                'items': [
                  {'id': 'notice', 'createdAt': '2026-07-02T00:00:00Z'}
                ],
                'checkpoint': '2026-07-03T00:00:00Z',
                'hasMore': false
              };
            };
            await s.refreshBroadcasts();
            await s.markAllSchoolNoticesAsRead();
            expect(s.unreadSchoolNoticesCount, 1);
            await s.markAllSchoolNoticesAsRead();
            expect(s.unreadSchoolNoticesCount, 0);
            expect(attempts, 2);
          }));

  test(
      'a failed feed does not advance the last successful read',
      () => run((s, f) async {
            const key = 'veyho_last_broadcast_sync_school_teacher';
            final prefs = await SharedPreferences.getInstance();
            const before = '2026-06-02T00:00:00Z';
            await prefs.setString(key, before);
            f.failBroadcasts = true;
            await s.syncBroadcasts();
            expect(prefs.getString(key), before);
            f.failBroadcasts = false;
            await s.syncBroadcasts();
            expect(f.calls.last.queryParameters['since'], before);
          }));

  test(
      'restored session refreshes the roster only once after authentication',
      () => run((s, f) async {
            f.calls.clear();
            final restored = AppState();
            await restored.ensureInitialized();
            expect(f.count('/students'), 0);
            await restored.bootstrapAuth();
            expect(f.count('/students'), 1);
            expect(f.count('/threads'), 1);
          }));

  test(
      'same teacher at another school does not restore prior year caches',
      () => run((s, f) async {
            await s.logout();
            f.school = 'other';
            f.failYear = true;
            expect(await s.login('fixture', 'fixture'), isTrue);
            await s.loadLiveData();
            expect(s.activeYear, isNull);
            expect(s.students, isEmpty);
          }));

  for (final role in ['class_teacher', 'subject_teacher']) {
    test(
        '$role keeps existing section selection during a shared refresh',
        () => run((s, f) async {
              expect(s.teacher!.subjectTeacherSections.single.sectionId, 's2');
              expect(
                  s.teacher!.designation,
                  role == 'class_teacher'
                      ? 'Class Teacher'
                      : 'Subject Teacher');
              f.calls.clear();
              await Future.wait([s.refreshRoster(), s.refreshRoster()]);
              expect(f.count('/students'), 1);
              final query = f.calls
                  .singleWhere((u) => u.path.endsWith('/students'))
                  .queryParameters;
              expect(query['sectionId'], role == 'class_teacher' ? 's1' : null);
              expect(query['academicYearId'], 'year');
              expect(s.examinationsEnabled, isTrue);
              expect(
                  f.calls
                      .singleWhere((u) => u.path.endsWith('/student-list'))
                      .queryParameters['dateFrom'],
                  '2026-06-01');
              expect(f.calls.where((u) => u.path.contains('/sessions/')).length,
                  role == 'class_teacher' ? 1 : 0);
              expect(f.calls.where((u) => u.path.contains('/communication/')),
                  isEmpty);
              expect(f.count('/staff-attendance/my-attendance'), 0);
              expect(f.count('/school-holidays'), 0);
              expect(f.count('/school-events'), 0);
              expect(
                  f.calls
                      .singleWhere((u) => u.path.endsWith('/student-list'))
                      .queryParameters['academicYearId'],
                  'year');
            }, role: role));
  }

  test(
      'resume coalesces full loads and thread reads',
      () => run((s, f) async {
            f.calls.clear();
            await Future.wait([
              s.syncLiveData(force: true),
              s.loadLiveData(),
              s.refreshRoster()
            ]);
            expect(f.count('/threads'), 1);
            expect(f.count('/students'), 1);
            expect(f.count('/academic/years'), 1);
            f.calls.clear();
            await Future.wait(
                [s.fetchParentConversations(), s.fetchParentConversations()]);
            expect(f.count('/threads'), 1);
          }));

  test(
      'logout clears health and ignores old roster after account switch',
      () => run((s, f) async {
            await s.fetchStudentHealthRecord(s.students.first);
            expect(s.getCachedStudentHealth('student-teacher'), isNotNull);
            f.hold = Completer<void>();
            final held = f.hold!;
            final old = s.refreshRoster();
            await f.started.future;
            await s.logout();
            expect(s.getCachedStudentHealth('student-teacher'), isNull);
            expect(s.academicYears, isEmpty);
            expect(s.students, isEmpty);
            f.hold = null;
            f.teacher = 'second';
            expect(await s.login('other', 'fixture'), isTrue);
            await s.loadLiveData();
            held.complete();
            await old;
            expect(s.students.single.id, 'student-second');
          }));

  test(
      'year missing or ambiguous blocks reads and cleanup, then rollover recovers',
      () => run((s, f) async {
            final prefs = await SharedPreferences.getInstance();
            for (final years in [
              <String>[],
              ['one', 'two']
            ]) {
              f.years = years;
              f.calls.clear();
              await s.loadLiveData();
              expect(s.activeYear, isNull);
              expect(s.students, isEmpty);
              expect(f.count('/students'), 0);
              expect(f.count('/broadcasts'), 0);
              expect(
                  prefs.getString(
                      'veyho_active_academic_year_id_school_teacher'),
                  'year');
            }
            f.years = ['new'];
            await s.loadLiveData();
            expect(s.selectedAcademicYearId, 'new');
            expect(s.rosterError, isNull);
            expect(s.students, hasLength(1));
          }));

  test(
      'interrupted reads keep prior roster and distinguish unavailable diary',
      () => run((s, f) async {
            f.calls.clear();
            f.failYear = true;
            await s.refreshRoster();
            expect(f.count('/students'), 0);
            expect(s.rosterError, isNotNull);
            f.failYear = false;
            f.failRoster = true;
            await s.refreshRoster();
            expect(s.rosterError, isNotNull);
            expect(s.students, hasLength(1));
            expect(f.count('/students'), 1);
            f.failRoster = false;
            await s.refreshRoster();
            expect(s.rosterError, isNull);
            await s.fetchMonthlyAttendance('2026-12');
            expect(s.monthUnavailable, isTrue);
            expect(s.monthlyAttendance, isNull);
          }));
}
