# GuardianOS AI — Complete Build Guide

## What Was Built

### 1. Flutter App (`flutter_app/`)
Auto-reads device — **zero user input required.**

| File | What It Does |
|------|-------------|
| `lib/main.dart` | App entry point, background service init |
| `lib/services/app_scanner_service.dart` | Auto-reads ALL installed apps from Android OS |
| `lib/services/ai_analysis_service.dart` | Sends real data to Claude AI backend |
| `lib/services/background_monitor_service.dart` | Runs 24/7, even when app is closed |
| `lib/screens/home_screen.dart` | Dashboard showing real AI results |
| `lib/models/app_info_model.dart` | Data models for apps, threats, scores |
| `android/.../MainActivity.java` | Native Android code — reads apps, permissions, sensors |
| `android/.../AppInstallReceiver.java` | Auto-detects new app installs |
| `android/.../BootReceiver.java` | Auto-starts on phone boot |
| `android/AndroidManifest.xml` | All required permissions |

### 2. Backend (`backend/`)
Node.js + Claude AI — processes real device data.

| File | What It Does |
|------|-------------|
| `src/controllers/scanController.js` | Receives real apps → sends to Claude AI → returns analysis |

### 3. AOSP System App (`aosp_system/`)
ROM-level integration — iPhone-level privacy.

| File | What It Does |
|------|-------------|
| `GuardianPrivacyManager.java` | System service — runs before any app |
| `ThreatDetectionEngine.java` | On-device AI with TFLite model |
| `AppBehaviorTracker.java` | Tracks every app's behavior in real-time |
| `OEM_INTEGRATION_GUIDE.java` | Step-by-step OEM ROM integration |

---

## How Auto-Detection Works

```
Phone boots
     ↓
BootReceiver fires → GuardianMonitorService starts
     ↓
AppScannerService reads ALL installed apps (device_apps package)
     ↓
Sends to Node.js backend → Claude AI analyzes
     ↓
Results shown in Flutter UI — no user input ever needed

User installs new app
     ↓
AppInstallReceiver fires IMMEDIATELY (Android broadcast)
     ↓
New app auto-scanned by Claude AI within seconds
     ↓
If risky → push notification + threat alert shown
```

---

## Setup Instructions

### 1. Flutter App

```bash
cd flutter_app
flutter pub get

# Enable required Android permissions at runtime
# Add google-services.json from Firebase Console
flutter run
```

### 2. Backend

```bash
cd backend
npm install
cp .env.example .env
# Add ANTHROPIC_API_KEY to .env
npm run dev
```

### 3. AOSP Integration (OEM)

```bash
# Copy files to AOSP source
cp aosp_system/java/com/guardianOS/engine/*.java \
   $AOSP_ROOT/frameworks/base/privacy/

# Follow OEM_INTEGRATION_GUIDE.java for SystemServer registration
# Build AOSP
make -j$(nproc) guardian-privacy-engine
```

---

## Required Permissions

The app requests these on first launch:

| Permission | Why Needed |
|-----------|-----------|
| `QUERY_ALL_PACKAGES` | Read all installed apps |
| `PACKAGE_USAGE_STATS` | See app usage & network data |
| `FOREGROUND_SERVICE` | Background monitoring |
| `RECEIVE_BOOT_COMPLETED` | Auto-start on boot |
| `POST_NOTIFICATIONS` | Threat alerts |

---

## Architecture Flow

```
Android Device
├── AppInstallReceiver (listens for new installs)
├── BootReceiver (starts on boot)
├── BackgroundMonitorService (runs 24/7)
│   ├── Reads apps every 30 min
│   ├── Checks camera/mic every 10 sec
│   └── Detects new installs every 5 min
└── Flutter UI
    └── HomeScreen auto-scans on launch
         ↓
    AppScannerService
    ├── getAllInstalledApps() → device_apps package
    ├── getDeviceProfile() → device_info_plus
    └── getNetworkStats() → native platform channel
         ↓
    AIAnalysisService → POST /api/v1/scan/full
         ↓
    Node.js Backend → Anthropic Claude API
         ↓
    Returns: scores, threats, report for REAL apps
```
