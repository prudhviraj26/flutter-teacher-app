import '../services/attendance_draft_store.dart';
import '../services/api_service.dart';
import '../services/device_info_service.dart';
import '../services/notification_navigation_service.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;


import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:package_info_plus/package_info_plus.dart';
import '../models/models.dart';
import '../constants/translations.dart';
import '../services/auth_service.dart';
import '../services/teacher_data_service.dart';
import '../services/private_media_cache.dart';

enum AuthBootstrapResult {
  authenticated,
  offlineAuthenticated,
  unauthenticated,
}

class AppState extends ChangeNotifier {
  String? _acceptedTermsVersion;
  String? _acceptedPrivacyVersion;
  String? get acceptedTermsVersion => _acceptedTermsVersion;
  String? get acceptedPrivacyVersion => _acceptedPrivacyVersion;

  Map<String, dynamic>? _activeLegalDocs;
  Map<String, dynamic>? get activeLegalDocs => _activeLegalDocs;
  String? _teacherRole;
  String? _cachedDeviceUuid;

  Future<String> _getDeviceUuid() async {
    if (_cachedDeviceUuid != null && _cachedDeviceUuid!.isNotEmpty) {
      return _cachedDeviceUuid!;
    }
    try {
      final telemetry = await DeviceInfoService.getDeviceTelemetry();
      if (telemetry.deviceUuid.isNotEmpty) {
        _cachedDeviceUuid = telemetry.deviceUuid;
        return telemetry.deviceUuid;
      }
    } catch (_) {}
    return 'unknown-device';
  }

  String _deviceConsentKey(String type, String userId, String deviceUuid) =>
      'veyho_accepted_${type}_${userId}_$deviceUuid';

  (String?, String?) _readDeviceConsent({
    required String? teacherId,
    required String deviceUuid,
  }) {
    if (teacherId == null || teacherId.isEmpty) return (null, null);
    final terms = _prefs?.getString(_deviceConsentKey('terms', teacherId, deviceUuid)) ??
        _prefs?.getString('veyho_accepted_terms_$teacherId');
    final privacy = _prefs?.getString(_deviceConsentKey('privacy', teacherId, deviceUuid)) ??
        _prefs?.getString('veyho_accepted_privacy_$teacherId');
    return (terms, privacy);
  }

  Future<void> _persistTeacherUser({String? role}) async {
    if (role != null && role.isNotEmpty) {
      _teacherRole = role;
    }
    if (_teacher == null) return;
    final resolvedRole = _teacherRole ??
        (_teacher!.designation == 'Class Teacher' ? 'class_teacher' : 'subject_teacher');
    final userData = {
      'loggedIn': true,
      'role': resolvedRole,
      'schoolId': _schoolId,
      'teacher': _teacher!.toJson(),
      'examinationsEnabled': _examinationsEnabled,
      'acceptedTermsVersion': _acceptedTermsVersion,
      'acceptedPrivacyVersion': _acceptedPrivacyVersion,
    };
    await _prefs?.setString('veyho_teacher_user', json.encode(userData));
  }

  Future<bool> checkNeedsLegalAssent() async {
    try {
      _activeLegalDocs = await ApiService.fetchActiveLegalDocuments();
      if (_activeLegalDocs == null) return false;

      final terms = _activeLegalDocs?['terms'] as Map<String, dynamic>?;
      final privacy = _activeLegalDocs?['privacy'] as Map<String, dynamic>?;

      final targetTermsVer = terms?['version']?.toString() ?? 'v1.0.0';
      final targetPrivacyVer = privacy?['version']?.toString() ?? 'v1.0.0';
      final termsMajor = terms?['isMajor'] == true;
      final privacyMajor = privacy?['isMajor'] == true;

      final deviceUuid = await _getDeviceUuid();
      final (storedTerms, storedPrivacy) = _readDeviceConsent(
        teacherId: _teacher?.id,
        deviceUuid: deviceUuid,
      );

      final userTerms = _acceptedTermsVersion ?? storedTerms;
      final userPrivacy = _acceptedPrivacyVersion ?? storedPrivacy;

      if (userTerms == null || userPrivacy == null) {
        return true;
      }

      if (termsMajor && userTerms != targetTermsVer) {
        return true;
      }
      if (privacyMajor && userPrivacy != targetPrivacyVer) {
        return true;
      }

      // Ensure memory & per-(userId, deviceUuid) disk key stay synchronized
      _acceptedTermsVersion ??= userTerms;
      _acceptedPrivacyVersion ??= userPrivacy;

      return false;
    } catch (e) {
      debugPrint('[AppState] checkNeedsLegalAssent error: $e');
      return false;
    }
  }

  Future<void> onLegalConsentAccepted({
    required String termsVersion,
    required String privacyVersion,
  }) async {
    _acceptedTermsVersion = termsVersion;
    _acceptedPrivacyVersion = privacyVersion;

    final deviceUuid = await _getDeviceUuid();
    if (_teacher != null && _teacher!.id.isNotEmpty) {
      await _prefs?.setString(
        _deviceConsentKey('terms', _teacher!.id, deviceUuid),
        termsVersion,
      );
      await _prefs?.setString(
        _deviceConsentKey('privacy', _teacher!.id, deviceUuid),
        privacyVersion,
      );
    }

    await _persistTeacherUser();
    notifyListeners();
  }

  SharedPreferences? _prefs;

  // Language & Session
  String _language = 'en';
  String? _schoolId;
  String get _cacheOwner {
    final id = _teacher?.id ?? 'signed_out';
    return _schoolId == null ? id : '${_schoolId}_$id';
  }
  bool _loggedIn = false;
  bool _mustChangePassword = false;
  Teacher? _teacher;
  String? _profilePic;

  // Live Data lists
  List<Student> _students = [];
  List<Announcement> _announcements = [];
  List<ClassUpdate> _classUpdates = [];
  final List<DailyAttendance> _attendanceHistory = [];
  List<ParentConversation> _parentConversations = [];
  final List<Duty> _duties = [];
  List<StaffNotice> _staffNotices = [];
  List<Notice> _notices = [];
  List<Event> _events = [];
  bool _isEventsLoading = false;
  List<Album> _albums = [];
  bool _isGalleryLoading = false;
  List<Holiday> _holidays = [];
  List<AcademicYearItem> _academicYears = [];
  String? _selectedAcademicYearId;
  bool _isHolidaysLoading = false;
  bool _examinationsEnabled = false;
  final Map<String, HealthRecord> _studentHealthCache = {};
  bool _isLoadingHealth = false;

  // Active Attendance Marking Session (keyed by sectionId for multi-class teachers)
  final Map<String, Map<String, String>> _tempAttendanceBySection = {}; // sectionId -> (studentId -> 'P'|'A')
  final Map<String, Map<String, String>> _tempAttendanceReasonsBySection = {}; // sectionId -> (studentId -> reason)
  final Map<String, bool> _isAttendanceSubmittedTodayBySection = {}; // sectionId -> submitted
  final Map<String, DailyAttendance> _todayAttendanceBySection = {}; // sectionId -> today summary
  // Keep confirmed statuses independent of the editable roll and unsent drafts.
  final _recordedToday = <String, Map<String, String>>{};

  String? recordedToday(Student student) {
    if (!_sameDay || _selectedAcademicYearId == null) return null;
    final section = student.sectionId ?? _teacher?.resolveSectionId(student.studentClass);
    if (getTodayHoliday() != null) return 'school_holiday';
    if (attendanceBlockFor(section) != null) return 'closed';
    return _recordedToday[section]?[student.id];
  }
  String? _activeAttendanceSectionId;

  bool _isLoadingStudents = false;
  bool _isSubmittingAttendance = false;

  // Teacher Own Monthly Attendance & Calendar
  TeacherMonthlyAttendance? _monthlyAttendance;
  bool _isLoadingMonthlyAttendance = false;

  // Read Tracking for Badges
  Set<String> _readNoticeIds = {};

  // A response belongs to the identity and academic context that requested it.
  int _session = 0;
  int _scope = 0;
  int _monthRequest = 0;
  bool _monthUnavailable = false;
  bool get monthUnavailable => _monthUnavailable;
  String? _rosterError;
  String? get rosterError => _rosterError;
  final _pending = <String, Future<void>>{};

  Future<void> _once(String key, Future<void> Function() action) {
    final existing = _pending[key];
    if (existing != null) return existing;
    final done = Completer<void>();
    _pending[key] = done.future;
    Future.sync(action).whenComplete(() {
      if (identical(_pending[key], done.future)) _pending.remove(key);
    }).then(done.complete, onError: done.completeError);
    return done.future;
  }

  bool _valid(int scope) => _loggedIn && scope == _scope && _selectedAcademicYearId != null;
  int get academicContext => _scope;
  AcademicYearItem? get activeYear => _academicYears.length == 1 &&
      _academicYears.single.isCurrent && _academicYears.single.id == _selectedAcademicYearId
      ? _academicYears.single : null;

  void _clearAcademicState() {
    _scope++;
    _monthRequest++;
    _pending.remove('threads');
    _chatCursors.clear();
    _staleChats.clear();
    _threadsStale = false;
    _broadcastStale = false;
    _studentHealthCache.clear();
    _isLoadingHealth = false;
    _parentConversations = [];
    _monthlyAttendance = null;
    _monthUnavailable = false;
    _isLoadingMonthlyAttendance = false;
    _lastAttendanceError = null;
    _isSubmittingAttendance = false;
    _events = [];
    _eventsReady = false;
    _holidaysReady = false;
    _holidays = [];
    _duties.clear();
    _academicYears = [];
    _selectedAcademicYearId = null;
    _rosterError = null;
    _staffNotices = [];
    _notices = [];
    _announcements = [];
    _classUpdates = [];
    _readNoticeIds = {};
    _albums = [];
    _photos.clear();
    _isGalleryLoading = false;
    _isEventsLoading = false;
    _students = [];
    _activeAttendanceSectionId = null;
    _attendanceHistory.clear();
    _resetRolls();
  }

  void _resetSession() {
    _session++;
    _pending.clear();
    _lastSyncTime = null;
    _isLoadingStudents = false;
    _isEventsLoading = false;
    _isGalleryLoading = false;
    _isHolidaysLoading = false;
    _clearAcademicState();
  }

  Future<void> _restoreAcademicCache() async {
    if (!_loggedIn || _teacher == null) return;
    final id = _cacheOwner;
    final raw = _prefs?.getString('veyho_confirmed_year_$id');
    if (raw == null) return;
    try {
      final year = AcademicYearItem.fromJson(jsonDecode(raw));
      final now = DateTime.now();
      if (!year.isCurrent || year.id.isEmpty || now.isBefore(year.startDate) ||
          now.isAfter(DateUtils.dateOnly(year.endDate).add(const Duration(days: 1))) ||
          year.id != _prefs?.getString('veyho_active_academic_year_id_$id')) {
        return;
      }
      _academicYears = [year];
      _selectedAcademicYearId = year.id;
      await _loadReadNoticeIds();
      await _loadCachedNotices();
      await _loadClassUpdates();
      await _loadCachedParentConversations();
      await _loadCachedAlbums();
      await _restoreRolls();
    } catch (_) {
      _clearAcademicState();
    }
  }

  // Getters
  String get language => _language;
  bool get loggedIn => _loggedIn;
  String? get pushOwner => _loggedIn && _teacher != null && _schoolId != null ? _cacheOwner : null;
  bool get mustChangePassword => _mustChangePassword;
  String? _lastLoginError;
  String? get lastLoginError => _lastLoginError;
  Teacher? get teacher => _teacher;
  String? get profilePic => _profilePic;
  Uint8List? _profilePicBytes;
  MemoryImage? _profilePicProvider;
  Uint8List? get profilePicBytes => _profilePicBytes;
  MemoryImage? get profilePicProvider => _profilePicProvider;
  String? _schoolLogoUrl;
  String? get schoolLogoUrl => _schoolLogoUrl;
  String? _schoolLogoBase64;
  String? get schoolLogoBase64 => _schoolLogoBase64;
  Uint8List? _schoolLogoBytes;
  MemoryImage? _schoolLogoProvider;
  Uint8List? get schoolLogoBytes => _schoolLogoBytes;
  MemoryImage? get schoolLogoProvider => _schoolLogoProvider;
  String get currentSchoolName => _teacher?.schoolName ?? schoolConfig.name;
  bool get isLoadingStudents => _isLoadingStudents;

  Uint8List? _decodeBase64Safe(String? b64) {
    if (b64 == null || b64.isEmpty) return null;
    try {
      return base64Decode(b64);
    } catch (e) {
      debugPrint('[AppState] Base64 decode error: $e');
      return null;
    }
  }

  void _setProfilePicBase64(String? b64) {
    if (b64 == null || b64.isEmpty) {
      _profilePic = null;
      _profilePicBytes = null;
      _profilePicProvider = null;
      return;
    }
    if (_profilePic == b64 && _profilePicBytes != null && _profilePicProvider != null) {
      return;
    }
    _profilePic = b64;
    final bytes = _decodeBase64Safe(b64);
    _profilePicBytes = bytes;
    _profilePicProvider = bytes != null ? MemoryImage(bytes) : null;
  }

  void _setSchoolLogoBase64(String? b64) {
    if (b64 == null || b64.isEmpty) {
      _schoolLogoBase64 = null;
      _schoolLogoBytes = null;
      _schoolLogoProvider = null;
      return;
    }
    if (_schoolLogoBase64 == b64 && _schoolLogoBytes != null && _schoolLogoProvider != null) {
      return;
    }
    _schoolLogoBase64 = b64;
    final bytes = _decodeBase64Safe(b64);
    _schoolLogoBytes = bytes;
    _schoolLogoProvider = bytes != null ? MemoryImage(bytes) : null;
  }

  String? get activeAttendanceSectionId {
    if (_activeAttendanceSectionId != null && _activeAttendanceSectionId!.isNotEmpty) {
      return _activeAttendanceSectionId;
    }
    final ids = _teacher?.allClassTeacherSectionIds ?? const [];
    if (ids.isNotEmpty) return ids.first;
    return _teacher?.sectionId;
  }

  String get activeAttendanceClassName =>
      _teacher?.resolveClassDisplayName(activeAttendanceSectionId) ??
      _teacher?.assignedClass ??
      '';

  void setActiveAttendanceSection(String? sectionId, {String? className}) {
    final resolved = (sectionId != null && sectionId.isNotEmpty)
        ? sectionId
        : _teacher?.resolveSectionId(className);
    if (resolved != null && resolved.isNotEmpty) {
      _activeAttendanceSectionId = resolved;
      initTempAttendance(sectionId: resolved, className: className);
      notifyListeners();
    }
  }

  String get _defaultAttendanceSectionKey {
    final active = activeAttendanceSectionId;
    if (active != null && active.isNotEmpty) return active;
    return 'default';
  }

