// models/app_info_model.dart
import 'dart:typed_data';

class AppInfoModel {
  final String appName;
  final String packageName;
  final String versionName;
  final int installDate;
  final int lastUpdated;
  final List<String> permissions;
  final Uint8List? icon;
  final int dataUsageMB;
  final bool isSystemApp;

  AppInfoModel({
    required this.appName,
    required this.packageName,
    required this.versionName,
    required this.installDate,
    required this.lastUpdated,
    required this.permissions,
    this.icon,
    required this.dataUsageMB,
    required this.isSystemApp,
  });

  /// Map sent to Claude AI for analysis
  Map<String, dynamic> toAnalysisMap() => {
    'appName': appName,
    'packageName': packageName,
    'version': versionName,
    'installedDaysAgo': DateTime.now()
        .difference(DateTime.fromMillisecondsSinceEpoch(installDate))
        .inDays,
    'permissions': permissions,
    'dataUsageMB': dataUsageMB,
    'permissionCount': permissions.length,
    'hasCameraPermission': permissions.contains('android.permission.CAMERA'),
    'hasMicPermission': permissions.contains('android.permission.RECORD_AUDIO'),
    'hasLocationPermission': permissions.any((p) => p.contains('LOCATION')),
    'hasContactsPermission': permissions.contains('android.permission.READ_CONTACTS'),
    'hasSMSPermission': permissions.any((p) => p.contains('SMS')),
    'hasStoragePermission': permissions.any((p) => p.contains('STORAGE') || p.contains('MEDIA')),
    'hasPhonePermission': permissions.any((p) => p.contains('PHONE_STATE')),
  };

  factory AppInfoModel.fromMap(Map<String, dynamic> m) => AppInfoModel(
    appName: m['appName'] ?? '',
    packageName: m['packageName'] ?? '',
    versionName: m['versionName'] ?? '1.0',
    installDate: m['installDate'] ?? 0,
    lastUpdated: m['lastUpdated'] ?? 0,
    permissions: List<String>.from(m['permissions'] ?? []),
    dataUsageMB: m['dataUsageMB'] ?? 0,
    isSystemApp: m['isSystemApp'] ?? false,
  );
}

// models/device_profile_model.dart
class DeviceProfileModel {
  final String brand;
  final String model;
  final String manufacturer;
  final String androidVersion;
  final int sdkVersion;
  final bool isRooted;
  final String fingerprint;
  final String hardware;
  final String board;
  final String bootloader;
  final String securityPatchLevel;
  final String buildType;
  final bool isPhysicalDevice;

  DeviceProfileModel({
    required this.brand,
    required this.model,
    required this.manufacturer,
    required this.androidVersion,
    required this.sdkVersion,
    required this.isRooted,
    required this.fingerprint,
    required this.hardware,
    required this.board,
    required this.bootloader,
    required this.securityPatchLevel,
    required this.buildType,
    required this.isPhysicalDevice,
  });

  Map<String, dynamic> toMap() => {
    'brand': brand,
    'model': model,
    'manufacturer': manufacturer,
    'androidVersion': androidVersion,
    'sdkVersion': sdkVersion,
    'isRooted': isRooted,
    'securityPatchLevel': securityPatchLevel,
    'buildType': buildType,
    'isPhysicalDevice': isPhysicalDevice,
  };

  String get displayName => '$brand $model';
}

// models/threat_model.dart
enum ThreatSeverity { critical, high, medium, low }
enum ThreatType {
  cameraSpy, micSpy, clipboardSteal, locationTrack,
  dataHarvest, spyware, stalkerware, adTracker, unknown
}

class ThreatModel {
  final String id;
  final String appName;
  final String packageName;
  final ThreatType type;
  final ThreatSeverity severity;
  final String description;
  final double riskScore;
  final double aiConfidence;
  final DateTime detectedAt;
  bool isResolved;

  ThreatModel({
    required this.id,
    required this.appName,
    required this.packageName,
    required this.type,
    required this.severity,
    required this.description,
    required this.riskScore,
    required this.aiConfidence,
    required this.detectedAt,
    this.isResolved = false,
  });

  factory ThreatModel.fromJson(Map<String, dynamic> j) => ThreatModel(
    id: j['id'] ?? '',
    appName: j['appName'] ?? '',
    packageName: j['packageName'] ?? '',
    type: _parseType(j['type']),
    severity: _parseSeverity(j['severity']),
    description: j['description'] ?? '',
    riskScore: (j['riskScore'] ?? 0).toDouble(),
    aiConfidence: (j['aiConfidence'] ?? 0).toDouble(),
    detectedAt: DateTime.tryParse(j['detectedAt'] ?? '') ?? DateTime.now(),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'appName': appName,
    'packageName': packageName,
    'type': type.name,
    'severity': severity.name,
    'description': description,
    'riskScore': riskScore,
    'aiConfidence': aiConfidence,
    'detectedAt': detectedAt.toIso8601String(),
  };

  static ThreatType _parseType(String? t) {
    return ThreatType.values.firstWhere(
      (e) => e.name == t,
      orElse: () => ThreatType.unknown,
    );
  }

  static ThreatSeverity _parseSeverity(String? s) {
    return ThreatSeverity.values.firstWhere(
      (e) => e.name == s,
      orElse: () => ThreatSeverity.medium,
    );
  }

  String get severityLabel => severity.name.toUpperCase();

  String get emoji {
    switch (severity) {
      case ThreatSeverity.critical: return '🚨';
      case ThreatSeverity.high: return '⚠️';
      case ThreatSeverity.medium: return '🟡';
      case ThreatSeverity.low: return '🔵';
    }
  }
}

// models/privacy_score_model.dart
class AppPrivacyScore {
  final String appName;
  final String packageName;
  final int score;          // 0-100
  final String riskLevel;
  final List<String> risks;
  final String aiVerdict;

  AppPrivacyScore({
    required this.appName,
    required this.packageName,
    required this.score,
    required this.riskLevel,
    required this.risks,
    required this.aiVerdict,
  });

  factory AppPrivacyScore.fromJson(Map<String, dynamic> j) => AppPrivacyScore(
    appName: j['appName'] ?? '',
    packageName: j['packageName'] ?? '',
    score: j['score'] ?? 50,
    riskLevel: j['riskLevel'] ?? 'medium',
    risks: List<String>.from(j['risks'] ?? []),
    aiVerdict: j['aiVerdict'] ?? '',
  );

  Map<String, dynamic> toJson() => {
    'appName': appName,
    'packageName': packageName,
    'score': score,
    'riskLevel': riskLevel,
    'risks': risks,
    'aiVerdict': aiVerdict,
  };
}
