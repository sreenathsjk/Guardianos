import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:flutter_background_service_android/flutter_background_service_android.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:device_apps/device_apps.dart';

/// Runs permanently in background — even when app is closed.
/// Monitors app installs, sensor access, and behavior changes.
/// Automatically triggers Claude AI analysis on new threats.
class BackgroundMonitorService {
  static const int _notificationId = 888;
  static const String _channelId = 'guardianos_monitor';

  // ── Initialize background service ────────────────────────────
  static Future<void> initialize() async {
    final service = FlutterBackgroundService();

    // Create persistent notification channel
    const AndroidNotificationChannel channel = AndroidNotificationChannel(
      _channelId,
      'GuardianOS Monitor',
      description: 'Privacy monitoring running in background',
      importance: Importance.low,
    );

    final FlutterLocalNotificationsPlugin notificationsPlugin =
        FlutterLocalNotificationsPlugin();

    await notificationsPlugin
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(channel);

    await service.configure(
      androidConfiguration: AndroidConfiguration(
        onStart: onServiceStart,
        autoStart: true,          // Starts automatically on boot
        isForegroundMode: true,   // Cannot be killed by Android
        notificationChannelId: _channelId,
        initialNotificationTitle: 'GuardianOS AI',
        initialNotificationContent: '🛡️ Privacy protection active',
        foregroundServiceNotificationId: _notificationId,
      ),
      iosConfiguration: IosConfiguration(
        autoStart: true,
        onForeground: onServiceStart,
        onBackground: onIosBackground,
      ),
    );

    await service.startService();
  }

  // ── Main background service entry point ───────────────────────
  /// This runs ALWAYS — even when phone is locked, app is closed.
  @pragma('vm:entry-point')
  static Future<void> onServiceStart(ServiceInstance service) async {
    DartPluginRegistrant.ensureInitialized();

    if (service is AndroidServiceInstance) {
      service.on('setAsForeground').listen((event) {
        service.setAsForegroundService();
      });
      service.on('setAsBackground').listen((event) {
        service.setAsBackgroundService();
      });
    }

    // ── Scan every 30 minutes automatically ──────────────────────
    Timer.periodic(const Duration(minutes: 30), (timer) async {
      await _periodicScan(service);
    });

    // ── Check sensor access every 10 seconds ─────────────────────
    Timer.periodic(const Duration(seconds: 10), (timer) async {
      await _checkSensorAccess(service);
    });

    // ── Check for new app installs every 5 minutes ───────────────
    Timer.periodic(const Duration(minutes: 5), (timer) async {
      await _checkNewInstalls(service);
    });

    service.on('stopService').listen((event) {
      timer.cancel(); // Stop all timers
      service.stopSelf();
    });
  }

  // ── Periodic full scan ────────────────────────────────────────
  static Future<void> _periodicScan(ServiceInstance service) async {
    try {
      // Read all installed apps
      final apps = await DeviceApps.getInstalledApplications(
        includeSystemApps: false,
        onlyAppsWithLaunchIntent: true,
      );

      final appNames = apps.map((a) => a.appName).toList();

      // Send to background AI analysis
      service.invoke('onScanComplete', {
        'appCount': apps.length,
        'appNames': appNames,
        'timestamp': DateTime.now().toIso8601String(),
      });
    } catch (e) {
      service.invoke('onScanError', {'error': e.toString()});
    }
  }

  // ── Monitor camera & microphone access ────────────────────────
  static Future<void> _checkSensorAccess(ServiceInstance service) async {
    // Checks via AppOps if any app is using camera/mic right now
    // This is handled by the native Android platform channel
    service.invoke('checkSensors', {
      'timestamp': DateTime.now().millisecondsSinceEpoch,
    });
  }

  // ── Detect newly installed apps ───────────────────────────────
  static List<String> _previousAppList = [];

  static Future<void> _checkNewInstalls(ServiceInstance service) async {
    final apps = await DeviceApps.getInstalledApplications(
      includeSystemApps: false,
      onlyAppsWithLaunchIntent: true,
    );
    final currentList = apps.map((a) => a.packageName).toList();

    if (_previousAppList.isNotEmpty) {
      // Find newly installed apps
      final newApps = currentList
          .where((pkg) => !_previousAppList.contains(pkg))
          .toList();

      // Find uninstalled apps
      final removedApps = _previousAppList
          .where((pkg) => !currentList.contains(pkg))
          .toList();

      for (final pkg in newApps) {
        final app = apps.firstWhere((a) => a.packageName == pkg);
        service.invoke('onNewAppDetected', {
          'packageName': pkg,
          'appName': app.appName,
          'timestamp': DateTime.now().toIso8601String(),
        });
      }

      for (final pkg in removedApps) {
        service.invoke('onAppRemoved', {'packageName': pkg});
      }
    }

    _previousAppList = currentList;
  }

  @pragma('vm:entry-point')
  static Future<bool> onIosBackground(ServiceInstance service) async {
    return true;
  }

  // ── Control service from UI ───────────────────────────────────
  static Future<void> stopService() async {
    final service = FlutterBackgroundService();
    service.invoke('stopService');
  }

  static Future<bool> isRunning() async {
    final service = FlutterBackgroundService();
    return await service.isRunning();
  }
}