  bool isAttendanceSubmittedForSection(String? sectionId) {
    final key = (sectionId != null && sectionId.isNotEmpty) ? sectionId : _defaultAttendanceSectionKey;
    return _isAttendanceSubmittedTodayBySection[key] == true;
  }

  bool get isAttendanceSubmittedToday => isAttendanceSubmittedForSection(activeAttendanceSectionId);
  bool get isSubmittingAttendance => _isSubmittingAttendance;
  TeacherMonthlyAttendance? get monthlyAttendance => _monthlyAttendance;
  bool get isLoadingMonthlyAttendance => _isLoadingMonthlyAttendance;

  // Read Tracking Getters & Badge Counters
  Set<String> get readNoticeIds => _readNoticeIds;
  bool isNoticeRead(String id) => _readNoticeIds.contains(id);

  int get unreadSchoolNoticesCount =>
      _notices.where((n) => !_readNoticeIds.contains(n.id)).length;

  int get unreadStaffNoticesCount =>
      _staffNotices.where((n) => !_readNoticeIds.contains(n.id)).length;

  int get unreadAnnouncementsCount => 0;

  int get unreadClassUpdatesCount => 0;

  int get unreadParentMessagesCount {
    int total = 0;
    for (final c in _parentConversations) {
      if (c.messages.isEmpty && c.lastMessage.trim().isEmpty) continue;
      if (c.unreadCount > 0) {
        total += c.unreadCount;
      } else if (c.unread) {
        total += 1;
      }
    }
    return total;
  }

  int get totalUnreadCommunicationsCount =>
      unreadSchoolNoticesCount +
      unreadStaffNoticesCount +
      unreadAnnouncementsCount +
      unreadClassUpdatesCount +
      unreadParentMessagesCount;

  final SchoolConfig schoolConfig = SchoolConfig(
    name: 'Veyho School',
    nameMarathi: 'वेहो स्कूल',
    nameHindi: 'वेहो स्कूल',
  );

  List<Student> get students => _students;
  List<Announcement> get announcements => _filterClassAnnouncements(_announcements);
  List<ClassUpdate> get classUpdates => _filterClassUpdates(_classUpdates);
  List<DailyAttendance> get attendanceHistory => _attendanceHistory;
  List<ParentConversation> get parentConversations => _parentConversations;
  List<Duty> get duties => _duties;
  List<StaffNotice> get staffNotices => _staffNotices;
  List<Notice> get notices => _notices;
  List<Event> get events => _events;
  bool get isEventsLoading => _isEventsLoading;
  List<Album> get albums => _albums;
  final _photos = <String,Photo>{};
  int? _cleanedScope;
  void _indexPhotos() {
    _photos.clear();
    for (final album in _albums) {
      for (final photo in album.photos) {
        _photos[photo.id] = photo;
      }
    }
  }

  MediaScope? get mediaScope {
    final year = activeYear;
    final owner = pushOwner;
    final scope = _scope;
    if (year == null || owner == null || !_valid(scope)) return null;
    return MediaScope(owner, year.id, year.startDate, year.endDate,
        () => _valid(scope) && pushOwner == owner && activeYear?.id == year.id);
  }

  String? currentGalleryUrl(String id, bool preview) {
    final photo = _photos[id];
    if (photo == null || activeYear == null || !_loggedIn) return null;
    if (!preview) return photo.url.isEmpty ? null : photo.url;
    if (photo.thumbnailUrl.isEmpty || mediaIdentity(photo.thumbnailUrl) == mediaIdentity(photo.url)) return null;
    return photo.thumbnailUrl;
  }

  NoticeAttachment? currentAttachment(String source, String identity) {
    if (activeYear == null || !_loggedIn) return null;
    final matches = _notices.where((n) => n.id == source).firstOrNull?.attachments ??
        _staffNotices.where((n) => n.id == source).firstOrNull?.attachments ??
        announcements.where((a) => a.id == source).firstOrNull?.attachmentObjects ??
        classUpdates.where((u) => u.id == source).firstOrNull?.attachmentObjects;
    return matches?.where((a) => a.url.isNotEmpty && mediaIdentity(a.url) == identity).firstOrNull;
  }
  bool get isGalleryLoading => _isGalleryLoading;
  List<Holiday> get holidays => _holidays;
  List<AcademicYearItem> get academicYears => _academicYears;
  String? get selectedAcademicYearId => _selectedAcademicYearId;
  bool get isHolidaysLoading => _isHolidaysLoading;
  bool get examinationsEnabled => _examinationsEnabled;
  bool get isLoadingHealth => _isLoadingHealth;

  HealthRecord? getCachedStudentHealth(String studentId) => _studentHealthCache[studentId];

  Future<HealthRecord> fetchStudentHealthRecord(Student student, {bool forceRefresh = false}) async {
    final scope = _scope;
    if (!_valid(scope) || !_students.any((s)=>s.id==student.id)) {
      throw StateError('Student not in current roster');
    }
    if (!forceRefresh && _studentHealthCache.containsKey(student.id)) {
      return _studentHealthCache[student.id]!;
    }
    _isLoadingHealth = true;
    notifyListeners();
    try {
      final record = await TeacherDataService.fetchStudentHealth(student.id, studentFallback: student);
      if (!_valid(scope) || !_students.any((s)=>s.id==student.id)) {
        throw StateError('Teacher context changed');
      }
      _studentHealthCache[student.id] = record;
      return record;
    } finally {
      if (scope == _scope) {
        _isLoadingHealth = false;
        notifyListeners();
      }
    }
  }

  Map<String, String> tempAttendanceForSection(String? sectionId) {
    final key = (sectionId != null && sectionId.isNotEmpty) ? sectionId : _defaultAttendanceSectionKey;
    return _tempAttendanceBySection[key] ?? const {};
  }

  Map<String, String> tempAttendanceReasonsForSection(String? sectionId) {
    final key = (sectionId != null && sectionId.isNotEmpty) ? sectionId : _defaultAttendanceSectionKey;
    return _tempAttendanceReasonsBySection[key] ?? const {};
  }

  DailyAttendance? todayAttendanceForSection(String? sectionId) {
    final key = (sectionId != null && sectionId.isNotEmpty) ? sectionId : _defaultAttendanceSectionKey;
    return _todayAttendanceBySection[key];
  }

  /// Filters [_students] strictly to a single section by [sectionId] UUID or normalized [className].
  List<Student> studentsForSection({String? sectionId, String? className}) {
    final sid = (sectionId != null && sectionId.isNotEmpty) ? sectionId : null;
    final resolvedClass = className ?? _teacher?.resolveClassDisplayName(sid);
    final targetToken = (resolvedClass != null && resolvedClass.isNotEmpty)
        ? Teacher.normalizeClassToken(resolvedClass)
        : '';

    if (sid == null && targetToken.isEmpty) {
      return _students;
    }

    return _students.where((s) {
      if (sid != null && s.sectionId != null && s.sectionId!.isNotEmpty) {
        return s.sectionId == sid;
      }
      if (targetToken.isNotEmpty) {
        return Teacher.normalizeClassToken(s.studentClass) == targetToken;
      }
      return false;
    }).toList();
  }

  Map<String, String> get tempAttendance => tempAttendanceForSection(activeAttendanceSectionId);
  Map<String, String> get tempAttendanceReasons => tempAttendanceReasonsForSection(activeAttendanceSectionId);

  Completer<void>? _initCompleter;

  // Constructor
  AppState() {
    ensureInitialized();
  }

  Future<void> ensureInitialized() async {
    if (_initCompleter != null) {
      return _initCompleter!.future;
    }
    final completer = Completer<void>();
    _initCompleter = completer;
    try {
      await _initPreferences();
    } finally {
      if (!completer.isCompleted) {
        completer.complete();
      }
    }
  }

  Future<AuthBootstrapResult> bootstrapAuth() async {
    await ensureInitialized();
    final refreshToken = await ApiService.getRefreshToken();
    if (refreshToken == null || refreshToken.isEmpty) {
      _resetSession();
      _loggedIn = false;
      return AuthBootstrapResult.unauthenticated;
    }

    try {
      final refreshed = await ApiService.refreshTokenSilently();
      if (refreshed) {
        _loggedIn = true;
        // Silent session re-hydration: Replicates login by fetching /auth/me and syncing fresh models
        // A splash timeout must not launch a second copy of the same refresh.
        await loadLiveData().timeout(const Duration(seconds: 4), onTimeout: () {});
        if (!_loggedIn) return AuthBootstrapResult.unauthenticated;
        return AuthBootstrapResult.authenticated;
      }
    } catch (e) {
      debugPrint('[AppState] Teacher splash proactive refresh error: $e');
    }

    final checkToken = await ApiService.getRefreshToken();
    if (checkToken != null && checkToken.isNotEmpty && _loggedIn) {
      return AuthBootstrapResult.offlineAuthenticated;
    }

    _resetSession();
    _loggedIn = false;
    return AuthBootstrapResult.unauthenticated;
  }

