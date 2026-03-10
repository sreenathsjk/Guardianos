import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../models/app_info_model.dart';
import '../models/device_profile_model.dart';
import '../models/threat_model.dart';
import '../models/privacy_score_model.dart';

/// Sends real device data to GuardianOS backend → Claude AI.
/// Returns real threat analysis, not hardcoded data.
class AIAnalysisService {
  static const String _baseUrl = 'https://api.guardianOS.ai/v1';
  static const Duration _timeout = Duration(seconds: 30);
  final FlutterSecureStorage _storage = const FlutterSecureStorage();

  // ── Full device scan with Claude AI ──────────────────────────
  /// Takes REAL apps from device → sends to Claude AI → returns analysis
  Future<DeviceScanResult> scanDevice({
    required List<AppInfoModel> installedApps,
    required DeviceProfileModel deviceProfile,
  }) async {
    final token = await _getAuthToken();

    final payload = {
      'device': deviceProfile.toMap(),
      'apps': installedApps.map((a) => a.toAnalysisMap()).toList(),
      'scanTimestamp': DateTime.now().toIso8601String(),
    };

    final response = await http
        .post(
          Uri.parse('$_baseUrl/scan/full'),
          headers: _headers(token),
          body: json.encode(payload),
        )
        .timeout(_timeout);

    if (response.statusCode == 200) {
      return DeviceScanResult.fromJson(json.decode(response.body));
    }
    throw AIAnalysisException('Scan failed: ${response.statusCode}');
  }

  // ── Analyze single newly installed app ────────────────────────
  /// Called automatically when user installs any new app
  Future<AppPrivacyScore> analyzeNewApp({
    required AppInfoModel app,
    required DeviceProfileModel deviceProfile,
  }) async {
    final token = await _getAuthToken();

    final response = await http
        .post(
          Uri.parse('$_baseUrl/scan/app'),
          headers: _headers(token),
          body: json.encode({
            'app': app.toAnalysisMap(),
            'device': deviceProfile.toMap(),
          }),
        )
        .timeout(_timeout);

    if (response.statusCode == 200) {
      return AppPrivacyScore.fromJson(json.decode(response.body));
    }
    throw AIAnalysisException('App analysis failed: ${response.statusCode}');
  }

  // ── Analyze behavior event (from background monitor) ─────────
  Future<ThreatModel?> analyzeBehaviorEvent({
    required String packageName,
    required String eventType,
    required Map<String, dynamic> eventData,
  }) async {
    final token = await _getAuthToken();

    final response = await http
        .post(
          Uri.parse('$_baseUrl/threats/analyze'),
          headers: _headers(token),
          body: json.encode({
            'packageName': packageName,
            'eventType': eventType,
            'eventData': eventData,
            'timestamp': DateTime.now().toIso8601String(),
          }),
        )
        .timeout(const Duration(seconds: 10));

    if (response.statusCode == 200) {
      final data = json.decode(response.body);
      if (data['isThreat'] == true) {
        return ThreatModel.fromJson(data['threat']);
      }
    }
    return null;
  }

  // ── Get AI privacy report ─────────────────────────────────────
  Future<PrivacyReport> generatePrivacyReport({
    required List<AppPrivacyScore> appScores,
    required DeviceProfileModel deviceProfile,
    required List<ThreatModel> recentThreats,
  }) async {
    final token = await _getAuthToken();

    final response = await http
        .post(
          Uri.parse('$_baseUrl/reports/generate'),
          headers: _headers(token),
          body: json.encode({
            'appScores': appScores.map((s) => s.toJson()).toList(),
            'device': deviceProfile.toMap(),
            'threats': recentThreats.map((t) => t.toJson()).toList(),
          }),
        )
        .timeout(const Duration(seconds: 45));

    if (response.statusCode == 200) {
      return PrivacyReport.fromJson(json.decode(response.body));
    }
    throw AIAnalysisException('Report generation failed');
  }

  // ── Helpers ───────────────────────────────────────────────────
  Map<String, String> _headers(String? token) => {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer ${token ?? ''}',
        'X-App-Version': '1.0.0',
        'X-Platform': 'android',
      };

  Future<String?> _getAuthToken() async {
    return await _storage.read(key: 'auth_token');
  }
}

// ── Result Models ─────────────────────────────────────────────

class DeviceScanResult {
  final int overallScore;
  final String riskLevel;
  final List<AppPrivacyScore> appScores;
  final List<ThreatModel> threats;
  final int totalAppsScanned;
  final int criticalApps;
  final String aiSummary;
  final DateTime scannedAt;

  DeviceScanResult({
    required this.overallScore,
    required this.riskLevel,
    required this.appScores,
    required this.threats,
    required this.totalAppsScanned,
    required this.criticalApps,
    required this.aiSummary,
    required this.scannedAt,
  });

  factory DeviceScanResult.fromJson(Map<String, dynamic> j) =>
      DeviceScanResult(
        overallScore: j['overallScore'] ?? 50,
        riskLevel: j['riskLevel'] ?? 'MEDIUM',
        appScores: (j['appScores'] as List? ?? [])
            .map((a) => AppPrivacyScore.fromJson(a))
            .toList(),
        threats: (j['threats'] as List? ?? [])
            .map((t) => ThreatModel.fromJson(t))
            .toList(),
        totalAppsScanned: j['totalAppsScanned'] ?? 0,
        criticalApps: j['criticalApps'] ?? 0,
        aiSummary: j['aiSummary'] ?? '',
        scannedAt: DateTime.tryParse(j['scannedAt'] ?? '') ?? DateTime.now(),
      );
}

class PrivacyReport {
  final String executiveSummary;
  final List<String> topRisks;
  final List<String> immediateActions;
  final String appRecommendations;
  final String permissionAdvice;
  final String overallVerdict;
  final DateTime generatedAt;

  PrivacyReport({
    required this.executiveSummary,
    required this.topRisks,
    required this.immediateActions,
    required this.appRecommendations,
    required this.permissionAdvice,
    required this.overallVerdict,
    required this.generatedAt,
  });

  factory PrivacyReport.fromJson(Map<String, dynamic> j) => PrivacyReport(
        executiveSummary: j['executiveSummary'] ?? '',
        topRisks: List<String>.from(j['topRisks'] ?? []),
        immediateActions: List<String>.from(j['immediateActions'] ?? []),
        appRecommendations: j['appRecommendations'] ?? '',
        permissionAdvice: j['permissionAdvice'] ?? '',
        overallVerdict: j['overallVerdict'] ?? '',
        generatedAt:
            DateTime.tryParse(j['generatedAt'] ?? '') ?? DateTime.now(),
      );
}

class AIAnalysisException implements Exception {
  final String message;
  AIAnalysisException(this.message);

  @override
  String toString() => 'AIAnalysisException: $message';
}
