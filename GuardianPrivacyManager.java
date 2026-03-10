/*
 * GuardianOS AI — AOSP Privacy Manager
 * File: frameworks/base/privacy/GuardianPrivacyManager.java
 *
 * This class is compiled INTO Android OS itself.
 * It runs as a System Service — starts before any app.
 * Intercepts ALL permission calls device-wide.
 *
 * OEM Integration: Add to frameworks/base/core/java/android/privacy/
 * Register in: frameworks/base/services/java/com/android/server/SystemServer.java
 */

package android.privacy;

import android.app.AppOpsManager;
import android.content.Context;
import android.content.pm.PackageManager;
import android.hardware.camera2.CameraManager;
import android.media.AudioManager;
import android.os.Binder;
import android.os.IBinder;
import android.os.UserHandle;
import android.util.ArrayMap;
import android.util.Log;
import android.util.Slog;

import com.android.internal.os.BackgroundThread;
import com.android.server.SystemService;
import com.android.server.pm.PackageManagerService;

import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;

/**
 * GuardianOS Privacy Manager — System Service
 *
 * Runs at the deepest level of Android OS.
 * Every permission request on the device goes through this.
 *
 * To register in SystemServer.java:
 *   mSystemServiceManager.startService(GuardianPrivacyManager.class);
 */
public class GuardianPrivacyManager extends SystemService {

    private static final String TAG = "GuardianOS";
    private static final String SERVICE_NAME = "guardian_privacy";

    private Context mContext;
    private ThreatDetectionEngine mEngine;
    private AppBehaviorTracker mTracker;
    private PrivacyDatabase mDatabase;
    private GuardianNotifier mNotifier;
    private ScheduledExecutorService mScheduler;

    private static GuardianPrivacyManager sInstance;

    public GuardianPrivacyManager(Context context) {
        super(context);
        this.mContext = context;
        sInstance = this;
    }

    public static GuardianPrivacyManager getInstance() {
        return sInstance;
    }

    public static boolean isInitialized() {
        return sInstance != null;
    }

    // ── Called when Android OS boots ──────────────────────────
    // Runs BEFORE any user app starts
    @Override
    public void onStart() {
        Slog.i(TAG, "╔══════════════════════════════════╗");
        Slog.i(TAG, "║  GuardianOS AI Engine Starting   ║");
        Slog.i(TAG, "╚══════════════════════════════════╝");

        // Initialize components
        mDatabase = new PrivacyDatabase(mContext);
        mEngine = new ThreatDetectionEngine(mContext, mDatabase);
        mTracker = new AppBehaviorTracker(mContext, mDatabase);
        mNotifier = new GuardianNotifier(mContext);

        // Register as binder service (accessible by system + GuardianOS app)
        publishBinderService(SERVICE_NAME, mBinderService);

        // Hook into camera manager
        _hookCameraManager();

        // Hook into audio manager
        _hookAudioManager();

        Slog.i(TAG, "GuardianOS AI Privacy Engine ACTIVE");
    }

    @Override
    public void onBootPhase(int phase) {
        if (phase == PHASE_SYSTEM_SERVICES_READY) {
            _startBehaviorMonitoring();
        }
        if (phase == PHASE_BOOT_COMPLETED) {
            _performBootScan();
        }
    }

    // ── Core: Called for EVERY permission request on device ──
    /**
     * This is the heart of GuardianOS.
     * Called every time ANY app requests ANY permission.
     * Returns whether to ALLOW, WARN, or BLOCK the request.
     */
    public PrivacyVerdict checkPermissionRequest(
            String packageName,
            String permission,
            int uid,
            boolean isBackground) {

        try {
            // Get this app's behavior history
            AppBehaviorProfile profile = mTracker.getProfile(packageName);

            // Run AI threat analysis
            PrivacyVerdict verdict = mEngine.evaluate(
                profile, permission, isBackground
            );

            // Log for dashboard
            mDatabase.logPermissionAccess(
                packageName, permission, isBackground,
                verdict.action.name()
            );

            // Alert user if suspicious
            if (verdict.action == PrivacyAction.BLOCK ||
                verdict.action == PrivacyAction.WARN) {
                mNotifier.sendThreatAlert(
                    packageName, permission, verdict, isBackground
                );
            }

            return verdict;

        } catch (Exception e) {
            Slog.e(TAG, "Permission check error for " + packageName, e);
            return PrivacyVerdict.ALLOW; // Fail safe — allow if error
        }
    }

