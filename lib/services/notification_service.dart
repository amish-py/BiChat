// lib/services/notification_service.dart
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:permission_handler/permission_handler.dart';

class NotificationService {
  static final NotificationService instance = NotificationService._();
  NotificationService._();

  final FlutterLocalNotificationsPlugin _notifications = FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  static const AndroidNotificationChannel _channel = AndroidNotificationChannel(
    'bichat_mentions_v2',
    'Bichat Mentions',
    description: 'High-priority alerts when someone mentions you in Bichat',
    importance: Importance.max,
    playSound: true,
    enableVibration: true,
    showBadge: true,
  );

  Future<void> init() async {
    if (_initialized) return;

    try {
      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      const darwinInit = DarwinInitializationSettings(
        requestAlertPermission: true,
        requestBadgePermission: true,
        requestSoundPermission: true,
      );
      const initSettings = InitializationSettings(
        android: androidInit,
        iOS: darwinInit,
        macOS: darwinInit,
      );

      await _notifications.initialize(
        settings: initSettings,
        onDidReceiveNotificationResponse: (response) {
          // Handle notification tap
        },
      );

      // Create high-priority notification channel on Android
      final platform = _notifications.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (platform != null) {
        await platform.createNotificationChannel(_channel);
      }

      _initialized = true;
    } catch (e, st) {
      debugPrint('NotificationService init error: $e\n$st');
    }
  }

  /// Explicitly requests notification permission at runtime when an Activity is active
  Future<bool> requestPermission() async {
    try {
      if (!_initialized) {
        await init();
      }
      final platform = _notifications.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (platform != null) {
        final granted = await platform.requestNotificationsPermission();
        if (granted == true) return true;
      }
      final status = await Permission.notification.request();
      return status.isGranted;
    } catch (e) {
      debugPrint('Error requesting notification permission: $e');
      return false;
    }
  }

  Future<void> showMentionNotification({
    required String sender,
    required String text,
    String? roomTitle,
  }) async {
    try {
      if (!_initialized) {
        await init();
      }

      // Trigger heavy haptic vibration
      HapticFeedback.heavyImpact();

      final title = roomTitle != null && roomTitle.isNotEmpty
          ? '$sender mentioned you in $roomTitle'
          : '$sender mentioned you';

      final cleanBody = text.trim().isNotEmpty
          ? text.trim()
          : 'Mentioned you in chat';

      final androidDetails = AndroidNotificationDetails(
        _channel.id,
        _channel.name,
        channelDescription: _channel.description,
        importance: Importance.max,
        priority: Priority.high,
        playSound: true,
        enableVibration: true,
        icon: '@mipmap/ic_launcher',
        ticker: title,
        channelShowBadge: true,
        category: AndroidNotificationCategory.message,
        styleInformation: BigTextStyleInformation(
          cleanBody,
          contentTitle: title,
          summaryText: '@mention',
        ),
      );

      const darwinDetails = DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      );

      final notificationDetails = NotificationDetails(
        android: androidDetails,
        iOS: darwinDetails,
        macOS: darwinDetails,
      );

      final id = DateTime.now().millisecondsSinceEpoch.remainder(100000);
      await _notifications.show(
        id: id,
        title: title,
        body: cleanBody,
        notificationDetails: notificationDetails,
      );
    } catch (e, st) {
      debugPrint('Error showing mention notification: $e\n$st');
    }
  }
}

