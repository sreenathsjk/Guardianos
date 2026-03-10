import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import '../services/app_scanner_service.dart';
import '../services/ai_analysis_service.dart';
import '../services/threat_database_service.dart';
import '../models/app_info_model.dart';
import '../main.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with SingleTickerProviderStateMixin {

  final _scanner = locator<AppScannerService>();
  final _ai = locator<AIAnalysisService>();
  final _db = locator<ThreatDatabaseService>();

  // Real data — loaded from device
  List<AppInfoModel> _installedApps = [];
  DeviceProfileModel? _deviceProfile;
  DeviceScanResult? _scanResult;

  bool _isScanning = false;
  bool _isFirstScan = true;
  String _scanStatus = 'Tap to scan your device';
  int _scanProgress = 0;

  @override
  void initState() {
    super.initState();
    _autoScanOnStart();
    _listenForNewInstalls();
    _listenToBackgroundService();
  }

  // ── Auto-scan on app start ────────────────────────────────
  Future<void> _autoScanOnStart() async {
    await Future.delayed(const Duration(milliseconds: 800));
    await _performFullScan();
  }

  // ── Full device scan ──────────────────────────────────────
  Future<void> _performFullScan() async {
    if (_isScanning) return;

    setState(() {
      _isScanning = true;
      _scanStatus = 'Reading installed apps...';
      _scanProgress = 0;
    });

    try {
      // Step 1: Read device profile automatically
      setState(() => _scanStatus = 'Reading device profile...');
      _deviceProfile = await _scanner.getDeviceProfile();
      setState(() => _scanProgress = 20);

      // Step 2: Read ALL installed apps automatically
      setState(() => _scanStatus = 'Scanning installed apps...');
      _installedApps = await _scanner.getAllInstalledApps();
      setState(() {
        _scanStatus = 'Found ${_installedApps.length} apps — sending to AI...';
        _scanProgress = 50;
      });

      // Step 3: Send real data to Claude AI
      setState(() => _scanStatus = 'AI analyzing ${_installedApps.length} apps...');
      _scanResult = await _ai.scanDevice(
        installedApps: _installedApps,
        deviceProfile: _deviceProfile!,
      );
      setState(() => _scanProgress = 90);

      // Step 4: Save results
      await _db.saveScanResult(_scanResult!);
      setState(() {
        _scanProgress = 100;
        _isScanning = false;
        _isFirstScan = false;
        _scanStatus = 'Scan complete';
      });

    } catch (e) {
      setState(() {
        _isScanning = false;
        _scanStatus = 'Scan error: ${e.toString()}';
      });
    }
  }

  // ── Auto-detect new installs ──────────────────────────────
  void _listenForNewInstalls() {
    _scanner.startListeningForNewInstalls(
      onNewAppInstalled: (newApp) async {
        // New app detected — auto-scan it immediately
        _showNewAppAlert(newApp);

        if (_deviceProfile != null) {
          final score = await _ai.analyzeNewApp(
            app: newApp,
            deviceProfile: _deviceProfile!,
          );

          if (score.riskLevel == 'critical' || score.riskLevel == 'high') {
            _showThreatAlert(newApp.appName, score);
          }

          // Refresh dashboard
          await _performFullScan();
        }
      },
      onAppUninstalled: (packageName) {
        setState(() {
          _installedApps.removeWhere((a) => a.packageName == packageName);
        });
      },
    );
  }

  // ── Listen to background service events ──────────────────
  void _listenToBackgroundService() {
    FlutterBackgroundService().on('onNewAppDetected').listen((data) {
      if (data != null) {
        _performFullScan(); // Auto-rescan when background detects new app
      }
    });

    FlutterBackgroundService().on('onScanComplete').listen((data) {
      // Background periodic scan completed
      setState(() {}); // Refresh UI
    });
  }

  void _showNewAppAlert(AppInfoModel app) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('🔍 Scanning new app: ${app.appName}'),
        backgroundColor: const Color(0xFF0D1B2A),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  void _showThreatAlert(String appName, AppPrivacyScore score) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF080F1E),
        title: const Text('⚠️ High Risk App Detected',
            style: TextStyle(color: Color(0xFFFF2D5B))),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('App: $appName',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text('Privacy Score: ${score.score}/100',
                style: const TextStyle(color: Color(0xFFFF2D5B))),
            const SizedBox(height: 8),
            Text('AI Verdict: ${score.aiVerdict}',
                style: const TextStyle(color: Color(0xFF4a6b8a), fontSize: 13)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Dismiss', style: TextStyle(color: Color(0xFF4a6b8a))),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFF2D5B)),
            onPressed: () {
              Navigator.pop(ctx);
              // Navigate to threat details
            },
            child: const Text('View Details', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF030810),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildHeader(),
              const SizedBox(height: 24),
              if (_isScanning) _buildScanProgress(),
              if (!_isScanning && _scanResult != null) ...[
                _buildScoreCard(),
                const SizedBox(height: 16),
                _buildStatsRow(),
                const SizedBox(height: 16),
                _buildThreatList(),
                const SizedBox(height: 16),
                _buildTopRiskyApps(),
              ],
              if (!_isScanning && _isFirstScan) _buildFirstScanPrompt(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Row(
      children: [
        Container(
          width: 44, height: 44,
          decoration: BoxDecoration(
            color: const Color(0xFF0A1628),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFF00FF88).withOpacity(0.3)),
          ),
          child: const Icon(Icons.shield, color: Color(0xFF00FF88), size: 22),
        ),
        const SizedBox(width: 12),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('GuardianOS AI',
                style: TextStyle(
                    fontFamily: 'Orbitron',
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF00FF88))),
            Text(
              _deviceProfile != null
                  ? '${_deviceProfile!.brand} ${_deviceProfile!.model}'
                  : 'Detecting device...',
              style: const TextStyle(
                  fontFamily: 'Courier', fontSize: 11, color: Color(0xFF4a6b8a)),
            ),
          ],
        ),
        const Spacer(),
        GestureDetector(
          onTap: _performFullScan,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFF00FF88),
              borderRadius: BorderRadius.circular(6),
            ),
            child: const Text('RESCAN',
                style: TextStyle(
                    fontFamily: 'Orbitron',
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF030810))),
          ),
        ),
      ],
    );
  }

  Widget _buildScanProgress() {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: const Color(0xFF080F1E),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF00FF88).withOpacity(0.2)),
      ),
      child: Column(
        children: [
          const Text('🤖 AI SCANNING DEVICE',
              style: TextStyle(
                  fontFamily: 'Orbitron',
                  fontSize: 14,
                  color: Color(0xFF00FF88))),
          const SizedBox(height: 16),
          LinearProgressIndicator(
            value: _scanProgress / 100,
            backgroundColor: const Color(0xFF0A1628),
            valueColor: const AlwaysStoppedAnimation(Color(0xFF00FF88)),
          ),
          const SizedBox(height: 12),
          Text(_scanStatus,
              style: const TextStyle(
                  fontFamily: 'Courier',
                  fontSize: 12,
                  color: Color(0xFF4a6b8a))),
          if (_installedApps.isNotEmpty)
            Text('${_installedApps.length} apps found',
                style: const TextStyle(color: Color(0xFF00D4FF), fontSize: 12)),
        ],
      ),
    ).animate().fadeIn(duration: 400.ms);
  }

  Widget _buildScoreCard() {
    final score = _scanResult!.overallScore;
    final color = score >= 70
        ? const Color(0xFF00FF88)
        : score >= 40
            ? const Color(0xFFFFD60A)
            : const Color(0xFFFF2D5B);

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: const Color(0xFF080F1E),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withOpacity(0.3)),
      ),
      child: Row(
        children: [
          // Score ring
          SizedBox(
            width: 100, height: 100,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CircularProgressIndicator(
                  value: score / 100,
                  strokeWidth: 8,
                  backgroundColor: Colors.white10,
                  valueColor: AlwaysStoppedAnimation(color),
                ),
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text('$score',
                        style: TextStyle(
                            fontFamily: 'Orbitron',
                            fontSize: 26,
                            fontWeight: FontWeight.w900,
                            color: color)),
                    const Text('/100',
                        style: TextStyle(fontSize: 10, color: Color(0xFF4a6b8a))),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 20),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_scanResult!.riskLevel,
                    style: TextStyle(
                        fontFamily: 'Orbitron',
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: color)),
                const SizedBox(height: 6),
                Text(_scanResult!.aiSummary,
                    style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF4a6b8a),
                        height: 1.5),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis),
                const SizedBox(height: 8),
                Text(
                  'Scanned ${_scanResult!.totalAppsScanned} apps • ${_scanResult!.threats.length} threats',
                  style: const TextStyle(
                      fontFamily: 'Courier',
                      fontSize: 10,
                      color: Color(0xFF00D4FF)),
                ),
              ],
            ),
          ),
        ],
      ),
    ).animate().slideY(begin: 0.2, duration: 500.ms).fadeIn();
  }

  Widget _buildStatsRow() {
    return Row(
      children: [
        _statCard('Apps', '${_installedApps.length}', const Color(0xFF00D4FF)),
        const SizedBox(width: 10),
        _statCard('Threats', '${_scanResult!.threats.length}',
            const Color(0xFFFF2D5B)),
        const SizedBox(width: 10),
        _statCard('Critical', '${_scanResult!.criticalApps}',
            const Color(0xFFFF8C00)),
      ],
    );
  }

  Widget _statCard(String label, String value, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFF080F1E),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withOpacity(0.2)),
        ),
        child: Column(
          children: [
            Text(value,
                style: TextStyle(
                    fontFamily: 'Orbitron',
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    color: color)),
            const SizedBox(height: 4),
            Text(label,
                style: const TextStyle(
                    fontSize: 10,
                    color: Color(0xFF4a6b8a),
                    letterSpacing: 1)),
          ],
        ),
      ),
    );
  }

  Widget _buildThreatList() {
    final threats = _scanResult!.threats.take(3).toList();
    if (threats.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(bottom: 10),
          child: Text('⚠️ ACTIVE THREATS',
              style: TextStyle(
                  fontFamily: 'Orbitron',
                  fontSize: 11,
                  color: Color(0xFF4a6b8a),
                  letterSpacing: 2)),
        ),
        ...threats.map((t) => _threatItem(t)),
      ],
    );
  }

  Widget _threatItem(ThreatModel t) {
    final color = t.severity == ThreatSeverity.critical
        ? const Color(0xFFFF2D5B)
        : t.severity == ThreatSeverity.high
            ? const Color(0xFFFF8C00)
            : const Color(0xFFFFD60A);

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withOpacity(0.06),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withOpacity(0.2)),
      ),
      child: Row(
        children: [
          Text(t.emoji, style: const TextStyle(fontSize: 20)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${t.appName} — ${t.type.name}',
                    style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                        color: Colors.white)),
                const SizedBox(height: 3),
                Text(t.description,
                    style: const TextStyle(
                        fontSize: 11, color: Color(0xFF4a6b8a)),
                    maxLines: 2),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: color.withOpacity(0.15),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: color.withOpacity(0.4)),
            ),
            child: Text(t.severityLabel,
                style: TextStyle(
                    fontSize: 9,
                    fontFamily: 'Courier',
                    color: color,
                    fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    ).animate().slideX(begin: -0.1, duration: 400.ms).fadeIn();
  }

  Widget _buildTopRiskyApps() {
    final riskyApps = _scanResult!.appScores
        .where((a) => a.riskLevel == 'critical' || a.riskLevel == 'high')
        .take(5)
        .toList();

    if (riskyApps.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(bottom: 10),
          child: Text('📦 HIGH RISK APPS',
              style: TextStyle(
                  fontFamily: 'Orbitron',
                  fontSize: 11,
                  color: Color(0xFF4a6b8a),
                  letterSpacing: 2)),
        ),
        ...riskyApps.map((app) => _appScoreItem(app)),
      ],
    );
  }

  Widget _appScoreItem(AppPrivacyScore app) {
    final color = app.score >= 70
        ? const Color(0xFF00FF88)
        : app.score >= 40
            ? const Color(0xFFFFD60A)
            : const Color(0xFFFF2D5B);

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF0A1628),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFF00D4FF).withOpacity(0.08)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(app.appName,
                    style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                        color: Colors.white)),
                const SizedBox(height: 4),
                if (app.risks.isNotEmpty)
                  Text(app.risks.first,
                      style: const TextStyle(
                          fontSize: 11, color: Color(0xFF4a6b8a))),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('${app.score}/100',
                  style: TextStyle(
                      fontFamily: 'Orbitron',
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: color)),
              const SizedBox(height: 6),
              SizedBox(
                width: 80, height: 4,
                child: LinearProgressIndicator(
                  value: app.score / 100,
                  backgroundColor: Colors.white10,
                  valueColor: AlwaysStoppedAnimation(color),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFirstScanPrompt() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const SizedBox(height: 60),
          const Text('🛡️',
              style: TextStyle(fontSize: 64)),
          const SizedBox(height: 16),
          const Text('Initializing GuardianOS AI',
              style: TextStyle(
                  fontFamily: 'Orbitron',
                  fontSize: 14,
                  color: Color(0xFF00FF88))),
          const SizedBox(height: 8),
          const Text('Auto-scanning your device...',
              style: TextStyle(color: Color(0xFF4a6b8a), fontSize: 12)),
        ],
      ),
    );
  }
}
