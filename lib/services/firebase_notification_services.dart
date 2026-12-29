import 'dart:async';
import 'dart:convert';

import 'package:base_proj/components/app_logger.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:get/get.dart';

/// Top-level handler for FCM messages received while the app is in the
/// background or terminated. Must remain a top-level function annotated with
/// `@pragma('vm:entry-point')` so Dart tree-shaking keeps it in release builds.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp();
    }
  } catch (e) {
    printMessage('Firebase background init failed: $e');
  }
  printMessage(
    'FCM background message: id=${message.messageId}, data=${message.data}',
  );
}

/// Top-level handler for local notification action taps that wake the app in
/// the background without bringing the UI to the foreground.
@pragma('vm:entry-point')
void notificationTapBackground(NotificationResponse response) {
  printMessage(
    'Background notification tap: id=${response.id}, '
    'actionId=${response.actionId}, payload=${response.payload}',
  );
}

class FCMService extends GetxService {
  static FCMService get to => Get.find<FCMService>();

  /// Default Android notification channel. Must match
  /// `com.google.firebase.messaging.default_notification_channel_id` in
  /// `android/app/src/main/AndroidManifest.xml`.
  static const defaultChannel = AndroidNotificationChannel(
    'high_importance_channel',
    'High Importance Notifications',
    description: 'This channel is used for important notifications.',
    importance: Importance.high,
    playSound: true,
    enableVibration: true,
  );

  final _localNotifications = FlutterLocalNotificationsPlugin();

  /// Current FCM device token (empty until Firebase is configured & fetched).
  final RxString fcmToken = ''.obs;

  /// Optional callback invoked when a user taps a notification (foreground,
  /// background, or terminated cold launch).
  void Function(Map<String, dynamic> data)? onNotificationTap;

  /// Optional callback invoked when a foreground FCM message arrives.
  void Function(RemoteMessage message)? onForegroundMessage;

  /// Optional callback invoked whenever the FCM registration token changes.
  void Function(String token)? onTokenUpdated;

  bool _isLocalNotificationsInitialized = false;
  bool _isFirebaseMessagingInitialized = false;

  StreamSubscription<RemoteMessage>? _onMessageSub;
  StreamSubscription<RemoteMessage>? _onMessageOpenedAppSub;
  StreamSubscription<String>? _onTokenRefreshSub;

  /// Initializes local notifications and, if Firebase has been configured and
  /// initialized, sets up Firebase Cloud Messaging listeners and permissions.
  Future<FCMService> init() async {
    await _initLocalNotifications();
    await _initFirebaseMessaging();
    return this;
  }

