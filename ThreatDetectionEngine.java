/*
 * GuardianOS AI — On-Device Threat Detection Engine
 * File: frameworks/base/privacy/ThreatDetectionEngine.java
 *
 * This AI engine runs INSIDE Android OS.
 * Uses TensorFlow Lite model baked into the ROM.
 * Works 100% offline — no internet needed.
 * Every Android device with this ROM has AI threat detection built-in.
 */

package android.privacy;

import android.content.Context;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.util.Log;

import org.tensorflow.lite.Interpreter;

import java.io.FileInputStream;
import java.nio.MappedByteBuffer;
import java.nio.channels.FileChannel;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * On-device AI threat detection.
 * Uses LSTM model compiled into ROM for zero-latency analysis.
 * Falls back to rule engine if model unavailable.
 */
public class ThreatDetectionEngine {

    private static final String TAG = "GuardianOS-AI";
    private static final String MODEL_PATH = "/system/etc/guardian/threat_model.tflite";

    // Feature vector size — must match Python training
    private static final int FEATURE_SIZE = 18;

    private Interpreter mTFLiteInterpreter;
    private final RuleEngine mRuleEngine;
    private final PrivacyDatabase mDatabase;
    private final Context mContext;

    // Known malicious package patterns
    private static final String[] KNOWN_MALICIOUS_PATTERNS = {
        "com.spy.", "com.stalker.", "com.monitor.", "com.tracker.",
        "com.keylogger.", "com.rat.", "com.backdoor.",
    };

    // Known high-risk SDKs embedded in apps
    private static final Map<String, Integer> SDK_RISK_MAP = new HashMap<String, Integer>() {{
        put("com.applovin",     -10);  // Aggressive ad SDK
        put("com.mopub",        -8);
        put("com.facebook.ads", -12);
        put("com.flurry",       -10);
        put("com.adjust",       -8);
        put("io.branch",        -5);
        put("com.chartboost",   -8);
    }};

    public ThreatDetectionEngine(Context context, PrivacyDatabase database) {
        this.mContext = context;
        this.mDatabase = database;
        this.mRuleEngine = new RuleEngine();
        _loadTFLiteModel();
    }

    // ── Load TFLite model from ROM ────────────────────────────
    private void _loadTFLiteModel() {
        try {
            MappedByteBuffer modelBuffer = _loadModelFile();
            Interpreter.Options options = new Interpreter.Options();
            options.setNumThreads(2);
            options.setUseNNAPI(true); // Use hardware AI accelerator if available
            mTFLiteInterpreter = new Interpreter(modelBuffer, options);
            Log.i(TAG, "TFLite threat model loaded successfully");
        } catch (Exception e) {
            Log.w(TAG, "TFLite model not found, using rule engine only: " + e.getMessage());
            mTFLiteInterpreter = null;
        }
    }

    private MappedByteBuffer _loadModelFile() throws Exception {
        FileInputStream fis = new FileInputStream(MODEL_PATH);
        FileChannel channel = fis.getChannel();
        return channel.map(FileChannel.MapMode.READ_ONLY, 0, channel.size());
    }

    // ── Main evaluation — called for every permission request ─
    public PrivacyVerdict evaluate(
            AppBehaviorProfile profile,
            String permission,
            boolean isBackground) {

        // Step 1: Instant rule check (fast path)
        PrivacyVerdict ruleVerdict = mRuleEngine.check(
            profile, permission, isBackground
        );

        if (ruleVerdict.action == PrivacyAction.BLOCK) {
            // Rule engine is certain — block immediately
            return ruleVerdict;
        }

        // Step 2: ML model (if loaded)
        if (mTFLiteInterpreter != null) {
            float threatScore = _runMLInference(profile, permission, isBackground);

            if (threatScore > 0.85f) {
                return new PrivacyVerdict(
                    PrivacyAction.BLOCK,
                    ThreatSeverity.CRITICAL,
                    "AI detected high-confidence threat pattern",
                    threatScore
                );
            } else if (threatScore > 0.60f) {
                return new PrivacyVerdict(
                    PrivacyAction.WARN,
                    ThreatSeverity.HIGH,
                    "AI detected suspicious behavior pattern",
                    threatScore
                );
            }
        }

        return ruleVerdict; // Default to rule engine result
    }

