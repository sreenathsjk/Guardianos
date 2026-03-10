import 'dart:async';
import 'dart:convert';
import 'package:device_apps/device_apps.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/services.dart';
import 'package:usage_stats/usage_stats.dart';
import '../models/app_info_model.dart';
import '../models/device_profile_model.dart';

/// Automatically reads ALL installed apps from device.
/// No user input required — reads directly from Android OS.
class AppScannerService {
  static const _platform = MethodChannel('com.guardianOS.ai/scanner');
  static const _eventChannel = EventChannel('com.guardianOS.ai/app_events');

  final DeviceInfoPlugin _deviceInfo = DeviceInfoPlugin();
  StreamController<AppInstallEvent>? _installEventController;

  Stream<AppInstallEvent> get appInstallStream =>
      _installEventController!.stream;

  // ── Auto-read ALL installed apps ─────────────────────────────
  /// Called automatically on app start and every 30 minutes.
  /// Zero user interaction needed.
  Future<List<AppInfoModel>> getAllInstalledApps() async {
    try {
      final List<Application> apps =
          await DeviceApps.getInstalledApplications(
        includeAppIcons: true,
        includeSystemApps: false,       // Skip system apps
        onlyAppsWithLaunchIntent: true, // Only user-visible apps
      );

      final List<AppInfoModel> results = [];

      for (final app in apps) {
        final permissions = await _getAppPermissions(app.packageName);
        final usageStats = await _getAppUsageStats(app.packageName);

        results.add(AppInfoModel(
          appName: app.appName,
          packageName: app.packageName,
          versionName: app.versionName ?? '1.0',
          installDate: app.installTimeMillis,
          lastUpdated: app.updateTimeMillis,
          permissions: permissions,
          icon: app is ApplicationWithIcon ? app.icon : null,
          dataUsageMB: usageStats?.totalTimeInForeground ?? 0,
          isSystemApp: app.systemApp,
        ));
      }

      return results;
    } catch (e) {
      // Fallback to platform channel
      return await _getAppsViaPlatformChannel();
    }
  }

  // ── Get device hardware profile automatically ─────────────────
  Future<DeviceProfileModel> getDeviceProfile() async {
    final AndroidDeviceInfo androidInfo = await _deviceInfo.androidInfo;

    return DeviceProfileModel(
      brand: androidInfo.brand,
      model: androidInfo.model,
      manufacturer: androidInfo.manufacturer,
      androidVersion: androidInfo.version.release,
      sdkVersion: androidInfo.version.sdkInt,
      isRooted: await _checkIfRooted(),
      fingerprint: androidInfo.fingerprint,
      hardware: androidInfo.hardware,
      board: androidInfo.board,
      bootloader: androidInfo.bootloader,
      securityPatchLevel: androidInfo.version.securityPatch ?? 'Unknown',
      buildType: androidInfo.type,
      isPhysicalDevice: androidInfo.isPhysicalDevice,
    );
  }

  // ── Get app permissions automatically ────────────────────────
  Future<List<String>> _getAppPermissions(String packageName) async {
    try {
      final result = await _platform.invokeMethod(
        'getAppPermissions',
        {'packageName': packageName},
      );
      return List<String>.from(result ?? []);
    } catch (_) {
      return [];
    }
  }

  // ── Get app usage statistics ──────────────────────────────────
  Future<UsageInfo?> _getAppUsageStats(String packageName) async {
    try {
      final now = DateTime.now();
      final oneWeekAgo = now.subtract(const Duration(days: 7));
      final stats = await UsageStats.queryUsageStats(oneWeekAgo, now);
      return stats.firstWhere(
        (s) => s.packageName == packageName,
        orElse: () => UsageInfo(),
      );
    } catch (_) {
      return null;
    }
  }

  // ── Check if device is rooted ─────────────────────────────────
  Future<bool> _checkIfRooted() async {
    try {
      final result = await _platform.invokeMethod('isDeviceRooted');
      return result as bool? ?? false;
    } catch (_) {
      return false;
    }
  }