    // ── Camera access interception ────────────────────────────
    public void onCameraAccess(String packageName, boolean isOpen) {
        try {
            AppBehaviorProfile profile = mTracker.getProfile(packageName);

            if (isOpen) {
                profile.incrementCameraAccess();
                boolean isBackground = !_isAppInForeground(packageName);

                if (isBackground) {
                    // CRITICAL: App opened camera while running in background
                    Slog.w(TAG, "BACKGROUND CAMERA ACCESS: " + packageName);

                    PrivacyVerdict verdict = new PrivacyVerdict(
                        PrivacyAction.BLOCK,
                        ThreatSeverity.CRITICAL,
                        "Background camera access blocked",
                        0.95f
                    );

                    mNotifier.sendThreatAlert(
                        packageName, "CAMERA", verdict, true
                    );

                    // Block access at OS level
                    _blockCameraAccess(packageName);
                }
            }
        } catch (Exception e) {
            Slog.e(TAG, "Camera hook error", e);
        }
    }

    // ── Microphone access interception ────────────────────────
    public void onMicrophoneAccess(String packageName, boolean isRecording) {
        try {
            AppBehaviorProfile profile = mTracker.getProfile(packageName);

            if (isRecording) {
                profile.incrementMicAccess();
                boolean isBackground = !_isAppInForeground(packageName);

                if (isBackground) {
                    Slog.w(TAG, "BACKGROUND MIC ACCESS: " + packageName);

                    PrivacyVerdict verdict = new PrivacyVerdict(
                        PrivacyAction.BLOCK,
                        ThreatSeverity.CRITICAL,
                        "Background microphone recording blocked",
                        0.97f
                    );

                    mNotifier.sendThreatAlert(
                        packageName, "MICROPHONE", verdict, true
                    );

                    _blockMicrophoneAccess(packageName);
                }
            }
        } catch (Exception e) {
            Slog.e(TAG, "Mic hook error", e);
        }
    }

    // ── Clipboard access interception ─────────────────────────
    public void onClipboardAccess(String packageName, int userId) {
        try {
            AppBehaviorProfile profile = mTracker.getProfile(packageName);
            profile.incrementClipboardAccess();

            // Flag if reading clipboard too frequently
            if (profile.getClipboardAccessRate() > 5.0f) {
                Slog.w(TAG, "CLIPBOARD HARVESTING: " + packageName +
                    " (" + profile.getClipboardAccessCount() + " reads)");

                mNotifier.sendThreatAlert(
                    packageName, "CLIPBOARD",
                    new PrivacyVerdict(
                        PrivacyAction.WARN,
                        ThreatSeverity.HIGH,
                        "Excessive clipboard access detected",
                        0.88f
                    ), false
                );
            }
        } catch (Exception e) {
            Slog.e(TAG, "Clipboard hook error", e);
        }
    }

    // ── Network activity monitoring ───────────────────────────
    public void onNetworkActivity(String packageName, long bytesSent,
                                   String remoteIp) {
        try {
            AppBehaviorProfile profile = mTracker.getProfile(packageName);
            profile.addNetworkActivity(bytesSent, remoteIp);

            // Large data exfiltration detection
            if (profile.getDataSentLastHourMB() > 50) {
                Slog.w(TAG, "DATA EXFILTRATION: " + packageName +
                    " sent " + profile.getDataSentLastHourMB() + "MB");

                mNotifier.sendThreatAlert(
                    packageName, "NETWORK",
                    new PrivacyVerdict(
                        PrivacyAction.BLOCK,
                        ThreatSeverity.CRITICAL,
                        "Abnormal data exfiltration detected: " +
                            (int)profile.getDataSentLastHourMB() + "MB sent",
                        0.92f
                    ), false
                );
            }
        } catch (Exception e) {
            Slog.e(TAG, "Network monitor error", e);
        }
    }

    // ── Internal methods ──────────────────────────────────────

    private void _hookCameraManager() {
        try {
            CameraManager cm = (CameraManager)
                mContext.getSystemService(Context.CAMERA_SERVICE);
            cm.registerAvailabilityCallback(new CameraManager.AvailabilityCallback() {
                @Override
                public void onCameraUnavailable(String cameraId) {
                    // Camera opened by some app — find which one
                    String pkg = _findCameraUser();
                    if (pkg != null) onCameraAccess(pkg, true);
                }
                @Override
                public void onCameraAvailable(String cameraId) {
                    // Camera closed
                }
            }, BackgroundThread.getHandler());
            Slog.i(TAG, "Camera manager hooked");
        } catch (Exception e) {
            Slog.e(TAG, "Failed to hook camera manager", e);
        }
    }