    // ── TFLite inference ──────────────────────────────────────
    private float _runMLInference(
            AppBehaviorProfile profile,
            String permission,
            boolean isBackground) {

        try {
            float[] features = _extractFeatures(profile, permission, isBackground);
            // Shape: [1, 1, FEATURE_SIZE] — batch=1, timestep=1
            float[][][] input = new float[1][1][FEATURE_SIZE];
            for (int i = 0; i < FEATURE_SIZE; i++) {
                input[0][0][i] = features[i];
            }

            float[][] output = new float[1][1];
            mTFLiteInterpreter.run(input, output);
            return output[0][0];

        } catch (Exception e) {
            Log.e(TAG, "TFLite inference error", e);
            return 0.0f;
        }
    }

    // ── Feature extraction from real app behavior ─────────────
    private float[] _extractFeatures(
            AppBehaviorProfile p,
            String permission,
            boolean isBackground) {

        return new float[]{
            norm(p.getCameraAccessRatePerHour(), 10f),
            norm(p.getMicAccessRatePerHour(), 10f),
            norm(p.getClipboardReadRatePerHour(), 20f),
            norm(p.getLocationRequestRatePerHour(), 30f),
            norm(p.getDataSentLastHourMB(), 100f),
            norm(p.getUniqueRemoteIpCount(), 20f),
            norm(p.getBackgroundWakeCount(), 50f),
            norm(p.getPermissionRequestCount(), 30f),
            p.hasContactsAccess() ? 1f : 0f,
            p.hasSmsAccess() ? 1f : 0f,
            isBackground ? 1f : 0f,
            permission.contains("CAMERA") ? 1f : 0f,
            permission.contains("RECORD_AUDIO") ? 1f : 0f,
            permission.contains("LOCATION") ? 1f : 0f,
            permission.contains("CLIPBOARD") ? 1f : 0f,
            _isNightTime() ? 1f : 0f,          // Suspicious if active at night
            p.isRecentlyInstalled() ? 1f : 0f,  // New apps are more suspicious
            norm(p.getCombinedThreatScore(), 1f),
        };
    }

    private float norm(float value, float max) {
        return Math.min(1.0f, value / max);
    }

    private boolean _isNightTime() {
        int hour = java.util.Calendar.getInstance()
            .get(java.util.Calendar.HOUR_OF_DAY);
        return hour >= 23 || hour <= 5;
    }

    // ── Privacy Score Calculator ──────────────────────────────
    public int calculatePrivacyScore(String packageName) {
        try {
            PackageInfo info = mContext.getPackageManager()
                .getPackageInfo(packageName, PackageManager.GET_PERMISSIONS);

            int score = 100;
            String[] permissions = info.requestedPermissions;

            if (permissions == null) return score;

            for (String perm : permissions) {
                if (perm.contains("CAMERA"))        score -= 5;
                if (perm.contains("RECORD_AUDIO"))  score -= 5;
                if (perm.contains("FINE_LOCATION")) score -= 8;
                if (perm.contains("READ_CONTACTS")) score -= 6;
                if (perm.contains("READ_SMS"))      score -= 12;
                if (perm.contains("CALL_LOG"))      score -= 10;
                if (perm.contains("CLIPBOARD"))     score -= 8;
                if (perm.contains("PROCESS_OUTGOING_CALLS")) score -= 15;
                if (perm.contains("SYSTEM_ALERT_WINDOW"))    score -= 5;
                if (perm.contains("BIND_ACCESSIBILITY"))     score -= 10;
            }

            // Extra penalty for known malicious packages
            for (String pattern : KNOWN_MALICIOUS_PATTERNS) {
                if (packageName.startsWith(pattern)) {
                    score -= 40;
                    break;
                }
            }

            return Math.max(0, Math.min(100, score));

        } catch (PackageManager.NameNotFoundException e) {
            return 50; // Unknown app
        }
    }