  // ── Fallback via platform channel ─────────────────────────────
  Future<List<AppInfoModel>> _getAppsViaPlatformChannel() async {
    try {
      final String result =
          await _platform.invokeMethod('getAllInstalledApps');
      final List<dynamic> apps = json.decode(result);
      return apps.map((a) => AppInfoModel.fromMap(a)).toList();
    } catch (e) {
      return [];
    }
  }

  // ── Listen for new app installs AUTOMATICALLY ─────────────────
  /// This starts listening for package install/uninstall broadcasts.
  /// When user installs any new app, it auto-triggers a scan.
  void startListeningForNewInstalls({
    required Function(AppInfoModel) onNewAppInstalled,
    required Function(String) onAppUninstalled,
  }) {
    _installEventController ??= StreamController<AppInstallEvent>.broadcast();

    // Listen to Android broadcast receiver events
    _eventChannel.receiveBroadcastStream().listen((event) {
      final Map<String, dynamic> data = Map<String, dynamic>.from(event);
      final eventType = data['type'] as String;
      final packageName = data['packageName'] as String;

      if (eventType == 'PACKAGE_ADDED') {
        // Auto-scan newly installed app immediately
        _scanNewApp(packageName).then((appInfo) {
          if (appInfo != null) onNewAppInstalled(appInfo);
        });
      } else if (eventType == 'PACKAGE_REMOVED') {
        onAppUninstalled(packageName);
      }
    });
  }

  Future<AppInfoModel?> _scanNewApp(String packageName) async {
    try {
      final Application? app =
          await DeviceApps.getApp(packageName, includeAppIcons: true);
      if (app == null) return null;

      final permissions = await _getAppPermissions(packageName);
      return AppInfoModel(
        appName: app.appName,
        packageName: app.packageName,
        versionName: app.versionName ?? '1.0',
        installDate: app.installTimeMillis,
        lastUpdated: app.updateTimeMillis,
        permissions: permissions,
        icon: app is ApplicationWithIcon ? app.icon : null,
        dataUsageMB: 0,
        isSystemApp: false,
      );
    } catch (_) {
      return null;
    }
  }

  // ── Get real-time sensor access ───────────────────────────────
  Future<SensorAccessInfo> getCurrentSensorAccess() async {
    try {
      final result = await _platform.invokeMethod('getCurrentSensorAccess');
      return SensorAccessInfo.fromMap(Map<String, dynamic>.from(result));
    } catch (_) {
      return SensorAccessInfo.empty();
    }
  }

  // ── Get network activity per app ──────────────────────────────
  Future<Map<String, NetworkStats>> getNetworkStats() async {
    try {
      final result = await _platform.invokeMethod('getNetworkStats');
      final Map<String, dynamic> data = Map<String, dynamic>.from(result);
      return data.map((k, v) =>
          MapEntry(k, NetworkStats.fromMap(Map<String, dynamic>.from(v))));
    } catch (_) {
      return {};
    }
  }
}

// ── Supporting Models ─────────────────────────────────────────

class SensorAccessInfo {
  final String? cameraPackage;
  final String? micPackage;
  final bool isCameraActive;
  final bool isMicActive;

  SensorAccessInfo({
    this.cameraPackage,
    this.micPackage,
    required this.isCameraActive,
    required this.isMicActive,
  });

  factory SensorAccessInfo.fromMap(Map<String, dynamic> m) => SensorAccessInfo(
        cameraPackage: m['cameraPackage'],
        micPackage: m['micPackage'],
        isCameraActive: m['isCameraActive'] ?? false,
        isMicActive: m['isMicActive'] ?? false,
      );

  factory SensorAccessInfo.empty() => SensorAccessInfo(
        isCameraActive: false,
        isMicActive: false,
      );
}

class NetworkStats {
  final int txBytes;
  final int rxBytes;

  NetworkStats({required this.txBytes, required this.rxBytes});

  factory NetworkStats.fromMap(Map<String, dynamic> m) =>
      NetworkStats(txBytes: m['txBytes'] ?? 0, rxBytes: m['rxBytes'] ?? 0);

  double get totalMB => (txBytes + rxBytes) / (1024 * 1024);
}

class AppInstallEvent {
  final String type;
  final String packageName;
  AppInstallEvent({required this.type, required this.packageName});
}