    private void _hookAudioManager() {
        try {
            AudioManager am = (AudioManager)
                mContext.getSystemService(Context.AUDIO_SERVICE);
            am.registerAudioRecordingCallback(
                new AudioManager.AudioRecordingCallback() {
                    @Override
                    public void onRecordingConfigChanged(
                            java.util.List<AudioRecordingConfiguration> configs) {
                        for (AudioRecordingConfiguration config : configs) {
                            String pkg = config.getClientPackageName();
                            onMicrophoneAccess(pkg, true);
                        }
                        if (configs.isEmpty()) {
                            // Recording stopped
                        }
                    }
                }, BackgroundThread.getHandler()
            );
            Slog.i(TAG, "Audio manager hooked");
        } catch (Exception e) {
            Slog.e(TAG, "Failed to hook audio manager", e);
        }
    }

    private void _startBehaviorMonitoring() {
        mScheduler = Executors.newScheduledThreadPool(2);

        // Analyze behavior patterns every 5 minutes
        mScheduler.scheduleAtFixedRate(() -> {
            try {
                mTracker.analyzeAllProfiles();
            } catch (Exception e) {
                Slog.e(TAG, "Behavior analysis error", e);
            }
        }, 5, 5, TimeUnit.MINUTES);

        // Sync threats to GuardianOS app every 30 seconds
        mScheduler.scheduleAtFixedRate(() -> {
            mDatabase.flushThreatBuffer();
        }, 30, 30, TimeUnit.SECONDS);
    }

    private void _performBootScan() {
        BackgroundThread.getHandler().post(() -> {
            Slog.i(TAG, "Performing post-boot app scan...");
            PackageManager pm = mContext.getPackageManager();
            // Scan all installed apps at boot
            mEngine.performBootScan(pm);
        });
    }

    private boolean _isAppInForeground(String packageName) {
        // Check ActivityManager for foreground app
        android.app.ActivityManager am = (android.app.ActivityManager)
            mContext.getSystemService(Context.ACTIVITY_SERVICE);
        java.util.List<android.app.ActivityManager.RunningAppProcessInfo> procs =
            am.getRunningAppProcesses();
        if (procs == null) return false;
        for (android.app.ActivityManager.RunningAppProcessInfo proc : procs) {
            if (proc.importance ==
                    android.app.ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND
                && proc.processName.equals(packageName)) {
                return true;
            }
        }
        return false;
    }

    private void _blockCameraAccess(String packageName) {
        try {
            AppOpsManager appOps = (AppOpsManager)
                mContext.getSystemService(Context.APP_OPS_SERVICE);
            int uid = mContext.getPackageManager()
                .getApplicationInfo(packageName, 0).uid;
            appOps.setMode(AppOpsManager.OPSTR_CAMERA, uid, packageName,
                AppOpsManager.MODE_IGNORED);
        } catch (Exception e) {
            Slog.e(TAG, "Failed to block camera for " + packageName, e);
        }
    }

    private void _blockMicrophoneAccess(String packageName) {
        try {
            AppOpsManager appOps = (AppOpsManager)
                mContext.getSystemService(Context.APP_OPS_SERVICE);
            int uid = mContext.getPackageManager()
                .getApplicationInfo(packageName, 0).uid;
            appOps.setMode(AppOpsManager.OPSTR_RECORD_AUDIO, uid,
                packageName, AppOpsManager.MODE_IGNORED);
        } catch (Exception e) {
            Slog.e(TAG, "Failed to block mic for " + packageName, e);
        }
    }

    private String _findCameraUser() {
        try {
            AppOpsManager appOps = (AppOpsManager)
                mContext.getSystemService(Context.APP_OPS_SERVICE);
            java.util.List<AppOpsManager.PackageOps> ops =
                appOps.getPackagesForOps(
                    new String[]{ AppOpsManager.OPSTR_CAMERA }
                );
            for (AppOpsManager.PackageOps pkg : ops) {
                for (AppOpsManager.OpEntry op : pkg.getOps()) {
                    if (op.isRunning()) return pkg.getPackageName();
                }
            }
        } catch (Exception ignored) {}
        return null;
    }

    // ── Binder service exposed to GuardianOS app ──────────────
    private final IGuardianPrivacyService.Stub mBinderService =
        new IGuardianPrivacyService.Stub() {

        @Override
        public int getOverallPrivacyScore() {
            return mDatabase.calculateOverallScore();
        }

        @Override
        public java.util.List<ThreatRecord> getActiveThreats() {
            return mDatabase.getActiveThreats();
        }

        @Override
        public AppPrivacyRecord getAppRecord(String packageName) {
            return mDatabase.getAppRecord(packageName);
        }

        @Override
        public void blockApp(String packageName) {
            _blockCameraAccess(packageName);
            _blockMicrophoneAccess(packageName);
        }

        @Override
        public boolean isMonitoring() {
            return true;
        }
    };
}