    // ── Boot scan: Scan all apps when ROM first boots ─────────
    public void performBootScan(PackageManager pm) {
        try {
            List<PackageInfo> packages = pm.getInstalledPackages(
                PackageManager.GET_PERMISSIONS
            );

            List<ThreatRecord> bootThreats = new ArrayList<>();

            for (PackageInfo pkg : packages) {
                if (pkg.applicationInfo == null) continue;

                // Check for known malicious patterns
                for (String pattern : KNOWN_MALICIOUS_PATTERNS) {
                    if (pkg.packageName.startsWith(pattern)) {
                        ThreatRecord threat = new ThreatRecord();
                        threat.packageName = pkg.packageName;
                        threat.threatType = "SPYWARE";
                        threat.severity = ThreatSeverity.CRITICAL;
                        threat.description = "Known malicious package pattern: "
                            + pkg.packageName;
                        bootThreats.add(threat);
                        break;
                    }
                }

                // Calculate and store privacy score
                int score = calculatePrivacyScore(pkg.packageName);
                mDatabase.updateAppScore(pkg.packageName, score);
            }

            if (!bootThreats.isEmpty()) {
                mDatabase.saveBootThreats(bootThreats);
                Log.w(TAG, "Boot scan found " + bootThreats.size() + " threats");
            }

            Log.i(TAG, "Boot scan complete: " + packages.size() + " apps analyzed");

        } catch (Exception e) {
            Log.e(TAG, "Boot scan error", e);
        }
    }
}

// ══ Rule Engine — Deterministic Fast-Path ══════════════════════
class RuleEngine {

    public PrivacyVerdict check(
            AppBehaviorProfile profile,
            String permission,
            boolean isBackground) {

        // Rule 1: Background camera access = ALWAYS block
        if (isBackground && permission.contains("CAMERA")) {
            return new PrivacyVerdict(
                PrivacyAction.BLOCK,
                ThreatSeverity.CRITICAL,
                "Camera access blocked: app running in background",
                0.99f
            );
        }

        // Rule 2: Background mic access = ALWAYS block
        if (isBackground && permission.contains("RECORD_AUDIO")) {
            return new PrivacyVerdict(
                PrivacyAction.BLOCK,
                ThreatSeverity.CRITICAL,
                "Microphone access blocked: app running in background",
                0.99f
            );
        }

        // Rule 3: Clipboard harvesting
        if (permission.contains("CLIPBOARD") &&
                profile.getClipboardReadRatePerHour() > 10) {
            return new PrivacyVerdict(
                PrivacyAction.WARN,
                ThreatSeverity.HIGH,
                "Excessive clipboard access: possible password harvesting",
                0.88f
            );
        }

        // Rule 4: Mass data exfiltration
        if (profile.getDataSentLastHourMB() > 100) {
            return new PrivacyVerdict(
                PrivacyAction.BLOCK,
                ThreatSeverity.CRITICAL,
                "Data exfiltration blocked: " +
                    (int)profile.getDataSentLastHourMB() + "MB sent in 1 hour",
                0.95f
            );
        }

        // Rule 5: Background location tracking
        if (isBackground && permission.contains("FINE_LOCATION") &&
                profile.getLocationRequestRatePerHour() > 20) {
            return new PrivacyVerdict(
                PrivacyAction.WARN,
                ThreatSeverity.HIGH,
                "Excessive background location tracking detected",
                0.85f
            );
        }

        // Rule 6: SMS + contacts + background = stalkerware pattern
        if (profile.hasSmsAccess() && profile.hasContactsAccess() && isBackground) {
            return new PrivacyVerdict(
                PrivacyAction.WARN,
                ThreatSeverity.HIGH,
                "Possible stalkerware: background SMS + contacts access",
                0.82f
            );
        }

        // Default: Allow
        return new PrivacyVerdict(PrivacyAction.ALLOW, ThreatSeverity.LOW,
            "No threat detected", 0.05f);
    }
}

// ══ Data Classes ═══════════════════════════════════════════════

enum PrivacyAction { ALLOW, WARN, BLOCK }
enum ThreatSeverity { LOW, MEDIUM, HIGH, CRITICAL }

class PrivacyVerdict {
    public final PrivacyAction action;
    public final ThreatSeverity severity;
    public final String reason;
    public final float confidence;

    public static final PrivacyVerdict ALLOW =
        new PrivacyVerdict(PrivacyAction.ALLOW, ThreatSeverity.LOW, "", 0f);

    public PrivacyVerdict(PrivacyAction action, ThreatSeverity severity,
                          String reason, float confidence) {
        this.action = action;
        this.severity = severity;
        this.reason = reason;
        this.confidence = confidence;
    }
}
