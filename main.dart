import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:get_it/get_it.dart';

import 'services/app_scanner_service.dart';
import 'services/background_monitor_service.dart';
import 'services/ai_analysis_service.dart';
import 'services/threat_database_service.dart';
import 'services/notification_service.dart';
import 'services/auth_service.dart';
import 'screens/splash_screen.dart';
import 'utils/app_theme.dart';

final GetIt locator = GetIt.instance;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Lock to portrait
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  // Status bar styling
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Color(0xFF050A0F),
  ));

  // Firebase init
  await Firebase.initializeApp();

  // Register services with dependency injection
  _registerServices();

  // Init notification service
  await locator<NotificationService>().initialize();

  // Start background monitoring service
  await BackgroundMonitorService.initialize();

  runApp(const GuardianOSApp());
}

void _registerServices() {
  locator.registerLazySingleton(() => AppScannerService());
  locator.registerLazySingleton(() => AIAnalysisService());
  locator.registerLazySingleton(() => ThreatDatabaseService());
  locator.registerLazySingleton(() => NotificationService());
  locator.registerLazySingleton(() => AuthService());
}

class GuardianOSApp extends StatelessWidget {
  const GuardianOSApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'GuardianOS AI',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.darkTheme,
      home: const SplashScreen(),
    );
  }
}