  /// Automated cache invalidation & migration hook triggered when APK is upgraded
  Future<void> _checkAppVersionUpgrade() async {
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      final currentBuild = '${packageInfo.version}+${packageInfo.buildNumber}';
      final storedBuild = _prefs?.getString('veyho_app_build_version');

      if (storedBuild != currentBuild) {
        debugPrint('[AppUpgrade] Teacher App update detected: $storedBuild -> $currentBuild');

        // 1. Wipe stale delta sync watermarks to force full fresh sync of notices, broadcasts, and rosters
        final keys = _prefs?.getKeys() ?? <String>{};
        for (final key in keys) {
          if (key.startsWith('veyho_last_broadcast_sync_') ||
              key.startsWith('veyho_last_teacher_broadcast_sync_') ||
              key.startsWith('veyho_last_sync_')) {
            await _prefs?.remove(key);
          }
        }

        // 2. Clear old cached notices/updates list so cards re-render cleanly
        await _prefs?.remove('cached_notices');
        await _prefs?.remove('cached_class_updates');

        // 3. Update stored build version
        await _prefs?.setString('veyho_app_build_version', currentBuild);
        debugPrint('[AppUpgrade] Cache migration complete for build $currentBuild');
      }
    } catch (e) {
      debugPrint('[AppUpgrade] Version check error: $e');
    }
  }

  // Init Shared Preferences
  Future<void> _initPreferences() async {
    _prefs = await SharedPreferences.getInstance();
    await _checkAppVersionUpgrade();
    
    // Load language
    _language = _prefs?.getString('veyho_language') ?? 'en';
    
    // Load session user
    final userJson = _prefs?.getString('veyho_teacher_user');
    if (userJson != null) {
      try {
        final Map<String, dynamic> userData = json.decode(userJson);
        final storedRole = userData['role']?.toString();
        // RBAC: Reject parent sessions in teacher app
        if (storedRole == 'parent') {
          debugPrint('RBAC: Parent session detected in teacher app storage. Purging.');
          await ApiService.clearTokens();
          await _prefs?.remove('veyho_teacher_user');
          _loggedIn = false;
        } else {
          _loggedIn = userData['loggedIn'] as bool? ?? false;
          _schoolId = userData['schoolId'] as String?;
          _teacherRole = storedRole;
          _examinationsEnabled = userData['examinationsEnabled'] == true;
          if (userData['teacher'] != null) {
            _teacher = Teacher.fromJson(Map<String, dynamic>.from(userData['teacher']));
          }
          final deviceUuid = await _getDeviceUuid();
          final (storedTerms, storedPrivacy) = _readDeviceConsent(
            teacherId: _teacher?.id,
            deviceUuid: deviceUuid,
          );

          _acceptedTermsVersion = userData['acceptedTermsVersion'] as String? ?? storedTerms;
          _acceptedPrivacyVersion = userData['acceptedPrivacyVersion'] as String? ?? storedPrivacy;
        }
      } catch (e) {
        debugPrint('[AppState] Failed to restore veyho_teacher_user: $e');
      }
    }
    
    // Load cached school logo and teacher avatar from flash storage (0 egress)
    if (_teacher != null) {
      _schoolLogoUrl = _prefs?.getString('veyho_cached_school_logo_url_$_cacheOwner');
      _setSchoolLogoBase64(_prefs?.getString('veyho_cached_school_logo_$_cacheOwner'));
      _setProfilePicBase64(
        _prefs?.getString('veyho_teacher_avatar_$_cacheOwner'),
      );
    }

    await _restoreAcademicCache();

    notifyListeners();

  }

  Future<void> _syncMediaAssets(String? logo, String? photo, String owner) async {
    final session = _session;
    bool current() => session == _session && owner == _cacheOwner;

    Future<void> sync(String? url, String key, String revisionKey,
        bool cached, void Function(String) display) async {
      if (url == null || url.isEmpty || !current()) return;
      final identity = mediaIdentity(url);
      if (cached && _prefs?.getString(revisionKey) == identity) return;
      await _once('identity:$session:$key:$identity', () async {
        try {
          final response = await http.get(Uri.parse(url)).timeout(ApiService.readTimeout);
          if (!current() || response.statusCode != 200 || response.bodyBytes.isEmpty) return;
          final encoded = base64Encode(response.bodyBytes);
          if (await _prefs?.setString(key, encoded) != true || !current()) return;
          await _prefs?.setString(revisionKey, identity);
          if (!current()) return;
          display(encoded);
          notifyListeners();
        } catch (_) {
          // Keep the previous revision until a successful read.
        }
      });
    }

    if (logo != null && logo.isNotEmpty && current()) {
      _schoolLogoUrl = logo;
      await _prefs?.setString('veyho_cached_school_logo_url_$owner', logo);
    }
    await sync(logo, 'veyho_cached_school_logo_$owner',
        'veyho_cached_school_logo_path_$owner', _schoolLogoBase64 != null, _setSchoolLogoBase64);
    await sync(photo, 'veyho_teacher_avatar_$owner',
        'veyho_teacher_avatar_path_$owner', _profilePic != null, _setProfilePicBase64);
  }

  // Load Live Data from NestJS API
  
  DateTime? _lastSyncTime;

  /// Background-safe live data synchronization with 5-second debounce.
  Future<void> syncLiveData({bool force = false}) async {
    if (!_loggedIn) return;

    final now = DateTime.now();
    if (!force && _lastSyncTime != null && now.difference(_lastSyncTime!).inSeconds < 5) {
      debugPrint('[AppState] syncLiveData throttled (${now.difference(_lastSyncTime!).inSeconds}s since last sync)');
      return;
    }

    _lastSyncTime = now;
    debugPrint('[AppState] syncLiveData: auto-refreshing teacher live data in background');
    try {
      await loadLiveData(skipGetMe: false, silent: true);
    } catch (e) {
      debugPrint('[AppState] syncLiveData error: $e');
    }
  }

  Teacher _parseTeacherFromUserMap(
    Map<String, dynamic> userMap, {
    String? fallbackMobile,
  }) {
    final String firstName = userMap['firstName'] ?? '';
    final String lastName = userMap['lastName'] ?? '';
    final String fullName = "$firstName $lastName".trim();
    final String role = userMap['role'] ?? 'class_teacher';

    final String apiSchoolName = userMap['schoolName'] as String? ?? 'Veyho School';
    final String? apiAssignedClass = userMap['assignedClass'] as String?;
    final String? apiSectionId = userMap['sectionId'] as String?;
    final String apiEmployeeId = userMap['employeeId'] as String? ?? userMap['employeeCode'] as String? ?? 'EMP-2026-001';

    List<String> parsedSubjects = [];
    if (userMap['subjects'] != null && userMap['subjects'] is List) {
      parsedSubjects = (userMap['subjects'] as List).map((e) => e.toString()).where((s) => s.isNotEmpty).toList();
    }
    if (parsedSubjects.isEmpty) {
      parsedSubjects = ['General'];
    }

    List<String>? parsedAssignedClasses;
    if (userMap['assignedClasses'] != null && userMap['assignedClasses'] is List) {
      parsedAssignedClasses = (userMap['assignedClasses'] as List).map((e) => e.toString()).where((s) => s.isNotEmpty).toList();
    }

    List<ClassSectionAssignment> parsedCtSections = [];
    if (userMap['classTeacherSections'] != null && userMap['classTeacherSections'] is List) {
      parsedCtSections = (userMap['classTeacherSections'] as List)
          .whereType<Map>()
          .map((e) => ClassSectionAssignment.fromJson(Map<String, dynamic>.from(e)))
          .where((c) => c.sectionId.isNotEmpty || c.displayName.isNotEmpty)
          .toList();
    }

    List<ClassSectionAssignment> parsedStSections = [];
    final rawSt = userMap['subjectTeacherSections'] ?? userMap['subjectAssignments'];
    if (rawSt != null && rawSt is List) {
      parsedStSections = rawSt
          .whereType<Map>()
          .map((e) => ClassSectionAssignment.fromJson(Map<String, dynamic>.from(e)))
          .where((c) => c.sectionId.isNotEmpty)
          .toList();
    }

    final String designation = (role == 'class_teacher' || (userMap['roles'] is List && (userMap['roles'] as List).contains('class_teacher')))
        ? 'Class Teacher'
        : 'Subject Teacher';

    final String joiningDate = userMap['joiningDate'] as String? ?? userMap['dateOfJoining'] as String? ?? '01-06-2022';
    final String? apiPhotoUrl = userMap['photoUrl'] as String?;
    final String? apiSchoolLogoUrl = userMap['schoolLogoUrl'] as String?;

    return Teacher(
      id: userMap['id'] ?? 'T001',
      name: fullName.isNotEmpty ? fullName : 'Teacher',
      employeeId: apiEmployeeId,
      mobile: userMap['mobile'] ?? (fallbackMobile ?? ''),
      email: userMap['email'] ?? '',
      designation: designation,
      assignedClass: apiAssignedClass,
      sectionId: apiSectionId,
      assignedClasses: parsedAssignedClasses,
      classTeacherSections: parsedCtSections,
      subjectTeacherSections: parsedStSections,
      subjects: parsedSubjects,
      joiningDate: joiningDate,
      schoolName: apiSchoolName,
      photoUrl: apiPhotoUrl,
      schoolLogoUrl: apiSchoolLogoUrl,
    );
  }

  Future<void> loadLiveData({bool skipGetMe = false, bool silent = false}) =>
      _once('home', () async {
        final session = _session;
        await _pending['roster'];
        if (session == _session) {
          await _loadLiveData(skipGetMe: skipGetMe, silent: silent);
        }
      });

  Future<void> refreshRoster() => _pending['home'] ??
      _once('roster', () => _loadLiveData(rosterOnly: true));

  Future<void> _loadLiveData({bool skipGetMe = false, bool silent = false, bool rosterOnly = false}) async {
    final session = _session;
    if (!_loggedIn) return;

    if (!silent) {
      _isLoadingStudents = true;
      notifyListeners();
    }

    try {
      // Refresh current teacher details from /auth/me if available and not skipped
      if (!skipGetMe) {
        try {
          final meResponse = await AuthService.getMe();
          if (session != _session) return;
          final userMap = meResponse['user'] as Map<String, dynamic>?;
          if (userMap != null) {
            final String role = userMap['role'] ?? 'class_teacher';
            if (role == 'parent' ||
                (_teacher != null && userMap['id'] != _teacher!.id) ||
                (_schoolId != null && userMap['schoolId'] != _schoolId)) {
              await logout();
              return;
            }
            _schoolId = userMap['schoolId'] as String?;
            _examinationsEnabled = (meResponse['enabledModules'] as List?)?.contains('examinations') == true;
            _teacher = _parseTeacherFromUserMap(userMap, fallbackMobile: _teacher?.mobile);
            final assigned = _teacher!.allClassTeacherSectionIds;
            if (!assigned.contains(_activeAttendanceSectionId)) _activeAttendanceSectionId = null;
            for (final key in _savedRolls.keys.toList()) {
              if (!assigned.contains(key)) {
                _forgetRoll(key);
                _tempAttendanceBySection.remove(key);
                _tempAttendanceReasonsBySection.remove(key);
              }
            }
            final deviceUuid = await _getDeviceUuid();
            if (session != _session) return;
            final (storedTerms, storedPrivacy) = _readDeviceConsent(
              teacherId: _teacher?.id,
              deviceUuid: deviceUuid,
            );
            final serverTerms = meResponse['acceptedTermsVersion'] as String? ??
                userMap['acceptedTermsVersion'] as String?;
            final serverPrivacy = meResponse['acceptedPrivacyVersion'] as String? ??
                userMap['acceptedPrivacyVersion'] as String?;
            if (serverTerms != null && serverTerms.isNotEmpty) {
              _acceptedTermsVersion = serverTerms;
              await _prefs?.setString(
                _deviceConsentKey('terms', _teacher!.id, deviceUuid),
                serverTerms,
              );
            } else {
              _acceptedTermsVersion ??= storedTerms;
            }
            if (serverPrivacy != null && serverPrivacy.isNotEmpty) {
              _acceptedPrivacyVersion = serverPrivacy;
              await _prefs?.setString(
                _deviceConsentKey('privacy', _teacher!.id, deviceUuid),
                serverPrivacy,
              );
            } else {
              _acceptedPrivacyVersion ??= storedPrivacy;
            }

            // Sync media assets with local cache for 0-egress fast rendering
            if (session != _session) return;
            if (!rosterOnly) {
              await _syncMediaAssets(
                _teacher!.schoolLogoUrl,
                _teacher!.photoUrl,
                _cacheOwner,
              );
            }
            if (session != _session) return;
            await _persistTeacherUser(role: role);
          }
        } catch (e) {
          if (session == _session) _rosterError = 'Could not refresh your assignments. Please retry.';
          return;
        }
      }

      if (session != _session || _teacher == null) return;
      final teacherSectionIds = _teacher!.allClassTeacherSectionIds;
      await _resolveYear();
      if (session != _session || activeYear == null) return;
      final scope = _scope;
      if (!_sameDay) _resetRolls();
      _rosterError = null;
      // Run independent data fetching pipelines concurrently
      await Future.wait([
        // Pipeline 1: Live students, attendance percentages, and today's attendance sessions across all assigned sections
        () async {
          try {
            var reportSections = teacherSectionIds;
            var liveStudents = await TeacherDataService.fetchStudents(
              sectionIds: teacherSectionIds, academicYearId: activeYear!.id,
            );
            if (!_valid(scope)) return;
            if (liveStudents.isEmpty && teacherSectionIds.isNotEmpty) {
              // A dual-role teacher may also have a distinct subject roster.
              final other = _teacher!.subjectTeacherSections.map((s)=>s.sectionId)
                  .where((id)=>id.isNotEmpty && !teacherSectionIds.contains(id)).toSet();
              if (other.isNotEmpty) {
                reportSections = other.toList();
                liveStudents = await TeacherDataService.fetchStudents(
                  academicYearId:activeYear!.id, sectionIds:reportSections);
              }
            }
            if (!_valid(scope)) return;
            final ids = liveStudents.map((s) => s.id).toSet();
            _studentHealthCache.removeWhere((id, _) => !ids.contains(id));
            _students = liveStudents;
            for (final key in _savedRolls.keys.toList()) {
              if (studentsForSection(sectionId:key).isEmpty) {
                _forgetRoll(key);
                _tempAttendanceBySection.remove(key);
                _tempAttendanceReasonsBySection.remove(key);
              }
            }

            try {
              final attPercentages = liveStudents.isEmpty ? <String,double>{} :
                  await TeacherDataService.fetchStudentAttendancePercentages(
                academicYearId: activeYear!.id,
                yearStart: activeYear!.startDate,
                sectionIds: reportSections,
              );
              if (!_valid(scope)) return;
              if (attPercentages.isNotEmpty) {
                _students = _students.map((s) {
                  if (attPercentages.containsKey(s.id)) {
                    return s.copyWith(attendancePercentage: attPercentages[s.id]);
                  }
                  return s;
                }).toList();
              }
            } catch (attErr) {
              debugPrint("Error fetching student attendance percentages: $attErr");
            }

            // Sequenced after _students loads so initTempAttendance & absentToday flags match populated rosters
            try {
              if (!_valid(scope)) return;
              await fetchTodayAttendanceSession();
            } catch (e) {
              debugPrint("Error fetching today attendance session: $e");
            }
          } catch (e) {
            if (_valid(scope)) _rosterError = 'Unable to refresh students. Please retry.';
          }
        }(),
        if (!rosterOnly) ...[
          _loadHolidays(),
          syncBroadcasts(),
          refreshEvents(silent: true),
          fetchParentConversations(),
          fetchGallery(silent: true),
        ],
      ]);
      if (!_valid(scope)) return;
      // Fetch live subject assignments if current subjects are empty or default to General
      if (_teacher != null && (_teacher!.subjects.isEmpty || _teacher!.subjects.contains('General'))) {
        try {
          final liveSubjects = await TeacherDataService.fetchSubjectAssignments(_teacher!.id);
          if (!_valid(scope)) return;
          if (liveSubjects.isNotEmpty) {
            _teacher = _teacher!.copyWith(subjects: liveSubjects);
          }
        } catch (e) {
          debugPrint("Error fetching live subject assignments: $e");
        }
      }

      // Persist updated teacher data into preferences without dropping role or consent fields
      await _persistTeacherUser();

      if (_valid(scope) && _rosterError == null) initTempAttendance();
    } catch (e) {
      if (session == _session) _rosterError = 'Could not refresh school data. Please retry.';
    } finally {
      if (session == _session) {
        _isLoadingStudents = false;
        notifyListeners();
      }
    }
  }

  // i18n Translate Helper
  String translate(String key) {
    Map<String, String> dict;
    if (_language == 'mr') {
      dict = AppTranslations.mr;
    } else if (_language == 'hi') {
      dict = AppTranslations.hi;
    } else {
      dict = AppTranslations.en;
    }
    return dict[key] ?? key;
  }

  // Update Language
  Future<void> setLanguage(String lang) async {
    _language = lang;
    await _prefs?.setString('veyho_language', lang);
    notifyListeners();
  }

  Future<void> confirmProfileRevision(String url, String encoded) async {
    if (_loggedIn && _profilePic == encoded) {
      await _prefs?.setString('veyho_teacher_avatar_path_$_cacheOwner', mediaIdentity(url));
    }
  }

  // Update Profile Picture
  Future<void> updateProfilePic(String? picBase64) async {
    if (_teacher == null) return;
    _setProfilePicBase64(picBase64);
    if (picBase64 != null) {
      await _prefs?.setString('veyho_teacher_avatar_$_cacheOwner', picBase64);
    } else {
      await _prefs?.remove('veyho_teacher_avatar_$_cacheOwner');
    }
    notifyListeners();
  }

  // Login Logic
  Future<bool> login(String mobile, String password) async {
    _lastLoginError = null;
    if (mobile.isEmpty || password.isEmpty) return false;

    try {
      final response = await AuthService.login(
        emailOrMobile: mobile,
        password: password,
      );

      final userMap = response['user'] as Map<String, dynamic>?;
      if (userMap != null) {
        // Role validation: Ensure user has a valid teacher role
        final String userRole = userMap['role']?.toString() ?? '';
        final List rolesList = userMap['roles'] is List ? (userMap['roles'] as List) : [];
        final roles = rolesList.map((r) => r.toString()).toList();
        if (userRole.isNotEmpty && !roles.contains(userRole)) {
          roles.add(userRole);
        }

        const validTeacherRoles = ['class_teacher', 'subject_teacher', 'teacher'];
        final isTeacher = roles.any((r) => validTeacherRoles.contains(r));

        if (!isTeacher) {
          _lastLoginError = 'Access restricted to teachers only.';
          await ApiService.clearTokens();
          return false;
        }
        final String role = userMap['role'] ?? 'class_teacher';
        final loadedTeacher = _parseTeacherFromUserMap(userMap, fallbackMobile: mobile);

        _mustChangePassword = (response['mustChangePassword'] == true) || (userMap['mustChangePassword'] == true);
        final deviceUuid = await _getDeviceUuid();
        final (storedTerms, storedPrivacy) = _readDeviceConsent(
          teacherId: loadedTeacher.id,
          deviceUuid: deviceUuid,
        );

        _acceptedTermsVersion = response['acceptedTermsVersion'] as String? ??
            userMap['acceptedTermsVersion'] as String? ??
            storedTerms;

        _acceptedPrivacyVersion = response['acceptedPrivacyVersion'] as String? ??
            userMap['acceptedPrivacyVersion'] as String? ??
            storedPrivacy;

        if (_acceptedTermsVersion != null && _acceptedTermsVersion!.isNotEmpty) {
          await _prefs?.setString(
            _deviceConsentKey('terms', loadedTeacher.id, deviceUuid),
            _acceptedTermsVersion!,
          );
        }
        if (_acceptedPrivacyVersion != null && _acceptedPrivacyVersion!.isNotEmpty) {
          await _prefs?.setString(
            _deviceConsentKey('privacy', loadedTeacher.id, deviceUuid),
            _acceptedPrivacyVersion!,
          );
        }

        _resetSession();
        _loggedIn = true;
        _schoolId = userMap['schoolId'] as String?;
        _teacher = loadedTeacher;
        _examinationsEnabled = (response['enabledModules'] as List?)?.contains('examinations') == true;
        _teacherRole = role;

        await _persistTeacherUser(role: role);
        _setProfilePicBase64(
          _prefs?.getString('veyho_teacher_avatar_$_cacheOwner'),
        );
        _syncMediaAssets(loadedTeacher.schoolLogoUrl, loadedTeacher.photoUrl, _cacheOwner);
        await _restoreAcademicCache();
        notifyListeners();

        // Defer heavy background syncs until after mandatory password change is completed.
        if (!_mustChangePassword) {
          // Home requests notification permission and registers the device.
          loadLiveData(skipGetMe: true);
        }

        return true;
      }
      return false;
    } catch (e) {
      debugPrint("API login failed: $e");
      String msg = e.toString().replaceAll('Exception: ', '').trim();
      if (msg.toLowerCase().startsWith('network error:')) {
        msg = msg.substring('network error:'.length).trim();
      }
      _lastLoginError = msg.isNotEmpty ? msg : 'Invalid Mobile Number or Password';
      return false;
    }
  }

  // Change Password
  Future<String?> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    try {
      final wasMustChangePassword = _mustChangePassword;
      await AuthService.changePassword(
        currentPassword: currentPassword,
        newPassword: newPassword,
      );
      _mustChangePassword = false;
      notifyListeners();
      if (wasMustChangePassword) {
        _registerDeviceToken();
        loadLiveData(skipGetMe: false);
      }
      return null;
    } catch (e) {
      debugPrint("AppState.changePassword error: $e");
      final err = e.toString().replaceAll('Exception: ', '').trim();
      if (err.contains('invalid_current_password') || err.toLowerCase().contains('invalid current') || err.toLowerCase().contains('current password')) {
        return 'Current temporary password is incorrect';
      }
      if (err.contains('cannot be the same')) {
        return 'New password cannot be the same as current password';
      }
      return err.isNotEmpty ? err : 'Failed to update password. Please try again.';
    }
  }

  // Logout Logic
  Future<void> logout() async {
    _resetSession();
    _loggedIn = false;
    _mustChangePassword = false;
    _schoolId = null;
    _teacher = null;
    _teacherRole = null;
    _examinationsEnabled = false;
    _acceptedTermsVersion = null;
    _acceptedPrivacyVersion = null;
    _activeLegalDocs = null;
    _setProfilePicBase64(null);
    _schoolLogoUrl = null;
    _setSchoolLogoBase64(null);
    NotificationNavigationService.activeChatThreadId = null;
    NotificationNavigationService.activeChatParentId = null;
    await _removeDeviceToken();
    await AuthService.logout();
    await _prefs?.remove('veyho_teacher_user');
    notifyListeners();
  }

  // Device Token Registration & Removal for FCM Push Pipeline
  Future<void> _registerDeviceToken() async {
    if (!_loggedIn) return;
    try {
      await NotificationNavigationService.requestPermissionAndRegister();
    } catch (e) {
      debugPrint("Device token registration error: $e");
    }
  }

  Future<void> _removeDeviceToken() async {
    try {
      await NotificationNavigationService.unregisterDeviceToken();
      await _prefs?.remove('veyho_device_token');
    } catch (e) {
      debugPrint("Device token removal error: $e");
    }
  }

  // Read Tracking Persistence & Live Sync Helpers
  Future<void> _loadReadNoticeIds() async {
    final teacherId = _cacheOwner;
    final list = _prefs?.getStringList('veyho_read_broadcasts_$teacherId') ?? [];
    _readNoticeIds = list.toSet();
  }

  Future<void> _saveReadNoticeIds() async {
    final teacherId = _cacheOwner;
    await _prefs?.setStringList('veyho_read_broadcasts_$teacherId', _readNoticeIds.toList());
  }

  Future<void> markNoticeAsRead(String id) => _markBroadcasts([id]);
  Future<void> markStaffNoticeAsRead(String id) => markNoticeAsRead(id);
  Future<void> markAnnouncementAsRead(String id) => markNoticeAsRead(id);
  Future<void> markClassUpdateAsRead(String id) => markNoticeAsRead(id);
  Future<void> markAllSchoolNoticesAsRead() => _markBroadcasts(_notices.map((n) => n.id));
  Future<void> markAllStaffNoticesAsRead() => _markBroadcasts(_staffNotices.map((n) => n.id));
  Future<void> markAllAnnouncementsAsRead() => _markBroadcasts(announcements.map((a) => a.id));
  Future<void> markAllClassUpdatesAsRead() => _markBroadcasts(classUpdates.map((u) => u.id));

  Future<void> _markBroadcasts(Iterable<String> ids) async {
    final scope = _scope;
    final year = activeYear;
    if (!_valid(scope) || year == null) return;
    final unread = ids.where((id) => id.isNotEmpty && !_readNoticeIds.contains(id)).toSet();
    if (unread.isEmpty) return;
    _readNoticeIds.addAll(unread);
    notifyListeners();
    final remote = unread.where((id) => !id.startsWith('CU') && !id.startsWith('A')).toList();
    for (var i = 0; i < remote.length && _valid(scope); i += 200) {
      final batch = remote.skip(i).take(200).toList();
      try {
        await ApiService.post('/communication/broadcasts/read-batch', {'ids': batch, 'yearId': year.id});
      } catch (_) {
        if (!_valid(scope)) return;
        _readNoticeIds.removeAll(remote.skip(i));
        notifyListeners();
        break;
      }
    }
    if (_valid(scope)) await _saveReadNoticeIds();
  }

  // Academic Year Check Helper
  bool _isWithinCurrentAcademicYear(String? dateStr) {
    if (dateStr == null || dateStr.isEmpty) return true;
    try {
      final dt = DateTime.parse(dateStr);
      final currentYear = activeYear;
      if (currentYear == null) return false;
      final ayStart = currentYear.startDate;
      final ayEnd = DateTime(currentYear.endDate.year, currentYear.endDate.month, currentYear.endDate.day, 23, 59, 59);
      return dt.isAfter(ayStart.subtract(const Duration(seconds: 1))) &&
             dt.isBefore(ayEnd.add(const Duration(seconds: 1)));
    } catch (_) {
      return true;
    }
  }

  // Refresh and sort all broadcasts by timestamp within Academic Year
  Future<void> _loadCachedNotices() async {
    final teacherId = _cacheOwner;
    try {
      final staffStored = _prefs?.getString('veyho_teacher_staff_notices_$teacherId');
      if (staffStored != null && staffStored.isNotEmpty) {
        final List<dynamic> list = json.decode(staffStored);
        _staffNotices = list.map((item) => StaffNotice.fromJson(item as Map<String, dynamic>)).toList();
        _staffNotices.sort((a, b) {
          final dtA = DateTime.tryParse(a.fullDate ?? a.date) ?? DateTime(1970);
          final dtB = DateTime.tryParse(b.fullDate ?? b.date) ?? DateTime(1970);
          return dtB.compareTo(dtA);
        });
      }
      final schoolStored = _prefs?.getString('veyho_teacher_school_notices_$teacherId');
      if (schoolStored != null && schoolStored.isNotEmpty) {
        final List<dynamic> list = json.decode(schoolStored);
        _notices = list.map((item) => Notice.fromJson(item as Map<String, dynamic>)).toList();
        _notices.sort((a, b) {
          final dtA = DateTime.tryParse(a.fullDate ?? a.date) ?? DateTime(1970);
          final dtB = DateTime.tryParse(b.fullDate ?? b.date) ?? DateTime(1970);
          return dtB.compareTo(dtA);
        });
      }
      final annStored = _prefs?.getString('veyho_teacher_announcements_$teacherId');
      if (annStored != null && annStored.isNotEmpty) {
        final List<dynamic> list = json.decode(annStored);
        _announcements = list
            .map((item) => Announcement.fromJson(item as Map<String, dynamic>))
            .where((a) => _isWithinCurrentAcademicYear(a.fullDate ?? a.date))
            .toList();
        _announcements.sort((a, b) {
          final dtA = DateTime.tryParse(a.fullDate ?? a.date) ?? DateTime(1970);
          final dtB = DateTime.tryParse(b.fullDate ?? b.date) ?? DateTime(1970);
          return dtB.compareTo(dtA);
        });
      }
    } catch (e) {
      debugPrint("Error loading cached notices: $e");
    }
  }

  Future<void> _saveCachedNotices({bool strict = false}) async {
    final teacherId = _cacheOwner;
    try {
      final staffJson = _staffNotices.map((n) => n.toJson()).toList();
      if (await _prefs?.setString('veyho_teacher_staff_notices_$teacherId', json.encode(staffJson)) != true && strict) throw StateError('Cache write failed');

      final schoolJson = _notices.map((n) => n.toJson()).toList();
      if (await _prefs?.setString('veyho_teacher_school_notices_$teacherId', json.encode(schoolJson)) != true && strict) throw StateError('Cache write failed');

      final annJson = _announcements.map((a) => a.toJson()).toList();
      if (await _prefs?.setString('veyho_teacher_announcements_$teacherId', json.encode(annJson)) != true && strict) throw StateError('Cache write failed');
    } catch (e) {
      if (strict) rethrow;
      debugPrint("Error saving cached notices: $e");
    }
  }

  // Class Update normalization and fingerprinting helpers
  String _normalizeClassUpdateText(String s) {
    var cleaned = s.replaceAll(RegExp(r'\bdue(\s+date)?\s*:\s*.*$', caseSensitive: false), '');
    cleaned = cleaned.replaceAll(RegExp(r'\b(regards|with regards|thanks|thank you)\b.*$', caseSensitive: false, dotAll: true), '');
    return cleaned.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();
  }

  String _makeClassUpdateFingerprint(ClassUpdate u) {
    var subj = u.subject.trim().toLowerCase();
    if (subj.isEmpty || subj == 'general') {
      if (u.title.toLowerCase().contains('science')) {
        subj = 'science';
      } else if (u.title.toLowerCase().contains('math')) {
        subj = 'mathematics';
      } else if (u.title.toLowerCase().contains('english')) {
        subj = 'english';
      }
    }
    final cls = _canonicalClass(u.classTarget);
    final norm = _normalizeClassUpdateText(u.description);
    final core = norm.length > 40 ? norm.substring(0, 40) : norm;
    return "${u.type.trim().toLowerCase()}_${cls}_${subj}_$core";
  }

  /// Normalizes class/grade strings (e.g. "Grade 5 - A", "Class 5 A") into a canonical token ("5a")
  String _canonicalClass(String s) {
    return s
        .toLowerCase()
        .replaceAll('grade', '')
        .replaceAll('class', '')
        .replaceAll('-', '')
        .replaceAll(' ', '')
        .replaceAll(RegExp(r'[^a-z0-9]'), '')
        .trim();
  }

  /// Collects all canonical class tokens the currently authenticated teacher is assigned to
  List<String> _getTeacherCanonicalClasses() {
    final teacherClasses = <String>[];
    if (_teacher == null) return teacherClasses;
    void addClass(String raw) {
      if (raw.isEmpty) return;
      final norm = _canonicalClass(raw);
      if (norm.isNotEmpty && !teacherClasses.contains(norm)) {
        teacherClasses.add(norm);
      }
    }

    for (final c in _teacher!.allClassTeacherDisplayNames) {
      addClass(c);
    }
    if (_teacher!.assignedClasses != null) {
      for (final c in _teacher!.assignedClasses!) {
        addClass(c);
      }
    }
    return teacherClasses;
  }

  List<ClassUpdate> _filterClassUpdates(List<ClassUpdate> updates) {
    final teacherClasses = _getTeacherCanonicalClasses();
    return updates.where((u) {
      final isAuthoredByTeacher = (_teacher?.id != null && u.teacherId == _teacher!.id) ||
          (_teacher?.name != null && u.teacherName.toLowerCase() == _teacher!.name.toLowerCase());
      if (isAuthoredByTeacher) return true;

      if (teacherClasses.isEmpty) return false;

      final targetNorm = _canonicalClass(u.classTarget);
      if (targetNorm.isEmpty || targetNorm == 'all') return false;

      return teacherClasses.contains(targetNorm);
    }).toList();
  }

  List<Announcement> _filterClassAnnouncements(List<Announcement> announcements) {
    final teacherClasses = _getTeacherCanonicalClasses();
    return announcements.where((a) {
      if (a.scope == 'Staff' || a.scope == 'School') {
        return false;
      }

      if (a.broadcastType != BroadcastType.classNotice) {
        return false;
      }

      final isAuthoredByTeacher = (_teacher?.id != null && a.authorId == _teacher!.id) ||
          (_teacher?.name != null && a.author.toLowerCase() == _teacher!.name.toLowerCase());

      if (isAuthoredByTeacher) {
        return true;
      }

      if (a.scope == 'Class' || a.scope == 'Direct') {
        if (teacherClasses.isEmpty || a.classScope == null || a.classScope!.isEmpty) {
          return false;
        }
        if (a.classScope!.toLowerCase().trim() == 'class notice') {
          return false;
        }

        final targetNorm = _canonicalClass(a.classScope!);
        if (targetNorm.isEmpty || targetNorm == 'notice') return false;

        return teacherClasses.contains(targetNorm);
      }

      return false;
    }).toList();
  }

  /// Automatically clears delta sync watermarks, cleans up previous academic year cached
  /// data, and triggers storage file cleanup if the academic year has rolled over.
  Future<void> _checkAndPurgePriorAcademicYearCache(AcademicYearItem activeYear) async {
    final teacherId = _cacheOwner;
    final storedYearIdKey = 'veyho_active_academic_year_id_$teacherId';
    final watermarkKey = 'veyho_last_broadcast_sync_$teacherId';
    final lastKnownYearId = _prefs?.getString(storedYearIdKey);
    final media = mediaScope;
    if (_cleanedScope != _scope && media != null) {
      try {
        await media.cleanup();
        if (!media.valid()) return;
        _cleanedScope = _scope;
      } catch (_) {
        if (!media.valid()) return;
      }
    }

    if (lastKnownYearId != null && lastKnownYearId != activeYear.id) {
      debugPrint('[AppState] Academic year rollover detected ($lastKnownYearId -> ${activeYear.id}). Purging prior academic year cache.');
      // 1. Invalidate delta sync watermark so next sync does a full baseline ingestion with dateFrom = activeYear.startDate
      await _prefs?.remove(watermarkKey);
      await _prefs?.remove('veyho_teacher_parent_conversations_${teacherId}_$lastKnownYearId');
      if (!_loggedIn || teacherId != _cacheOwner) return;
      // 2. Purge in-memory records older than active academic year start date
      final threshold = activeYear.startDate;
      _staffNotices.removeWhere((n) {
        final dt = DateTime.tryParse(n.fullDate ?? n.date);
        return dt != null && dt.isBefore(threshold);
      });
      _notices.removeWhere((n) {
        final dt = DateTime.tryParse(n.fullDate ?? n.date);
        return dt != null && dt.isBefore(threshold);
      });
      _announcements.removeWhere((a) {
        final dt = DateTime.tryParse(a.fullDate ?? a.date);
        return dt != null && dt.isBefore(threshold);
      });
      _classUpdates.removeWhere((u) {
        final dt = DateTime.tryParse(u.date);
        return dt != null && dt.isBefore(threshold);
      });

      // 3. Prune orphan IDs from _readNoticeIds
      final activeIds = <String>{
        ..._staffNotices.map((n) => n.id),
        ..._notices.map((n) => n.id),
        ..._announcements.map((a) => a.id),
        ..._classUpdates.map((u) => u.id),
      };
      _readNoticeIds.removeWhere((id) => !activeIds.contains(id));

      // 4. Save cleaned collections to local cache
      await _saveCachedNotices();
      await _saveClassUpdates();
      await _saveReadNoticeIds();

      // Purge in-memory albums older than active academic year start date
      _albums.removeWhere((a) {
        final dt = DateTime.tryParse(a.eventDate);
        return dt != null && dt.isBefore(threshold);
      });
      await _saveCachedAlbums();

      _indexPhotos();

      // 6. Update stored academic year ID
      await _prefs?.setString(storedYearIdKey, activeYear.id);
      notifyListeners();
    } else if (lastKnownYearId == null) {
      // First boot / baseline setup
      await _prefs?.setString(storedYearIdKey, activeYear.id);
    }
  }

  /// Unified sync pipeline for all broadcasts, school circulars, staff notices, and class updates.
  /// Bounded strictly to the active academic year start date when full, or incrementally using delta watermark.
  bool _broadcastStale = false;
  bool get broadcastStale => _broadcastStale;

  Future<void> syncBroadcasts({bool forceFull = false}) =>
      _once('broadcasts:$_scope', () => _syncBroadcasts(forceFull));

  Future<void> _syncBroadcasts(bool forceFull) async {
    final scope = _scope;
    final currentYear = activeYear;
    if (!_valid(scope) || currentYear == null) return;
    final teacherId = _cacheOwner;
    final watermarkKey = 'veyho_last_broadcast_sync_$teacherId';
    final ayStart = currentYear.startDate;

    // 2. Determine query parameters: since vs dateFrom
    String? since;
    String? dateFrom;
    final lastSync = _prefs?.getString(watermarkKey);

    if (forceFull || lastSync == null || lastSync.isEmpty) {
      // Cold start or forced manual pull-to-refresh: strictly bounded to active academic year start date!
      dateFrom = ayStart.toUtc().toIso8601String();
    } else {
      // Incremental delta sync
      since = lastSync;
    }

    try {
      final syncResult = await TeacherDataService.fetchAllBroadcastsUnified(
        teacherYearId: currentYear.id,
        stillCurrent: () => _valid(scope),
        since: since,
        dateFrom: dateFrom,
      );
      if (!_valid(scope)) return;
      final recalled = syncResult.recalledIds;
      if (recalled.isNotEmpty) {
        _announcements.removeWhere((item) => recalled.contains(item.id));
        _notices.removeWhere((item) => recalled.contains(item.id));
        _classUpdates.removeWhere((item) => recalled.contains(item.id));
        await _saveCachedNotices();
        await _saveClassUpdates();
        if (!_valid(scope)) return;
        notifyListeners();
      }
      final liveAnnouncements = syncResult.announcements;
      final liveUpdates = syncResult.classUpdates;
      final isDelta = (since != null && since.isNotEmpty);

      // --- Part 1: Process Class Updates ---
      if (!isDelta) {
        // Cold start / full refresh:
        {
          final Map<String, ClassUpdate> dedupContentMap = {};
          for (final u in liveUpdates) {
            final fp = _makeClassUpdateFingerprint(u);
            if (!dedupContentMap.containsKey(fp)) {
              dedupContentMap[fp] = u;
              final isAuthored = (_teacher?.id != null && u.teacherId == _teacher!.id) ||
                  (_teacher?.name != null && u.teacherName.toLowerCase() == _teacher!.name.toLowerCase());
              if (isAuthored) {
                _readNoticeIds.add(u.id);
              }
            }
          }
          // Merge any unsynced local pending updates (e.g. temporary CU... ids)
          for (final u in _classUpdates) {
            if (u.id.startsWith('CU')) {
              final fp = _makeClassUpdateFingerprint(u);
              if (!dedupContentMap.containsKey(fp)) {
                dedupContentMap[fp] = u;
              }
            }
          }
          final mergedList = _filterClassUpdates(
            dedupContentMap.values.where((u) => _isWithinCurrentAcademicYear(u.date)).toList(),
          );
          mergedList.sort((a, b) => b.date.compareTo(a.date));
          _classUpdates = mergedList;
        }
      } else {
        // Delta sync: upsert new/modified class updates
        if (liveUpdates.isNotEmpty) {
          final existingMap = <String, ClassUpdate>{};
          final replaced = liveUpdates.map((u) => u.id).toSet();
          for (final u in _classUpdates) {
            if (replaced.contains(u.id)) continue;
            existingMap[_makeClassUpdateFingerprint(u)] = u;
          }
          for (final u in liveUpdates) {
            final fp = _makeClassUpdateFingerprint(u);
            existingMap[fp] = u;
            final isAuthored = (_teacher?.id != null && u.teacherId == _teacher!.id) ||
                (_teacher?.name != null && u.teacherName.toLowerCase() == _teacher!.name.toLowerCase());
            if (isAuthored) {
              _readNoticeIds.add(u.id);
            }
          }
          final mergedList = _filterClassUpdates(
            existingMap.values.where((u) => _isWithinCurrentAcademicYear(u.date)).toList(),
          );
          mergedList.sort((a, b) => b.date.compareTo(a.date));
          _classUpdates = mergedList;
        }
      }

      // --- Part 2: Process Announcements (Staff, School, Class Notices) ---
      if (!isDelta) {
        // Empty full responses also invalidate previously visible items.
        {
          for (final a in liveAnnouncements) {
            final isAuthoredByTeacher = (_teacher?.id != null && a.authorId == _teacher!.id) ||
                (_teacher?.name != null && a.author.toLowerCase() == _teacher!.name.toLowerCase());
            if (a.isRead || isAuthoredByTeacher) {
              _readNoticeIds.add(a.id);
            }
          }

          final ayAnnouncements = liveAnnouncements
              .where((a) => _isWithinCurrentAcademicYear(a.fullDate ?? a.date))
              .toList();
          ayAnnouncements.sort((a, b) {
            final dtA = DateTime.tryParse(a.fullDate ?? a.date) ?? DateTime(1970);
            final dtB = DateTime.tryParse(b.fullDate ?? b.date) ?? DateTime(1970);
            return dtB.compareTo(dtA);
          });

          // Staff Notices
          final staffList = ayAnnouncements.where((a) => a.scope == 'Staff').toList();
          _staffNotices = staffList.map((a) => StaffNotice(
            id: a.id,
            title: a.title,
            message: a.message,
            author: a.author,
            date: a.date,
            time: a.time,
            fullDate: a.fullDate,
            category: '',
            attachments: a.attachmentObjects,
          )).toList();

          // School Notices
          final schoolList = ayAnnouncements.where((a) => a.scope == 'School').toList();
          _notices = schoolList.map((a) => Notice(
            id: a.id,
            source: a.author,
            title: a.title,
            body: a.message,
            date: a.date,
            time: a.time,
            fullDate: a.fullDate,
            attachments: a.attachmentObjects,
          )).toList();

          // Class Announcements (preserve unsynced temporary entries if not yet returned by server)
          final filteredLive = _filterClassAnnouncements(ayAnnouncements);
          final pendingTemps = _announcements.where((existing) {
            if (!existing.id.startsWith('A')) return false;
            return !filteredLive.any((incoming) => _isMatchingTempAnnouncement(existing, incoming));
          }).toList();
          _announcements = _dedupeAnnouncementsById([...pendingTemps, ...filteredLive]);
        }
      } else {
        // Delta sync: upsert new/updated announcements into in-memory collections
        if (liveAnnouncements.isNotEmpty) {
          for (final a in liveAnnouncements) {
            final isAuthoredByTeacher = (_teacher?.id != null && a.authorId == _teacher!.id) ||
                (_teacher?.name != null && a.author.toLowerCase() == _teacher!.name.toLowerCase());
            if (a.isRead || isAuthoredByTeacher) {
              _readNoticeIds.add(a.id);
            }

            if (!_isWithinCurrentAcademicYear(a.fullDate ?? a.date)) continue;

            if (a.scope == 'Staff') {
              final staffItem = StaffNotice(
                id: a.id,
                title: a.title,
                message: a.message,
                author: a.author,
                date: a.date,
                time: a.time,
                fullDate: a.fullDate,
                category: '',
                attachments: a.attachmentObjects,
              );
              final idx = _staffNotices.indexWhere((n) => n.id == a.id);
              if (idx >= 0) {
                _staffNotices[idx] = staffItem;
              } else {
                _staffNotices.insert(0, staffItem);
              }
            } else if (a.scope == 'School') {
              final noticeItem = Notice(
                id: a.id,
                source: a.author,
                title: a.title,
                body: a.message,
                date: a.date,
                time: a.time,
                fullDate: a.fullDate,
                attachments: a.attachmentObjects,
              );
              final idx = _notices.indexWhere((n) => n.id == a.id);
              if (idx >= 0) {
                _notices[idx] = noticeItem;
              } else {
                _notices.insert(0, noticeItem);
              }
            }
          }

          // Also update class announcements for delta, replacing matching temp 'A...' IDs in place
          final newClassAnnouncements = _filterClassAnnouncements(liveAnnouncements);
          for (final a in newClassAnnouncements) {
            final exactIdx = _announcements.indexWhere((n) => n.id == a.id);
            if (exactIdx >= 0) {
              _announcements[exactIdx] = a;
            } else {
              final tempIdx = _announcements.indexWhere(
                (n) => _isMatchingTempAnnouncement(n, a),
              );
              if (tempIdx >= 0) {
                _readNoticeIds.remove(_announcements[tempIdx].id);
                _readNoticeIds.add(a.id);
                _announcements[tempIdx] = a;
              } else {
                _announcements.insert(0, a);
              }
            }
          }
          _announcements = _dedupeAnnouncementsById(_announcements);

          _staffNotices.sort((a, b) {
            final dtA = DateTime.tryParse(a.fullDate ?? a.date) ?? DateTime(1970);
            final dtB = DateTime.tryParse(b.fullDate ?? b.date) ?? DateTime(1970);
            return dtB.compareTo(dtA);
          });
          _notices.sort((a, b) {
            final dtA = DateTime.tryParse(a.fullDate ?? a.date) ?? DateTime(1970);
            final dtB = DateTime.tryParse(b.fullDate ?? b.date) ?? DateTime(1970);
            return dtB.compareTo(dtA);
          });
          _announcements.sort((a, b) {
            final dtA = DateTime.tryParse(a.fullDate ?? a.date) ?? DateTime(1970);
            final dtB = DateTime.tryParse(b.fullDate ?? b.date) ?? DateTime(1970);
            return dtB.compareTo(dtA);
          });
        }
      }

      if (!isDelta || liveAnnouncements.isNotEmpty) {
        await _saveReadNoticeIds();
        if (!_valid(scope)) return;
        await _saveCachedNotices(strict: true);
        if (!_valid(scope)) return;
        await _saveClassUpdates(strict: true);
      }
      if (!_valid(scope)) return;
      await _prefs?.setString(watermarkKey, syncResult.checkpoint!);
      if (!_valid(scope)) return;
      final changed = _broadcastStale || !isDelta || liveAnnouncements.isNotEmpty;
      _broadcastStale = false;
      if (changed) notifyListeners();
    } catch (error) {
      if (!_valid(scope)) return;
      if (error is ApiResponseException && error.statusCode == 403) {
        _staffNotices.clear();
        _notices.clear();
        _announcements.removeWhere((a) => !a.id.startsWith('A'));
        _classUpdates.removeWhere((u) => !u.id.startsWith('CU'));
        await _prefs?.remove(watermarkKey);
        if (!_valid(scope)) return;
        await _saveCachedNotices();
        if (!_valid(scope)) return;
        await _saveClassUpdates();
        if (!_valid(scope)) return;
      }
      _broadcastStale = true;
      notifyListeners();
    }
  }

  // Refresh and sort all broadcasts by timestamp within Academic Year
  Future<void> refreshBroadcasts({bool forceFull = false}) async {
    await syncBroadcasts(forceFull: forceFull);
  }

  bool _isMatchingTempAnnouncement(Announcement existing, Announcement incoming) {
    if (!existing.id.startsWith('A')) return false;
    final sameTitle = existing.title.trim().toLowerCase() == incoming.title.trim().toLowerCase();
    final sameMessage = existing.message.trim().toLowerCase() == incoming.message.trim().toLowerCase();
    if (!sameTitle || !sameMessage) return false;

    final existingToken = Teacher.normalizeClassToken(existing.classScope ?? '');
    final incomingToken = Teacher.normalizeClassToken(incoming.classScope ?? '');
    if (existingToken.isNotEmpty && incomingToken.isNotEmpty && existingToken != incomingToken) {
      return false;
    }
    return true;
  }

  List<Announcement> _dedupeAnnouncementsById(List<Announcement> items) {
    final seen = <String>{};
    final result = <Announcement>[];
    for (final item in items) {
      if (item.id.isNotEmpty && !seen.add(item.id)) continue;
      result.add(item);
    }
    return result;
  }

  // Add Class Announcement with live API Sync to Web Admin Sent Items
  Future<bool> addAnnouncement(
    Announcement ann, {
    List<dynamic>? rawAttachments,
    String? targetSectionId,
    DateTime? scheduledFor,
  }) async {
    final scope = _scope;
    if (!_valid(scope)) return false;
    final resolvedSectionId = (targetSectionId != null && targetSectionId.isNotEmpty)
        ? targetSectionId
        : (_teacher?.resolveSectionId(ann.classScope) ?? _teacher?.sectionId);
    if (resolvedSectionId == null || resolvedSectionId.isEmpty) return false;
    final res = await TeacherDataService.createBroadcast(
      title: ann.title,
      message: ann.message,
      targetType: 'section',
      broadcastType: BroadcastType.classNotice,
      targetSectionId: resolvedSectionId,
      scheduledFor: scheduledFor?.toUtc().toIso8601String(),
      attachments: rawAttachments ?? ann.attachments,
    );

    final serverId = res?['id']?.toString();
    if (!_valid(scope) || serverId == null || serverId.isEmpty) return false;
    if (scheduledFor != null) return res?['status'] == 'scheduled';
    if (!_announcements.any((item) => item.id == serverId)) {
      _announcements.insert(0, ann.copyWith(id: serverId));
    }
    _readNoticeIds.add(serverId);
    notifyListeners();
    await _saveReadNoticeIds();
    if (_valid(scope)) await _saveCachedNotices();
    if (_valid(scope)) await syncBroadcasts();
    return true;
  }

  // Delete Announcement / Notice
  Future<bool> recallAnnouncement(String id, String reason) async {
    final scope = _scope;
    if (!await TeacherDataService.recallBroadcast(id, reason) || !_valid(scope)) return false;
    _announcements.removeWhere((element) => element.id == id);
    _notices.removeWhere((element) => element.id == id);
    _saveCachedNotices();
    notifyListeners();
    return true;
  }

  // Class Updates Storage Helpers
  Future<void> refreshClassUpdates({bool forceFull = false}) async {
    await syncBroadcasts(forceFull: forceFull);
  }

  Future<void> _resolveYear() => _once('year', () async {
    if (!_loggedIn || _teacher == null) return;
    final session = _session;
    final id = _cacheOwner;
    final years = await TeacherDataService.fetchAcademicYears();
    if (session != _session) return;
    if (years.length != 1) {
      _clearAcademicState();
      _monthUnavailable = true;
      _rosterError = 'No current academic year is available. Please contact your school.';
      await _prefs?.remove('veyho_confirmed_year_$id');
      notifyListeners();
      return;
    }
    final year = years.single;
    if (_selectedAcademicYearId != null && _selectedAcademicYearId != year.id) {
      _clearAcademicState();
    }
    _academicYears = years;
    _selectedAcademicYearId = year.id;
    await _checkAndPurgePriorAcademicYearCache(year);
    if (session != _session) return;
    await _prefs?.setString('veyho_confirmed_year_$id', jsonEncode(year.toJson()));
    notifyListeners();
  });

  bool _holidaysReady = false, _eventsReady = false;

  Future<void> openHolidays() async {
    await _pending['home'];
    if (!_loggedIn || _holidaysReady) return;
    await fetchAcademicYearsAndHolidays();
  }

  Future<void> openEvents() async {
    await _pending['home'];
    if (!_loggedIn || _eventsReady) return;
    await refreshEvents();
  }

  Future<void> _loadHolidays() => _once('holidays:$_scope', () async {
    final scope = _scope;
    if (!_valid(scope)) return;
    try {
      final holidays = await TeacherDataService.fetchSchoolHolidays(academicYearId: _selectedAcademicYearId);
      if (_valid(scope)) {
        _holidays = holidays..sort((a, b) => a.fullDate.compareTo(b.fullDate));
        _holidaysReady = true;
      }
    } catch (_) {
      if (_valid(scope)) _holidaysReady = false;
      // Keep only the last confirmed list for this year.
    }
  });

  Future<void> fetchAcademicYearsAndHolidays({String? yearId, bool silent = false}) async {
    final session = _session;
    try {
      if (!silent) {
        _isHolidaysLoading = true;
        notifyListeners();
      }
      await _resolveYear();
      if (session == _session) await _loadHolidays();
    } catch (e) {
      debugPrint("Error fetching academic years and holidays: $e");
    } finally {
      _isHolidaysLoading = false;
      notifyListeners();
    }
  }

  // Refresh Holidays from API
  Future<void> refreshHolidays({String? yearId}) async {
    await fetchAcademicYearsAndHolidays(yearId: yearId, silent: false);
  }

  // Refresh Events from API
  Future<void> refreshEvents({String? yearId, bool silent = false}) =>
      _once('events:$_scope', () => _refreshEvents(silent));

  Future<void> _refreshEvents(bool silent) async {
    final captured = _scope;
    try {
      if (!silent) {
        _isEventsLoading = true;
        notifyListeners();
      }
      final scope = _scope;
      final targetYearId = _selectedAcademicYearId;
      if (!_valid(scope)) return;
      final liveEvents = await TeacherDataService.fetchEvents(academicYearId: targetYearId);
      if (!_valid(scope)) return;
      _events = liveEvents;
      _eventsReady = true;
    } catch (e) {
      if (_valid(captured)) _eventsReady = false;
    } finally {
      if (_scope == captured) {
        _isEventsLoading = false;
        notifyListeners();
      }
    }
  }

  // Refresh Media Gallery Albums (Event Media) from API
  Future<void> fetchGallery({String? yearId, bool silent = false}) =>
      _once('gallery:$_scope', () => _fetchGallery(silent));

  Future<void> _fetchGallery(bool silent) async {
    final captured = _scope;
    try {
      if (!silent) {
        _isGalleryLoading = true;
        notifyListeners();
      }
      final scope = _scope;
      final targetYearId = _selectedAcademicYearId;
      if (!_valid(scope)) return;
      final liveAlbums = await TeacherDataService.fetchGallery(academicYearId: targetYearId);
      if (!_valid(scope)) return;
      _albums = liveAlbums;
      _indexPhotos();
      await _saveCachedAlbums();
    } catch (e) {
      if (_valid(captured) && e is ApiResponseException && [403,404].contains(e.statusCode)) {
        _albums = [];
        _photos.clear();
        await _saveCachedAlbums();
      }
    } finally {
      if (_scope == captured) {
        _isGalleryLoading = false;
        notifyListeners();
      }
    }
  }

  Future<void> _loadCachedAlbums() async {
    final teacherId = _cacheOwner;
    final key = 'veyho_teacher_cached_albums_${teacherId}_$_selectedAcademicYearId';
    final raw = _prefs?.getString(key);
    if (raw != null && raw.isNotEmpty) {
      try {
        final List decoded = json.decode(raw);
        _albums = decoded
            .map((item) => Album.fromJson(item as Map<String, dynamic>))
            .toList();
        _indexPhotos();
      } catch (e) {
        debugPrint("Error restoring cached teacher albums: $e");
      }
    }
  }

  Future<void> _saveCachedAlbums() async {
    final teacherId = _cacheOwner;
    final key = 'veyho_teacher_cached_albums_${teacherId}_$_selectedAcademicYearId';
    try {
      final jsonStr = json.encode(_albums.map((a) => a.toJson()).toList());
      await _prefs?.setString(key, jsonStr);
    } catch (e) {
      debugPrint("Error saving cached teacher albums: $e");
    }
  }

  Future<void> _loadCachedClassUpdates() async {
    final teacherId = _cacheOwner;

    // Instant local cache restore with deduplication
    final stored = _prefs?.getString('veyho_teacher_class_updates_$teacherId');
    if (stored != null && stored.isNotEmpty) {
      try {
        final List<dynamic> list = json.decode(stored);
        final parsed = list.map((item) => ClassUpdate.fromJson(item as Map<String, dynamic>)).toList();
        
        final Map<String, ClassUpdate> dedupMap = {};
        for (final u in parsed) {
          if (_isWithinCurrentAcademicYear(u.date)) {
            final fp = _makeClassUpdateFingerprint(u);
            if (!dedupMap.containsKey(fp)) {
              dedupMap[fp] = u;
            } else if (dedupMap[fp]!.id.startsWith('CU') && !u.id.startsWith('CU')) {
              // Prefer server-assigned UUID over temporary CU... id
              dedupMap[fp] = u;
            }
          }
        }
        _classUpdates = dedupMap.values.toList();
        _classUpdates.sort((a, b) => b.date.compareTo(a.date));
      } catch (e) {
        debugPrint("Error loading class updates from storage: $e");
      }
    }
  }

  Future<void> _loadClassUpdates() async {
    await _loadCachedClassUpdates();
  }

  Future<void> _saveClassUpdates({bool strict = false}) async {
    final teacherId = _cacheOwner;
    try {
      final jsonList = _classUpdates.map((u) => u.toJson()).toList();
      if (await _prefs?.setString('veyho_teacher_class_updates_$teacherId', json.encode(jsonList)) != true && strict) throw StateError('Cache write failed');
    } catch (e) {
      if (strict) rethrow;
      debugPrint("Error saving class updates to storage: $e");
    }
  }

  // Add Class Update with live API Sync to Web Admin Sent Items
  Future<bool> addClassUpdate(
    ClassUpdate update, {
    List<dynamic>? rawAttachments,
    String? targetSectionId,
  }) async {
    final scope = _scope;
    if (!_valid(scope)) return false;
    final broadcastTitle = "${update.subject}: ${update.title}";
    final broadcastBody = update.description;
    final resolvedSectionId = (targetSectionId != null && targetSectionId.isNotEmpty)
        ? targetSectionId
        : (_teacher?.resolveSectionId(update.classTarget) ?? _teacher?.sectionId);
    if (resolvedSectionId == null || resolvedSectionId.isEmpty) {
      debugPrint("Error: Cannot broadcast class update without a valid targetSectionId.");
      return false;
    }
    final broadcastType = update.type.toLowerCase() == 'classwork'
        ? BroadcastType.classwork
        : BroadcastType.homework;
    final res = await TeacherDataService.createBroadcast(
      title: broadcastTitle,
      message: broadcastBody,
      targetType: 'section',
      broadcastType: broadcastType,
      targetSectionId: resolvedSectionId,
      attachments: rawAttachments ?? update.attachments,
    );

    final serverId = res?['id']?.toString();
    if (!_valid(scope) || serverId == null || serverId.isEmpty) return false;
    if (!_classUpdates.any((item) => item.id == serverId)) {
      _classUpdates.insert(0, update.copyWith(id: serverId));
    }
    _readNoticeIds.add(serverId);
    notifyListeners();
    await _saveReadNoticeIds();
    if (_valid(scope)) await _saveClassUpdates();
    if (_valid(scope)) await syncBroadcasts();
    return true;
  }

  // Delete Class Update
  Future<bool> recallClassUpdate(String id, String reason) async {
    final scope = _scope;
    if (!await TeacherDataService.recallBroadcast(id, reason) || !_valid(scope)) return false;
    _classUpdates.removeWhere((element) => element.id == id);
    _saveClassUpdates();
    notifyListeners();
    return true;
  }

  // Teacher Own Monthly Attendance & Duty Diary Operations
  Future<void> fetchMonthlyAttendance(String month) async {
    final request = ++_monthRequest;
    final session = _session;
    _isLoadingMonthlyAttendance = true;
    _monthUnavailable = false;
    _monthlyAttendance = null;
    notifyListeners();
    try {
      if (activeYear == null) await _resolveYear();
      if (request != _monthRequest || session != _session || activeYear == null) return;
      final requested = DateTime.tryParse('$month-01');
      if (requested == null || !canViewMonth(requested)) return;
      final result = await TeacherDataService.fetchMyMonthlyAttendance(month);
      if (request == _monthRequest) _monthlyAttendance = result;
    } catch (_) {
      // The unavailable state below covers both year and attendance failures.
    } finally {
      if (request == _monthRequest) {
        _monthUnavailable = _monthlyAttendance == null;
        _isLoadingMonthlyAttendance = false;
        notifyListeners();
      }
    }
  }
  final _savedRolls = <String,List<Student>>{};
  final _editedRolls = <String>{};
  final _conflictingRolls = <String>{};
  final _verifiedOpen = <String>{};
  final _attendanceBlocks = <String, String>{};
  String? attendanceBlockFor(String? sectionId) =>
      _sameDay ? _attendanceBlocks[sectionId] : null;

  bool _applyAttendancePolicy(String sectionId, Map<String, dynamic> data) {
    final reason = data['blockedReason']?.toString().trim();
    if (reason != null && reason.isNotEmpty) {
      _attendanceBlocks[sectionId] = reason;
    } else if (data['isNonWorkingDay'] == true || data['readOnly'] == true) {
      _attendanceBlocks[sectionId] = 'Attendance is closed for this section.';
    } else {
      _attendanceBlocks.remove(sectionId);
    }
    return _attendanceBlocks.containsKey(sectionId);
  }

  final _sessionVersions = <String,String>{};
  final _writeFailures = <String>{};
  String _attendanceDay = AttendanceDraftStore.today();
  bool get _sameDay => _attendanceDay == AttendanceDraftStore.today();
  bool _assigned(String section) => _valid(_scope) &&
      (_teacher?.allClassTeacherSectionIds.contains(section) ?? false);
  AttendanceDraftStore get _draftStore =>
      AttendanceDraftStore(_cacheOwner, _selectedAcademicYearId!, _attendanceDay);

  void _resetRolls() {
    _attendanceDay = AttendanceDraftStore.today();
    _savedRolls.clear();
    _editedRolls.clear();
    _conflictingRolls.clear();
    _verifiedOpen.clear();
    _sessionVersions.clear();
    _attendanceBlocks.clear();
    _writeFailures.clear();
    _tempAttendanceBySection.clear();
    _tempAttendanceReasonsBySection.clear();
    _isAttendanceSubmittedTodayBySection.clear();
    _todayAttendanceBySection.clear();
    _recordedToday.clear();
  }

  List<Student> attendanceStudents({String? sectionId, String? className}) {
    final key = _resolveAttendanceSectionId(sectionId);
    if (!_sameDay || !_assigned(key)) return [];
    final live = studentsForSection(sectionId: key, className: className);
    return live.isNotEmpty ? live : (_savedRolls[key] ?? []);
  }

  bool get attendanceConflict => _conflictingRolls.contains(activeAttendanceSectionId);

  Future<void> useServerAttendance(String section) async {
    if (!_assigned(section) || !_conflictingRolls.contains(section)) return;
    final scope = _scope;
    // Keep the draft until the replacement is available.
    await _fetchSingleAttendanceSession(section, replaceDraft: true);
    if (_valid(scope)) notifyListeners();
  }

  String? get attendanceNotice {
    final section = activeAttendanceSectionId;
    if (!_sameDay) return 'A new school day has started. Refresh attendance.';
    if (attendanceConflict) return 'Attendance was submitted elsewhere. Your draft has not replaced it.';
    if (_writeFailures.contains(section)) return 'Unable to save on this device. Keep this screen open.';
    if (_editedRolls.contains(section)) {
      return 'Unsubmitted attendance draft. Review and submit online.';
    }
    if (_savedRolls.containsKey(section) && _rosterError != null) {
      return 'Showing today’s saved roster. Connect to submit.';
    }
    return null;
  }

  Future<void> _restoreRolls() async {
    if (_schoolId == null || !_valid(_scope)) return;
    final scope = _scope;
    try {
      final rolls = await _draftStore.restore(_teacher!.allClassTeacherSectionIds.toSet());
      if (!_valid(scope) || !_sameDay) return;
      for (final entry in rolls.entries) {
        final key = entry.key;
        _savedRolls[key] = entry.value.students;
        _tempAttendanceBySection[key] = entry.value.marks;
        _tempAttendanceReasonsBySection[key] = entry.value.reasons;
        _verifiedOpen.add(key);
        if (entry.value.edited) _editedRolls.add(key);
      }
    } catch (_) {
      // A storage failure must never prevent a live authenticated refresh.
      _writeFailures.addAll(_teacher?.allClassTeacherSectionIds ?? []);
    }
  }

  Future<void> _saveRoll(String section, {bool edited = false}) async {
    if (!_assigned(section) || !_sameDay || _schoolId == null ||
        !_verifiedOpen.contains(section) || isAttendanceSubmittedForSection(section)) {
      return;
    }
    final students = attendanceStudents(sectionId:section);
    if (students.isEmpty) return;
    final scope = _scope;
    if (edited) _editedRolls.add(section);
    _savedRolls[section] = students;
    try {
      await _draftStore.save(section, students, tempAttendanceForSection(section),
          tempAttendanceReasonsForSection(section), _editedRolls.contains(section));
      if (_valid(scope) && _writeFailures.remove(section)) notifyListeners();
    } catch (_) {
      if (_valid(scope)) {
        _writeFailures.add(section);
        notifyListeners();
      }
    }
  }

  void _forgetRoll(String section) {
    _conflictingRolls.remove(section);
    _writeFailures.remove(section);
    _savedRolls.remove(section);
    _editedRolls.remove(section);
    _verifiedOpen.remove(section);
    if (activeYear != null && _schoolId != null) {
      unawaited(_draftStore.remove(section).catchError((Object _) {}));
    }
  }

  bool canViewMonth(DateTime month) {
    final year = activeYear;
    if (year == null) return false;
    final first = DateTime(month.year,month.month);
    return !first.isAfter(DateUtils.dateOnly(year.endDate)) &&
        DateTime(month.year,month.month+1).isAfter(DateUtils.dateOnly(year.startDate));
  }

  String _resolveAttendanceSectionId(String? sectionId) {
    if (sectionId != null && sectionId.isNotEmpty) return sectionId;
    return _defaultAttendanceSectionKey;
  }

  // Active Attendance operations (scoped per sectionId)
  void initTempAttendance({String? sectionId, String? className}) {
    final key = _resolveAttendanceSectionId(sectionId);
    final sectionStudents = attendanceStudents(sectionId:key, className:className);
    final validIds = sectionStudents.map((s) => s.id).toSet();

    final tempMap = _tempAttendanceBySection.putIfAbsent(key, () => {});
    final reasonMap = _tempAttendanceReasonsBySection.putIfAbsent(key, () => {});

    tempMap.removeWhere((id, _) => !validIds.contains(id));
    reasonMap.removeWhere((id, _) => !validIds.contains(id));
    for (final s in sectionStudents) {
      tempMap.putIfAbsent(s.id, () => 'P');
    }
  }

  void updateTempAttendance(String studentId, String status, {String? sectionId}) {
    final key = _resolveAttendanceSectionId(sectionId);
    if (_isSubmittingAttendance || !_sameDay || !_assigned(key) || _attendanceBlocks.containsKey(key)) return;
    final tempMap = _tempAttendanceBySection.putIfAbsent(key, () => {});
    tempMap[studentId] = status;
    if (status == 'P') {
      _tempAttendanceReasonsBySection[key]?.remove(studentId);
    }
    unawaited(_saveRoll(key, edited:true));
    notifyListeners();
  }

  void updateTempAttendanceReason(String studentId, String reason, {String? sectionId}) {
    final key = _resolveAttendanceSectionId(sectionId);
    if (_isSubmittingAttendance || !_sameDay || !_assigned(key) || _attendanceBlocks.containsKey(key)) return;
    final reasonMap = _tempAttendanceReasonsBySection.putIfAbsent(key, () => {});
    reasonMap[studentId] = reason;
    unawaited(_saveRoll(key, edited:true));
    notifyListeners();
  }

  Future<void> fetchTodayAttendanceSession({String? sectionId}) async {
    if (!_valid(_scope)) return;
    if (sectionId != null && sectionId.isNotEmpty) {
      await _fetchSingleAttendanceSession(sectionId);
      notifyListeners();
      return;
    }
    final sectionIds = _teacher?.allClassTeacherSectionIds ?? const [];
    if (sectionIds.isEmpty) return;
    await Future.wait(sectionIds.map(_fetchSingleAttendanceSession));
    notifyListeners();
  }

  Future<void> _fetchSingleAttendanceSession(String sectionId, {bool replaceDraft = false}) async {
    final scope = _scope;
    if (!_assigned(sectionId) || !_sameDay || _isSubmittingAttendance) return;
    final now = DateTime.now();
    final dateStr = _attendanceDay;
    final classLabel = _teacher?.resolveClassDisplayName(sectionId) ?? _teacher?.assignedClass ?? 'Nursery A';

    try {
      final sessionData = await TeacherDataService.fetchAttendanceSession(sectionId, dateStr);
      if (!_valid(scope) || !_assigned(sectionId) || !_sameDay || _isSubmittingAttendance) return;
      if (sessionData == null || sessionData['historical'] == true ||
          (sessionData['academicYearId'] != null && sessionData['academicYearId'] != _selectedAcademicYearId)) {
        throw StateError('Invalid attendance context');
      }
      if (_applyAttendancePolicy(sectionId, sessionData)) return;
      if (sessionData['session'] != null) {
        final List? sessionStudents = sessionData['students'] as List?;
        final confirmed = <String, String>{};
        for (final row in sessionStudents ?? const []) {
          final id = row['studentId'];
          final status = row['currentRecord']?['status'];
          if (id is String && status is String) confirmed[id] = status.toLowerCase();
        }
        // A conflicting local draft must not hide what the school has recorded.
        _recordedToday[sectionId] = confirmed;
        if (_editedRolls.contains(sectionId) && !replaceDraft) {
          final marks = tempAttendanceForSection(sectionId);
          final reasons = tempAttendanceReasonsForSection(sectionId);
          final rows = sessionStudents;
          final same = rows != null && rows.length == marks.length && rows.every((row) {
            final id = row['studentId'];
            final record = row['currentRecord'];
            return marks.containsKey(id) && record != null &&
                record['status'] == (marks[id] == 'A' ? 'absent' : 'present') &&
                (record['reason'] ?? '') == (reasons[id] ?? '').trim();
          });
          if (!same) {
            _conflictingRolls.add(sectionId);
            notifyListeners();
            return;
          }
        }
        _forgetRoll(sectionId);
        _sessionVersions[sectionId] = sessionData['session']['updatedAt'] as String;
        _isAttendanceSubmittedTodayBySection[sectionId] = true;
        if (sessionStudents != null) {
          final Map<String, String> fetchedTemp = {};
          final Map<String, String> fetchedReasons = {};
          final List<AttendanceRecord> records = [];

          for (var item in sessionStudents) {
            if (item is Map<String, dynamic>) {
              final studentId = item['studentId'] as String?;
              final currentRecord = item['currentRecord'] as Map<String, dynamic>?;
              final statusStr = currentRecord?['status'] as String?;
              final reasonStr = currentRecord?['reason'] as String?;

              if (studentId != null) {
                final isAbsent = statusStr?.toLowerCase() == 'absent';
                final status = isAbsent ? 'A' : 'P';
                fetchedTemp[studentId] = status;

                if (isAbsent && reasonStr != null && reasonStr.isNotEmpty) {
                  fetchedReasons[studentId] = reasonStr;
                }

                final idx = _students.indexWhere((s) => s.id == studentId);
                if (idx != -1) {
                  _students[idx].absentToday = isAbsent;
                }
                records.add(AttendanceRecord(studentId: studentId, status: status, reason: isAbsent ? reasonStr : null));
              }
            }
          }

          if (fetchedTemp.isNotEmpty) {
            _tempAttendanceBySection[sectionId] = fetchedTemp;
            _tempAttendanceReasonsBySection[sectionId] = fetchedReasons;
          }

          final timeStr = "${now.hour > 12 ? now.hour - 12 : (now.hour == 0 ? 12 : now.hour)}:${now.minute.toString().padLeft(2, '0')} ${now.hour >= 12 ? 'PM' : 'AM'}";
          final summary = DailyAttendance(
            date: dateStr,
            classTarget: classLabel,
            sectionId: sectionId,
            records: records,
            submittedBy: _teacher?.id ?? 'T001',
            submittedAt: "$dateStr $timeStr",
          );
          _todayAttendanceBySection[sectionId] = summary;
          _attendanceHistory.removeWhere((h) => h.date == dateStr && (h.sectionId == sectionId || h.classTarget == classLabel));
          _attendanceHistory.insert(0, summary);
        }
      } else {
        _conflictingRolls.remove(sectionId);
        _sessionVersions.remove(sectionId);
        _isAttendanceSubmittedTodayBySection[sectionId] = false;
        _recordedToday.remove(sectionId);
        initTempAttendance(sectionId: sectionId, className: classLabel);
        if (sessionData['academicYearId'] == _selectedAcademicYearId &&
            sessionData['students'] is List) {
          final eligible = (sessionData['students'] as List).map((e)=>e['studentId']).toSet();
          final roster = studentsForSection(sectionId:sectionId);
          if (roster.isNotEmpty && eligible.length == roster.length && roster.every((s)=>eligible.contains(s.id))) {
            _verifiedOpen.add(sectionId);
            await _saveRoll(sectionId);
          }
        }
      }
    } on ApiResponseException catch (e) {
      if (!_valid(scope)) return;
      if ([403,404].contains(e.statusCode)) {
        _forgetRoll(sectionId);
        _recordedToday.remove(sectionId);
        _tempAttendanceBySection.remove(sectionId);
        _tempAttendanceReasonsBySection.remove(sectionId);
        _students.removeWhere((s)=>s.sectionId==sectionId);
      }
      _rosterError = 'Attendance could not be verified. Please refresh.';
    } catch (e) {
      if (_valid(scope)) _rosterError = 'Attendance could not be verified. Please refresh.';
    }
    notifyListeners();
  }

  String? _lastAttendanceError;
  String? get lastAttendanceError => _lastAttendanceError;

  Future<bool> submitAttendance(
    String teacherId, {
    String? sectionId,
    String? classTarget,
  }) async {
    final scope = _scope;
    if (!_valid(scope) || _isSubmittingAttendance || !_sameDay || teacherId != _teacher?.id ||
        _conflictingRolls.contains(sectionId)) {
      _lastAttendanceError = 'Refresh attendance before submitting.';
      return false;
    }
    _isSubmittingAttendance = true;
    _lastAttendanceError = null;
    notifyListeners();

    final String? targetSectionId = (sectionId != null && sectionId.isNotEmpty)
        ? sectionId
        : _teacher?.sectionId;
    if (targetSectionId == null || !_assigned(targetSectionId)) {
      _lastAttendanceError = 'No assigned section found for your teacher profile.';
      _isSubmittingAttendance = false;
      notifyListeners();
      return false;
    }

    final resolvedClassTarget = classTarget ?? _teacher?.resolveClassDisplayName(targetSectionId) ?? _teacher?.assignedClass ?? 'Grade 10 A';
    final sectionStudents = attendanceStudents(sectionId: targetSectionId, className: resolvedClassTarget);
    if (sectionStudents.isEmpty) {
      _lastAttendanceError = 'No students found in $resolvedClassTarget roster.';
      _isSubmittingAttendance = false;
      notifyListeners();
      return false;
    }

    final now = DateTime.now();
    final dateStr = _attendanceDay;

    final List<Map<String, String>> apiRecords = [];
    final List<AttendanceRecord> localRecords = [];
    final tempMap = _tempAttendanceBySection[targetSectionId] ?? const {};
    final reasonMap = _tempAttendanceReasonsBySection[targetSectionId] ?? const {};

    // Strictly build records from current section students list only
    for (var s in sectionStudents) {
      final status = tempMap[s.id] ?? 'P';
      final reason = (reasonMap[s.id] ?? '').trim();
      if (status == 'A' && reason.isEmpty) {
        _lastAttendanceError = 'Enter a reason for each absent student.';
        _isSubmittingAttendance = false;
        notifyListeners();
        return false;
      }
      final Map<String, String> recordMap = {
        'studentId': s.id,
        'status': status == 'P' ? 'present' : 'absent',
      };
      if (status == 'A' && reason.isNotEmpty) {
        recordMap['reason'] = reason;
      }
      apiRecords.add(recordMap);
      localRecords.add(AttendanceRecord(
        studentId: s.id,
        status: status,
        reason: status == 'A' && reason.isNotEmpty ? reason : null,
      ));
    }

    // Always read the live session before a manual submit, including retries.
    // The server compares the revision atomically with the update.
    final expectedRevision = _sessionVersions[targetSectionId];
    bool matches(Map<String,dynamic> data) {
      if (data['session'] == null || data['students'] is! List) return false;
      final rows = { for(final row in data['students'] as List)
        row['studentId']: row['currentRecord'] };
      return rows.length == apiRecords.length && apiRecords.every((item) {
        final row = rows[item['studentId']];
        return row != null && row['status'] == item['status'] &&
          (row['reason'] ?? '') == (item['reason'] ?? '');
      });
    }
    String? error;
    try {
      final check = await TeacherDataService.fetchAttendanceSession(targetSectionId, dateStr);
      if (!_valid(scope)) return false;
      if (check == null || check['students'] is! List ||
          check['academicYearId'] != _selectedAcademicYearId ||
          check['historical'] == true || !_sameDay || !_assigned(targetSectionId)) {
        error = 'The school year or assignment changed. Please refresh.';
      } else if (_applyAttendancePolicy(targetSectionId, check)) {
        error = _attendanceBlocks[targetSectionId];
      } else {
        final liveIds = (check['students'] as List).map((r)=>r['studentId']).toSet();
        final session = check['session'];
        if (liveIds.length != apiRecords.length ||
            !apiRecords.every((item)=>liveIds.contains(item['studentId']))) {
          error = 'The roster changed. Refresh and review every student before submitting.';
        } else if (matches(check)) {
          _sessionVersions[targetSectionId] = session['updatedAt'];
        } else if ((session != null && expectedRevision == null) ||
            session?['updatedAt'] != expectedRevision) {
          if (session != null && _editedRolls.contains(targetSectionId)) {
            _conflictingRolls.add(targetSectionId);
          }
          error = 'Attendance changed on the server. Refresh and review the saved attendance.';
        } else {
          final saved = await TeacherDataService.saveVerifiedAttendance(
            sectionId:targetSectionId, date:dateStr, records:apiRecords,
            academicYearId:_selectedAcademicYearId!, expectedRevision:expectedRevision);
          if (!_valid(scope)) return false;
          _sessionVersions[targetSectionId] = saved['updatedAt'];
        }
      }
    } on ApiResponseException catch (e) {
      error = e.message;
    } catch (_) {
      error = 'Internet connection required. Reconnect and check attendance before retrying.';
    }
    if (!_valid(scope)) return false;
    if (error == null) {
      _forgetRoll(targetSectionId);
      for (final student in sectionStudents) {
        student.absentToday = tempMap[student.id] == 'A';
      }
      _isAttendanceSubmittedTodayBySection[targetSectionId] = true;
      _recordedToday[targetSectionId] = {
        for (final record in localRecords)
          record.studentId: record.status == 'A' ? 'absent' : 'present',
      };
      final timeStr = "${now.hour > 12 ? now.hour - 12 : (now.hour == 0 ? 12 : now.hour)}:${now.minute.toString().padLeft(2, '0')} ${now.hour >= 12 ? 'PM' : 'AM'}";

      final summary = DailyAttendance(
        date: dateStr,
        classTarget: resolvedClassTarget,
        sectionId: targetSectionId,
        records: localRecords,
        submittedBy: teacherId,
        submittedAt: "$dateStr $timeStr",
      );
      _todayAttendanceBySection[targetSectionId] = summary;
      _attendanceHistory.removeWhere((h) => h.date == dateStr && (h.sectionId == targetSectionId || h.classTarget == resolvedClassTarget));
      _attendanceHistory.insert(0, summary);
      _isSubmittingAttendance = false;
      notifyListeners();
      return true;
    } else {
      _lastAttendanceError = error;
      _isSubmittingAttendance = false;
      notifyListeners();
      return false;
    }
  }

  // Save parent conversations to SharedPreferences for instant badge rendering
  Future<void> _saveParentConversations() async {
    final teacherId = _cacheOwner;
    try {
      final jsonList = _parentConversations.map((c) => c.toJson()).toList();
      await _prefs?.setString('veyho_teacher_parent_conversations_${teacherId}_$_selectedAcademicYearId', json.encode(jsonList));
    } catch (e) {
      debugPrint("Error saving parent conversations to storage: $e");
    }
  }

  // Load cached parent conversations from storage immediately on startup
  Future<void> _loadCachedParentConversations() async {
    final teacherId = _cacheOwner;
    final stored = _prefs?.getString('veyho_teacher_parent_conversations_${teacherId}_$_selectedAcademicYearId');
    if (stored != null && stored.isNotEmpty) {
      try {
        final List<dynamic> list = json.decode(stored);
        _parentConversations = list
            .map((item) => ParentConversation.fromJson(item as Map<String, dynamic>))
            .where((c) => c.messages.isNotEmpty || c.lastMessage.trim().isNotEmpty)
            .toList();
        notifyListeners();
      } catch (e) {
        debugPrint("Error loading cached parent conversations: $e");
      }
    }
  }

  String _conversationsDigest(List<ParentConversation> conversations) {
    return conversations.map((c) {
      final lastMsgTs = c.lastMessageAt?.millisecondsSinceEpoch ?? 0;
      return '${c.threadId ?? ""}:${c.parentId}:${c.unreadCount}:${c.unread}:${c.messages.length}:$lastMsgTs:${c.lastMessage}';
    }).join('||');
  }

  // Parent chats operations
  Future<void> refreshParentConnect() async {
    final home = _pending['home'];
    if (home != null) return home;
    await refreshRoster();
    await fetchParentConversations();
  }

  bool _threadsStale = false;
  bool get threadsStale => _threadsStale;
  Future<void> fetchParentConversations() => _once('threads', _refreshThreads);

  Future<void> _refreshThreads() async {
    final scope = _scope;
    if (!_valid(scope)) return;
    try {
      final prevDigest = _conversationsDigest(_parentConversations);
      final liveThreads = await TeacherDataService.fetchTeacherChatThreads();
      if (!_valid(scope)) return;
      final validThreads = liveThreads
          .where((c) => c.messages.isNotEmpty || c.lastMessage.trim().isNotEmpty)
          .toList();

      // Preserve active in-memory messages to prevent chat screen flickering/disappearing
      for (final live in validThreads) {
        ParentConversation? existing;
        for (final c in _parentConversations) {
          if ((c.threadId != null && live.threadId != null && c.threadId == live.threadId) ||
              (c.threadId == null && c.parentId.isNotEmpty && c.parentId == live.parentId)) {
            existing = c;
            break;
          }
        }
        if (existing != null && existing.messages.isNotEmpty && live.messages.isEmpty) {
          live.messages.addAll(existing.messages);
        }
      }

      // Preserve any active empty conversation currently open in ParentChatScreen so polling
      // never wipes an open draft before the teacher sends the first message.
      final activeThreadId = NotificationNavigationService.activeChatThreadId;
      final activeParentId = NotificationNavigationService.activeChatParentId;
      for (final c in _parentConversations) {
        final isActiveOpen = (activeThreadId != null &&
                activeThreadId.isNotEmpty &&
                (c.threadId == activeThreadId || c.parentId == activeThreadId)) ||
            (activeParentId != null &&
                activeParentId.isNotEmpty &&
                (c.parentId == activeParentId || c.threadId == activeParentId));
        if (!isActiveOpen) continue;

        final alreadyPresent = validThreads.any((v) =>
            (v.threadId != null && c.threadId != null && v.threadId == c.threadId) ||
            (c.threadId == null && v.parentId.isNotEmpty && v.parentId == c.parentId));
        if (!alreadyPresent) {
          validThreads.insert(0, c);
        }
      }

      final nextDigest = _conversationsDigest(validThreads);
      final recovered = _threadsStale;
      _threadsStale = false;
      if (prevDigest == nextDigest) {
        if (recovered) notifyListeners();
        return;
      }

      _parentConversations = validThreads;
      await _saveParentConversations();
      notifyListeners();
    } catch (e) {
      if (!_valid(scope)) return;
      if (e is ApiResponseException && [403, 404].contains(e.statusCode)) {
        _parentConversations = [];
        _chatCursors.clear();
        await _saveParentConversations();
      }
      if (!_valid(scope)) return;
      _threadsStale = true;
      notifyListeners();
    }
  }

  void addParentMessage(String parentId, String text, String sender) {
    final scope = _scope;
    if (!_valid(scope)) return;
    final idx = _parentConversations.indexWhere((c) => c.parentId == parentId || c.threadId == parentId);
    final now = DateTime.now();
    final timeIso = now.toIso8601String();
    
    final tempId = "temp_${now.millisecondsSinceEpoch}";
    final newMessage = ParentMessage(
      id: tempId,
      text: text,
      sender: sender,
      timestamp: timeIso,
      status: 'sending',
    );

    if (idx != -1) {
      _parentConversations[idx].messages.add(newMessage);
      _parentConversations[idx].lastMessage = text;
      _parentConversations[idx].lastMessageAt = now;
      _parentConversations[idx].timeLabel = 'Just now';
      if (sender == 'parent') {
        _parentConversations[idx].unread = true;
        _parentConversations[idx].unreadCount += 1;
      }
      notifyListeners();

      final realThreadId = _parentConversations[idx].threadId ?? _parentConversations[idx].parentId;
      final studentIdForDraft = _parentConversations[idx].studentId;
      if (realThreadId.isNotEmpty && sender == 'teacher') {
        Future<void>(() async {
          if (!_valid(scope)) return;
          String effectiveThreadId = realThreadId;
          if (effectiveThreadId.startsWith('P_') && studentIdForDraft != null && studentIdForDraft.isNotEmpty) {
            final resolved = await TeacherDataService.startOrGetTeacherChatThread(studentIdForDraft);
            if (!_valid(scope)) return;
            if (resolved != null && resolved.threadId != null && resolved.threadId!.isNotEmpty) {
              effectiveThreadId = resolved.threadId!;
              final curIdx = _parentConversations.indexWhere(
                  (c) => c.parentId == parentId || c.threadId == parentId);
              if (curIdx != -1) {
                _parentConversations[curIdx].threadId = effectiveThreadId;
              }
            }
          }
          final res = await TeacherDataService.sendTeacherMessage(effectiveThreadId, text);
          if (!_valid(scope)) return;
          if (res == null || res['id'] == null) {
            newMessage.failed = true;
            notifyListeners();
          } else {
            final curIdx = _parentConversations.indexWhere(
                (c) => c.threadId == effectiveThreadId || c.parentId == parentId || c.threadId == parentId);
            if (curIdx != -1) {
              final mIdx = _parentConversations[curIdx].messages.indexWhere((m) => m.id == tempId);
              if (mIdx != -1) {
                if (_parentConversations[curIdx].messages.any((m) => m.id == res['id'])) {
                  _parentConversations[curIdx].messages.removeAt(mIdx);
                  notifyListeners();
                  return;
                }
                _parentConversations[curIdx].messages[mIdx] = ParentMessage(
                  id: res['id'].toString(),
                  text: text,
                  sender: 'teacher',
                  timestamp: res['createdAt']?.toString() ?? now.toIso8601String(),
                  status: 'sent',
                );
                notifyListeners();
              }
            }
          }
        }).catchError((e) {
          if (_valid(scope)) {
            newMessage.failed = true;
            notifyListeners();
          }
        });
      }
    }
  }

  final _chatCursors = <String, ParentMessage>{};
  final _staleChats = <String>{};
  bool chatStale(String id) => _staleChats.contains(id);

  Future<void> fetchTeacherThreadMessages(String id) => _readChat(id, true);
  Future<void> pollTeacherChatDelta(String id) => _readChat(id, false);

  Future<void> _readChat(String id, bool full) async {
    final scope = _scope;
    if (!_valid(scope)) return;
    ParentConversation? find(String key) => _parentConversations
        .where((c) => c.threadId == key || c.parentId == key).firstOrNull;
    final thread = find(id)?.threadId;
    if (thread == null || thread.isEmpty || thread.startsWith('P_')) return;
    await _once('chat:$scope:$thread', () async {
      final cursor = full ? null : _chatCursors[thread];
      final priorIds = full ? find(thread)!.messages.map((m) => m.id).toSet() : const <String>{};
      try {
        final incoming = await TeacherDataService.fetchTeacherThreadMessages(
          thread, since: cursor?.timestamp, afterId: cursor?.id,
          stillCurrent: () => _valid(scope) && find(thread) != null,
        );
        final conv = find(thread);
        if (!_valid(scope) || conv == null) return;
        final recovered = _staleChats.remove(thread);
        if (incoming.isEmpty && !full && !recovered && !conv.unread) return;
        final merged = {
          for (final m in conv.messages)
            if (!priorIds.contains(m.id) || m.id.startsWith('temp_') || m.failed) m.id: m,
        };
        for (final m in incoming) {
          merged[m.id] = m;
        }
        if (full) _chatCursors.remove(thread);
        if (incoming.isNotEmpty) _chatCursors[thread] = incoming.last;
        conv.messages
          ..clear()
          ..addAll(merged.values)
          ..sort((a, b) {
            final order = DateTime.parse(a.timestamp).compareTo(DateTime.parse(b.timestamp));
            return order != 0 ? order : a.id.compareTo(b.id);
          });
        if (conv.messages.isNotEmpty) {
          conv.lastMessage = conv.messages.last.text;
          conv.lastMessageAt = DateTime.parse(conv.messages.last.timestamp).toLocal();
        }
        if (NotificationNavigationService.activeChatThreadId == thread &&
            (conv.unreadCount > 0 || incoming.any((m) => m.sender == 'parent'))) {
          markChatAsRead(thread, force: !full);
        }
        notifyListeners();
      } catch (error) {
        if (!_valid(scope)) return;
        if (error is ApiResponseException && [403, 404].contains(error.statusCode)) {
          _parentConversations.removeWhere((c) => c.threadId == thread);
          _chatCursors.remove(thread);
          await _saveParentConversations();
        }
        if (_valid(scope) && _staleChats.add(thread)) notifyListeners();
      }
    });
  }

  void markChatAsRead(String id, {bool force = false}) {
    final conv = _parentConversations.where((c) => c.parentId == id || c.threadId == id).firstOrNull;
    if (conv == null || (!force && !conv.unread && conv.unreadCount == 0)) return;
    final previousCount = conv.unreadCount;
    conv.unread = false;
    conv.unreadCount = 0;
    final thread = conv.threadId;
    if (thread != null && thread.isNotEmpty && _valid(_scope)) {
      final scope = _scope;
      TeacherDataService.markTeacherThreadRead(thread).then((ok) {
        if (ok || !_valid(scope)) return;
        final current = _parentConversations.where((c) => c.threadId == thread).firstOrNull;
        if (current == null) return;
        current.unread = true;
        if (current.unreadCount == 0) current.unreadCount = previousCount > 0 ? previousCount : 1;
        _saveParentConversations();
        notifyListeners();
      });
    }
    _saveParentConversations();
    notifyListeners();
  }

  Future<void> deleteTeacherMessage(String parentOrThreadId, String messageId) async {
    final idx = _parentConversations.indexWhere((c) => c.threadId == parentOrThreadId || c.parentId == parentOrThreadId);
    if (idx != -1) {
      final mIdx = _parentConversations[idx].messages.indexWhere((m) => m.id == messageId);
      if (mIdx != -1) {
        final m = _parentConversations[idx].messages[mIdx];
        _parentConversations[idx].messages[mIdx] = ParentMessage(
          id: m.id,
          text: 'This message was deleted',
          sender: m.sender,
          timestamp: m.timestamp,
          readAt: m.readAt,
          isDeleted: true,
          status: m.status,
        );
        notifyListeners();
      }
      TeacherDataService.deleteTeacherMessage(messageId).catchError((_) => false);
    }
  }

  Future<ParentConversation> openOrCreateParentChat(Student student) async {
    final scope = _scope;
    if (!_valid(scope)) throw StateError('No active academic year');
    final existingIdx = _parentConversations.indexWhere(
      (c) => (c.studentId != null && c.studentId == student.id) || c.studentName == student.name,
    );
    if (existingIdx != -1) {
      return _parentConversations[existingIdx];
    }

    final liveThread = await TeacherDataService.startOrGetTeacherChatThread(student.id);
    if (!_valid(scope)) throw StateError('Teacher context changed');
    if (liveThread != null) {
      final idx = _parentConversations.indexWhere(
        (c) => (liveThread.threadId != null && c.threadId == liveThread.threadId) ||
            (c.studentId != null && c.studentId == student.id),
      );
      if (idx != -1) {
        return _parentConversations[idx];
      }
      _parentConversations.insert(0, liveThread);
      notifyListeners();
      return liveThread;
    }

    final cleanParent = student.parentName
        .replaceFirst(RegExp(r'^(Mr\.|Mrs\.|Ms\.|Mr|Mrs|Ms)\s*', caseSensitive: false), '')
        .trim();
    final fallbackConv = ParentConversation(
      parentId: 'P_${student.id}',
      parentName: cleanParent.isNotEmpty ? cleanParent : 'Parent',
      studentId: student.id,
      studentName: student.name,
      studentClass: student.studentClass,
      mobile: student.parentMobile,
      lastMessage: '',
      messages: [],
      timeLabel: 'Just now',
    );
    _parentConversations.insert(0, fallbackConv);
    notifyListeners();
    return fallbackConv;
  }

  void startNewConversation(ParentConversation newConv) {
    _parentConversations.insert(0, newConv);
    notifyListeners();
  }

  void addParentMessageObject(String parentId, ParentMessage message) {
    final idx = _parentConversations.indexWhere((c) => c.parentId == parentId || c.threadId == parentId);
    if (idx != -1) {
      _parentConversations[idx].messages.add(message);
      _parentConversations[idx].lastMessage = message.text;
      notifyListeners();
    }
  }

  void removeUnconfirmedMessage(String thread, String messageId) {
    final conv = _parentConversations.where((c) => c.threadId == thread || c.parentId == thread).firstOrNull;
    if (conv == null) return;
    conv.messages.removeWhere((m) => m.id == messageId && m.failed);
    conv.lastMessage = conv.messages.lastOrNull?.text ?? '';
    conv.lastMessageAt = DateTime.tryParse(conv.messages.lastOrNull?.timestamp ?? '');
    _saveParentConversations();
    notifyListeners();
  }

  // Check if today is a registered holiday or weekend
  Holiday? getTodayHoliday() {
    final now = DateTime.now();
    for (var h in _holidays) {
      if (h.fullDate.year == now.year &&
          h.fullDate.month == now.month &&
          h.fullDate.day == now.day) {
        return h;
      }
    }
    return null;
  }


}
