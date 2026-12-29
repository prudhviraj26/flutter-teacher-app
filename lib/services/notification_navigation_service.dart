import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../constants/colors.dart';
import '../models/models.dart';
import '../screens/announcement_screen.dart';
import '../screens/class_update_screen.dart';
import '../screens/school_notice_screen.dart';
import '../screens/staff_notice_screen.dart';
import '../state/app_state.dart';
import 'teacher_data_service.dart';
import 'device_info_service.dart';

@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  if (kReleaseMode) debugPrint = (String? message, {int? wrapWidth}) {};
  try {
    await Firebase.initializeApp();
  } catch (_) {}
  if (kDebugMode) debugPrint('[TeacherPushBackground] Received notification');
}

class NotificationNavigationService {
  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  static final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  static const AndroidNotificationChannel _highImportanceChannel =
      AndroidNotificationChannel(
    'high_importance_channel',
    'High Importance Notifications',
    description: 'This channel is used for important school and teacher notifications.',
    importance: Importance.max,
    playSound: true,
    enableVibration: true,
  );

  static bool _isInitialized = false;

  /// Active chat identifier currently open in view (suppresses foreground notification banners)
  static String? activeChatThreadId;
  static String? activeChatParentId;

  /// Initializes Firebase and Local Notification subsystems safely
  static Future<void> initialize() async {
    if (_isInitialized) return;

    try {
      // 1. Initialize Firebase App if configured
      await Firebase.initializeApp();
      FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);

      // 2. Setup Android notification channel
      if (!kIsWeb && Platform.isAndroid) {
        await _localNotifications
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>()
            ?.createNotificationChannel(_highImportanceChannel);
      }

      // 3. Initialize Local Notifications Plugin
      const androidSettings =
          AndroidInitializationSettings('@drawable/ic_stat_veyho_v');
      const iosSettings = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );

      const initSettings = InitializationSettings(
        android: androidSettings,
        iOS: iosSettings,
      );

      await _localNotifications.initialize(
        initSettings,
        onDidReceiveNotificationResponse: (response) {
          if (response.payload != null && response.payload!.isNotEmpty) {
            try {
              final Map<String, dynamic> data = jsonDecode(response.payload!);
              handleNotificationPayload(data);
            } catch (e) {
              debugPrint('[TeacherLocalNotification] Payload parse error: $e');
            }
          }
        },
      );

      // 4. Foreground Message Listener -> Display Heads-Up Banner & Auto-Sync In-App State
      FirebaseMessaging.onMessage.listen((RemoteMessage message) {
        debugPrint('[Teacher FCM Foreground] Received notification');
        _showForegroundNotification(message);
        _syncAppStateOnNotification(message.data);
      });