  /// Safely initializes Firebase and registers the background message handler.
  /// Returns `true` if Firebase is ready, or `false` when platform config files
  /// (`google-services.json`, `GoogleService-Info.plist`, or `firebase_options.dart`)
  /// have not been added yet.
  static Future<bool> initializeFirebase() async {
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
      return true;
    } catch (e) {
      printMessage(
        'Firebase not initialized. Run `flutterfire configure` and add '
        'google-services.json / GoogleService-Info.plist to enable FCM. ($e)',
      );
      return false;
    }
  }

  // --------------------------------------------------
  // LOCAL NOTIFICATIONS SETUP
  // --------------------------------------------------

  Future<void> _initLocalNotifications() async {
    if (_isLocalNotificationsInitialized) return;

    const androidSettings = AndroidInitializationSettings(
      '@mipmap/ic_launcher',
    );
    const darwinSettings = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );
    const initSettings = InitializationSettings(
      android: androidSettings,
      iOS: darwinSettings,
      macOS: darwinSettings,
    );

    final initialized = await _localNotifications.initialize(
      settings: initSettings,
      onDidReceiveNotificationResponse: _handleLocalNotificationResponse,
      onDidReceiveBackgroundNotificationResponse: notificationTapBackground,
    );
    _isLocalNotificationsInitialized = initialized ?? false;

    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      final androidPlugin = _localNotifications
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      await androidPlugin?.createNotificationChannel(defaultChannel);
      await androidPlugin?.requestNotificationsPermission();
    } else if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      await _localNotifications
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >()
          ?.requestPermissions(alert: true, badge: true, sound: true);
    }

    // Handle cold-start launch triggered by tapping a local notification.
    final launchDetails = await _localNotifications
        .getNotificationAppLaunchDetails();
    if (launchDetails != null &&
        launchDetails.didNotificationLaunchApp &&
        launchDetails.notificationResponse != null) {
      _handleLocalNotificationResponse(launchDetails.notificationResponse!);
    }
  }

  // --------------------------------------------------
  // FIREBASE MESSAGING SETUP
  // --------------------------------------------------

  Future<void> _initFirebaseMessaging() async {
    if (_isFirebaseMessagingInitialized || Firebase.apps.isEmpty) return;

    final messaging = FirebaseMessaging.instance;

    // Request notification permissions (iOS prompt; status check on Android 13+).
    final settings = await messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
      provisional: false,
    );
    printMessage('FCM permission status: ${settings.authorizationStatus.name}');

    // Enable foreground notification banners on Apple platforms.
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.macOS)) {
      await messaging.setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: true,
      );
    }

    await getFcmToken();

    // Note: firebase_messaging 17.x deprecates token APIs in favor of
    // register()/onRegistered (FID), which is disabled by default on native
    // platforms unless opted in via manifest/Info.plist.
    // ignore: deprecated_member_use
    _onTokenRefreshSub = messaging.onTokenRefresh.listen((token) {
      fcmToken.value = token;
      onTokenUpdated?.call(token);
      printMessage('FCM token refreshed: $token');
    });

    // Foreground messages.
    _onMessageSub = FirebaseMessaging.onMessage.listen((message) {
      printMessage(
        'FCM foreground message: id=${message.messageId}, '
        'title=${message.notification?.title}, data=${message.data}',
      );
      onForegroundMessage?.call(message);

      // On iOS/macOS foreground banners are already displayed via
      // setForegroundNotificationPresentationOptions above, so only show a
      // local notification manually on non-Apple platforms to avoid duplicates.
      final isApple =
          !kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.iOS ||
              defaultTargetPlatform == TargetPlatform.macOS);
      if (!isApple) {
        showRemoteNotification(message);
      }
    });

    // Notification tapped while app was in background.
    _onMessageOpenedAppSub = FirebaseMessaging.onMessageOpenedApp.listen((
      message,
    ) {
      printMessage('FCM opened from background: id=${message.messageId}');
      _handleNotificationTap(message.data);
    });

    // Notification tapped while app was terminated.
    final initialMessage = await messaging.getInitialMessage();
    if (initialMessage != null) {
      printMessage(
        'FCM opened from terminated: id=${initialMessage.messageId}',
      );
      _handleNotificationTap(initialMessage.data);
    }

    _isFirebaseMessagingInitialized = true;
  }

  // --------------------------------------------------
  // DISPLAY HELPERS
  // --------------------------------------------------

  /// Displays a local notification from an incoming [RemoteMessage].
  Future<void> showRemoteNotification(RemoteMessage message) async {
    final notification = message.notification;
    final title = notification?.title ?? message.data['title']?.toString();
    final body = notification?.body ?? message.data['body']?.toString();

    if ((title == null || title.isEmpty) && (body == null || body.isEmpty)) {
      return;
    }

    await showLocalNotification(
      id: message.hashCode & 0x7fffffff,
      title: title ?? '',
      body: body ?? '',
      data: message.data,
      channelId: notification?.android?.channelId,
    );
  }

  /// Displays an immediate local notification.
  Future<void> showLocalNotification({
    required String title,
    required String body,
    int? id,
    Map<String, dynamic>? data,
    String? channelId,
    String? channelName,
    String? channelDescription,
  }) async {
    if (!_isLocalNotificationsInitialized) {
      await _initLocalNotifications();
    }

    final resolvedChannelId = channelId ?? defaultChannel.id;
    final resolvedChannelName = channelName ?? defaultChannel.name;
    final resolvedChannelDescription =
        channelDescription ?? defaultChannel.description;

    final androidDetails = AndroidNotificationDetails(
      resolvedChannelId,
      resolvedChannelName,
      channelDescription: resolvedChannelDescription,
      importance: Importance.high,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
      playSound: true,
      enableVibration: true,
    );

    const darwinDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
      presentBanner: true,
      presentList: true,
    );

    final notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: darwinDetails,
      macOS: darwinDetails,
    );

    final notificationId =
        id ?? DateTime.now().millisecondsSinceEpoch.remainder(0x7fffffff);
    final payload = data != null && data.isNotEmpty ? jsonEncode(data) : null;

    await _localNotifications.show(
      id: notificationId,
      title: title,
      body: body,
      notificationDetails: notificationDetails,
      payload: payload,
    );
  }

  // --------------------------------------------------
  // TOKEN, TOPICS & MANAGEMENT
  // --------------------------------------------------

  /// Fetches and caches the current FCM device token.
  Future<String?> getFcmToken() async {
    if (Firebase.apps.isEmpty) return null;
    try {
      // ignore: deprecated_member_use
      final token = await FirebaseMessaging.instance.getToken();
      if (token != null) {
        fcmToken.value = token;
        onTokenUpdated?.call(token);
        printMessage('FCM token: $token');
      }
      return token;
    } catch (e) {
      printMessage('Failed to fetch FCM token: $e');
      return null;
    }
  }

  /// Deletes the current FCM device token (e.g. on logout).
  Future<void> deleteFcmToken() async {
    if (Firebase.apps.isEmpty) return;
    try {
      // ignore: deprecated_member_use
      await FirebaseMessaging.instance.deleteToken();
      fcmToken.value = '';
    } catch (e) {
      printMessage('Failed to delete FCM token: $e');
    }
  }

  /// Subscribes this device to an FCM [topic].
  Future<void> subscribeToTopic(String topic) async {
    if (Firebase.apps.isEmpty) return;
    await FirebaseMessaging.instance.subscribeToTopic(topic);
    printMessage('Subscribed to FCM topic: $topic');
  }

  /// Unsubscribes this device from an FCM [topic].
  Future<void> unsubscribeFromTopic(String topic) async {
    if (Firebase.apps.isEmpty) return;
    await FirebaseMessaging.instance.unsubscribeFromTopic(topic);
    printMessage('Unsubscribed from FCM topic: $topic');
  }

  /// Checks whether notification permissions are currently granted.
  Future<bool> isNotificationPermissionGranted() async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      final androidPlugin = _localNotifications
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      return await androidPlugin?.areNotificationsEnabled() ?? false;
    }
    if (Firebase.apps.isNotEmpty) {
      final settings = await FirebaseMessaging.instance
          .getNotificationSettings();
      return settings.authorizationStatus == AuthorizationStatus.authorized ||
          settings.authorizationStatus == AuthorizationStatus.provisional;
    }
    return false;
  }

  /// Cancels a specific local notification by [id].
  Future<void> cancelNotification(int id) => _localNotifications.cancel(id: id);

  /// Cancels all displayed and scheduled local notifications.
  Future<void> cancelAllNotifications() => _localNotifications.cancelAll();

  // --------------------------------------------------
  // TAP HANDLING
  // --------------------------------------------------

  void _handleLocalNotificationResponse(NotificationResponse response) {
    final payload = response.payload;
    if (payload == null || payload.isEmpty) {
      _handleNotificationTap(const {});
      return;
    }
    try {
      final decoded = jsonDecode(payload);
      if (decoded is Map) {
        _handleNotificationTap(Map<String, dynamic>.from(decoded));
        return;
      }
    } catch (_) {
      // Fallback if payload is a plain string rather than JSON.
    }
    _handleNotificationTap({'payload': payload});
  }

  void _handleNotificationTap(Map<String, dynamic> data) {
    printMessage('Notification tapped with data: $data');
    onNotificationTap?.call(data);
  }

  @override
  void onClose() {
    _onMessageSub?.cancel();
    _onMessageOpenedAppSub?.cancel();
    _onTokenRefreshSub?.cancel();
    super.onClose();
  }
}