      // 5. Background Message Open Listener (App running in background)
      FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
        debugPrint('[Teacher FCM OpenedApp] User tapped notification from background');
        handleNotificationPayload(message.data);
      });

      // 6. Token Refresh Listener
      FirebaseMessaging.instance.onTokenRefresh.listen((newToken) async {
        await _registerToken(newToken);
      });

      _isInitialized = true;
      debugPrint('✓ [NotificationNavigationService] Successfully initialized for Teacher App');
    } catch (e) {
      debugPrint(
        '⚠️ [NotificationNavigationService] Firebase initialization note: $e',
      );
    }
  }

  static bool _initialNotificationHandled = false;

  /// Check if the app was launched by tapping a push notification from terminated state
  static Future<void> checkInitialNotification() async {
    if (_initialNotificationHandled) return;
    try {
      final initialMessage =
          await FirebaseMessaging.instance.getInitialMessage();
      if (initialMessage != null) {
        _initialNotificationHandled = true;
        debugPrint('[Teacher FCM Terminated] App launched from notification');
        WidgetsBinding.instance.addPostFrameCallback((_) {
          handleNotificationPayload(initialMessage.data);
        });
      }
    } catch (e) {
      debugPrint('[Teacher FCM] checkInitialNotification error: $e');
    }
  }

  static bool matchesOpenChat(String? threadId, String? parentId) {
    if (threadId != null && threadId.isNotEmpty) return activeChatThreadId == threadId;
    return parentId != null && parentId.isNotEmpty && parentId == activeChatParentId;
  }

  /// Displays foreground notification heads-up banner
  static void _showForegroundNotification(RemoteMessage message) {
    final notification = message.notification;
    if (notification == null) return;

    // Suppress notification banner if user currently has this chat thread open
    final chatThread = message.data['threadId']?.toString();
    final chatParent = message.data['parentId']?.toString();
    final type = message.data['type']?.toString().toLowerCase();
    if (type == 'chat' || type == 'parent_chat') {
      if (matchesOpenChat(chatThread, chatParent)) {
        return;
      }
    }

    final androidDetails = AndroidNotificationDetails(
      _highImportanceChannel.id,
      _highImportanceChannel.name,
      channelDescription: _highImportanceChannel.description,
      importance: Importance.max,
      priority: Priority.high,
      icon: '@drawable/ic_stat_veyho_v',
      color: const Color(0xFF0F766E), // AppColors.primary
      playSound: true,
      enableVibration: true,
    );

    const iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    );

    final details = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
    );

    final payloadString =
        message.data.isNotEmpty ? jsonEncode(message.data) : null;

    _localNotifications.show(
      message.hashCode,
      notification.title,
      notification.body,
      details,
      payload: payloadString,
    );
  }

  /// Request push permission and register token with backend.
  /// If already authorized, skips prompt and quietly refreshes token.
  static Future<bool> requestPermissionAndRegister() async {
    try {
      final messaging = FirebaseMessaging.instance;

      // 1. Check current permission status first
      final currentSettings = await messaging.getNotificationSettings();
      if (currentSettings.authorizationStatus == AuthorizationStatus.authorized ||
          currentSettings.authorizationStatus == AuthorizationStatus.provisional) {
        return await _fetchAndRegisterToken(messaging);
      }

      // 2. If not yet determined, prompt using Android/iOS native dialog
      final settings = await messaging.requestPermission(
        alert: true,
        announcement: false,
        badge: true,
        carPlay: false,
        criticalAlert: false,
        provisional: false,
        sound: true,
      );

      final isAuthorized =
          settings.authorizationStatus == AuthorizationStatus.authorized ||
              settings.authorizationStatus == AuthorizationStatus.provisional;

      if (!isAuthorized) {
        debugPrint('[Teacher FCM] Push permissions denied or dismissed by user');
        return false;
      }

      return await _fetchAndRegisterToken(messaging);
    } catch (e) {
      debugPrint('[Teacher FCM] requestPermissionAndRegister error: $e');
    }
    return false;
  }

  static const String _lastRegisteredTokenKey = 'last_registered_fcm_token';
  static const String _lastRegisteredVersionKey = 'last_registered_app_version';

  /// Silently syncs FCM token on app resume only if token or app version changed
  static Future<void> syncTokenIfNeeded() async {
    try {
      final messaging = FirebaseMessaging.instance;
      final settings = await messaging.getNotificationSettings();
      if (settings.authorizationStatus != AuthorizationStatus.authorized &&
          settings.authorizationStatus != AuthorizationStatus.provisional) {
        return;
      }

      await _fetchAndRegisterToken(messaging);
    } catch (_) {
      debugPrint('[Teacher FCM] Token sync unavailable');
    }
  }

  static Future<bool> _fetchAndRegisterToken(FirebaseMessaging messaging) async {
    try {
      final token = await messaging.getToken();
      if (token == null || token.isEmpty) return false;
      return await _registerToken(token);
    } catch (_) {
      return false;
    }
  }

  static const _ownerKey = 'teacher_push_owner';
  static final _registrations = <(String, String), Future<bool>>{};
  static int _registrationEpoch = 0;

  static Future<bool> _registerToken(String token) async {
    final context = navigatorKey.currentContext;
    if (context == null || !context.mounted) return false;
    final state = Provider.of<AppState>(context, listen: false);
    final owner = state.pushOwner;
    if (owner == null || token.isEmpty) return false;
    final epoch = _registrationEpoch;
    final key = (owner, token);
    return _registrations.putIfAbsent(key, () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final telemetry = await DeviceInfoService.getDeviceTelemetry();
        if (epoch != _registrationEpoch || state.pushOwner != owner) return false;
        if (prefs.getString(_ownerKey) == owner &&
            prefs.getString(_lastRegisteredTokenKey) == token &&
            prefs.getString(_lastRegisteredVersionKey) == telemetry.appVersion) {
          return true;
        }
        final registered = await TeacherDataService.registerDeviceToken(
          deviceToken: token,
          platform: telemetry.platform,
          deviceUuid: telemetry.deviceUuid,
          deviceModel: telemetry.deviceModel,
          deviceManufacturer: telemetry.deviceManufacturer,
          osVersion: telemetry.osVersion,
          appVersion: telemetry.appVersion,
          locale: telemetry.locale,
          timezone: telemetry.timezone,
        );
        if (!registered || epoch != _registrationEpoch || state.pushOwner != owner) return false;
        await prefs.setString(_lastRegisteredTokenKey, token);
        await prefs.setString(_lastRegisteredVersionKey, telemetry.appVersion);
        if (epoch != _registrationEpoch || state.pushOwner != owner) return false;
        await prefs.setString(_ownerKey, owner);
        return true;
      } catch (_) {
        return false;
      } finally {
        if (epoch == _registrationEpoch) _registrations.remove(key);
      }
    });
  }

  /// Unregister FCM token on logout
  static Future<void> unregisterDeviceToken() async {
    _registrationEpoch++;
    _registrations.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_ownerKey);
      await prefs.remove(_lastRegisteredTokenKey);
      final token = await FirebaseMessaging.instance.getToken();
      if (token != null && token.isNotEmpty) {
        await TeacherDataService.removeDeviceToken(token);
        debugPrint('[Teacher FCM] Device token removed on logout');
      }
    } catch (e) {
      debugPrint('[Teacher FCM] unregisterDeviceToken note: $e');
    }
  }

  /// Resolves specific Teacher App module type from `targetType` and `broadcastType`
  /// when `data['type']` is generic (`notice`, `broadcast`, or empty).
  static String _resolveEffectiveType(Map<String, dynamic> data) {
    final rawType = data['type']?.toString().toLowerCase().trim() ?? '';
    final broadcastType =
        data['broadcastType']?.toString().toLowerCase().trim() ?? '';
    final targetType =
        data['targetType']?.toString().toLowerCase().trim() ?? '';

    if (targetType == 'staff_only' || rawType == 'staff_notice') {
      return 'staff_notice';
    }
    if (rawType.isEmpty || rawType == 'notice' || rawType == 'broadcast') {
      if (broadcastType == 'homework' || broadcastType == 'classwork') {
        return 'class_update';
      }
      if (broadcastType == 'class_notice') {
        return 'announcement';
      }
      if (broadcastType.isNotEmpty) {
        return broadcastType;
      }
    }
    if (rawType == 'class_notice') {
      return 'announcement';
    }
    return rawType;
  }

  static T? _firstWhereOrNull<T>(Iterable<T> items, bool Function(T) test) {
    for (final item in items) {
      if (test(item)) return item;
    }
    return null;
  }

  /// Real-time state synchronization when a notification arrives or is opened
  static void _syncAppStateOnNotification(Map<String, dynamic> data) {
    try {
      final context = navigatorKey.currentContext;
      if (context != null) {
        final appState = Provider.of<AppState>(context, listen: false);
        if (appState.loggedIn) {
          final type = _resolveEffectiveType(data);
          if (type == 'school_notice' ||
              type == 'staff_notice' ||
              type == 'announcement' ||
              type == 'notice' ||
              type == 'broadcast') {
            appState.refreshBroadcasts();
          } else if (type == 'class_update' ||
              type == 'homework' ||
              type == 'classwork') {
            appState.refreshClassUpdates();
          } else if (type == 'chat' || type == 'parent_chat') {
            final chatThread = data['threadId']?.toString();
            final chatParent = data['parentId']?.toString();
            if (matchesOpenChat(chatThread, chatParent)) {
              final target = activeChatThreadId ?? chatThread ?? chatParent;
              if (target != null && target.isNotEmpty) {
                appState.pollTeacherChatDelta(target);
              }
            } else {
              appState.fetchParentConversations();
            }
          } else if (type == 'attendance') {
            appState.fetchTodayAttendanceSession();
          } else {
            appState.loadLiveData();
          }
        }
      }
    } catch (e) {
      debugPrint('[Teacher FCM Sync] Note during auto-refresh: $e');
    }
  }

  /// Deep-Link Routing for Teacher App Screens (`Home -> List -> Detail`)
  static Future<void> handleNotificationPayload(Map<String, dynamic> data) async {
    debugPrint('[TeacherNotificationNavigation] Handling notification');

    // Always sync state so data is fresh
    _syncAppStateOnNotification(data);

    final nav = navigatorKey.currentState;
    if (nav == null) {
      debugPrint('⚠️ NavigatorState is null. Cannot route.');
      return;
    }

    final context = navigatorKey.currentContext;
    AppState? appState;
    if (context != null) {
      appState = Provider.of<AppState>(context, listen: false);
    }

    final effectiveType = _resolveEffectiveType(data);
    final parentId = data['parentId']?.toString();
    final threadId = data['threadId']?.toString();
    final broadcastId = data['broadcastId']?.toString();

    if (effectiveType == 'chat' || effectiveType == 'parent_chat') {
      if (matchesOpenChat(threadId, parentId)) {
        return;
      }
    }

    // Normalize stack back to /home so Back moves cleanly: Detail -> List -> Home
    nav.popUntil((route) => route.settings.name == '/home' || route.isFirst);

    switch (effectiveType) {
      case 'chat':
      case 'parent_chat':
        nav.pushNamed('/parent-connect');
        final targetId = threadId != null && threadId.isNotEmpty ? threadId : parentId;
        if (targetId != null && targetId.isNotEmpty && appState != null) {
          final scope = appState.academicContext;
          final state = appState;
          bool known() => state.parentConversations.any((c) => c.threadId == targetId || c.parentId == targetId);
          if (!known()) await appState.fetchParentConversations();
          if (!nav.mounted || scope != appState.academicContext || !known()) return;
          nav.pushNamed('/parent-connect/chat/$targetId');
        }
        break;
      case 'attendance':
        nav.pushNamed('/attendance');
        break;
      case 'staff_notice':
        nav.pushNamed('/staff-notice');
        if (appState != null && broadcastId != null && broadcastId.isNotEmpty) {
          StaffNotice? target = _firstWhereOrNull(
            appState.staffNotices,
            (n) => n.id == broadcastId,
          );
          if (target == null) {
            await appState.refreshBroadcasts();
            target = _firstWhereOrNull(
              appState.staffNotices,
              (n) => n.id == broadcastId,
            );
          }
          if (target != null && nav.mounted) {
            appState.markStaffNoticeAsRead(target.id);
            nav.push(
              MaterialPageRoute(
                builder: (_) => StaffNoticeDetailScreen(
                  notice: target!,
                  themeColor: target.category == 'Urgent'
                      ? AppColors.destructive
                      : AppColors.primary,
                ),
              ),
            );
          }
        }
        break;
      case 'announcement':
        nav.pushNamed('/announcement');
        if (appState != null && broadcastId != null && broadcastId.isNotEmpty) {
          Announcement? target = _firstWhereOrNull(
            appState.announcements,
            (a) => a.id == broadcastId,
          );
          if (target == null) {
            await appState.refreshBroadcasts();
            target = _firstWhereOrNull(
              appState.announcements,
              (a) => a.id == broadcastId,
            );
          }
          if (target != null && nav.mounted) {
            appState.markAnnouncementAsRead(target.id);
            nav.push(
              MaterialPageRoute(
                builder: (_) => AnnouncementDetailScreen(
                  announcement: target!,
                  themeColor: AppColors.primary,
                ),
              ),
            );
          }
        }
        break;
      case 'class_update':
      case 'homework':
      case 'classwork':
        nav.pushNamed('/class-update');
        if (appState != null && broadcastId != null && broadcastId.isNotEmpty) {
          ClassUpdate? target = _firstWhereOrNull(
            appState.classUpdates,
            (u) => u.id == broadcastId,
          );
          if (target == null) {
            await appState.refreshClassUpdates();
            target = _firstWhereOrNull(
              appState.classUpdates,
              (u) => u.id == broadcastId,
            );
          }
          if (target != null && nav.mounted) {
            appState.markClassUpdateAsRead(target.id);
            final isHomework = target.type.toLowerCase() == 'homework';
            nav.push(
              MaterialPageRoute(
                builder: (_) => ClassUpdateDetailScreen(
                  update: target!,
                  themeColor: isHomework ? AppColors.secondary : AppColors.primary,
                ),
              ),
            );
          }
        }
        break;
      case 'notice':
      case 'broadcast':
      case 'school_notice':
        nav.pushNamed('/school-notice');
        if (appState != null && broadcastId != null && broadcastId.isNotEmpty) {
          Notice? target = _firstWhereOrNull(
            appState.notices,
            (n) => n.id == broadcastId,
          );
          if (target == null) {
            await appState.refreshBroadcasts();
            target = _firstWhereOrNull(
              appState.notices,
              (n) => n.id == broadcastId,
            );
          }
          if (target != null && nav.mounted) {
            appState.markNoticeAsRead(target.id);
            nav.push(
              MaterialPageRoute(
                builder: (_) => SchoolNoticeDetailScreen(notice: target!),
              ),
            );
          }
        }
        break;
      case 'duty':
      case 'duty_diary':
        nav.pushNamed('/duty-diary');
        break;
      case 'event':
      case 'events':
        nav.pushNamed('/events');
        break;
      case 'gallery':
        nav.pushNamed('/gallery');
        break;
      case 'holiday':
      case 'holidays':
        nav.pushNamed('/holidays');
        break;
      case 'library':
        nav.pushNamed('/all-sections');
        nav.pushNamed('/library');
        break;
      default:
        // popUntil already returned cleanly to /home
        break;
    }
  }
}

