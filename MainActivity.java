package com.guardianOS.ai;

import android.app.Activity;
import android.app.AppOpsManager;
import android.app.usage.NetworkStats;
import android.app.usage.NetworkStatsManager;
import android.app.usage.UsageStats;
import android.app.usage.UsageStatsManager;
import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.hardware.camera2.CameraManager;
import android.media.AudioManager;
import android.media.AudioRecordingConfiguration;
import android.net.ConnectivityManager;
import android.os.Build;
import android.os.Process;
import androidx.annotation.NonNull;

import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.EventChannel;
import io.flutter.plugin.common.MethodChannel;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.File;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;

public class MainActivity extends FlutterActivity {

    private static final String SCANNER_CHANNEL = "com.guardianOS.ai/scanner";
    private static final String EVENT_CHANNEL    = "com.guardianOS.ai/app_events";

    private AppInstallReceiver mInstallReceiver;
    private CameraAccessMonitor mCameraMonitor;

    @Override
    public void configureFlutterEngine(@NonNull FlutterEngine flutterEngine) {
        super.configureFlutterEngine(flutterEngine);

        // ── Method Channel: Direct calls from Flutter ──────────
        new MethodChannel(
            flutterEngine.getDartExecutor().getBinaryMessenger(),
            SCANNER_CHANNEL
        ).setMethodCallHandler((call, result) -> {
            switch (call.method) {

                case "getAllInstalledApps":
                    result.success(getAllInstalledApps());
                    break;

                case "getAppPermissions":
                    String pkg = call.argument("packageName");
                    result.success(getAppPermissions(pkg));
                    break;

                case "getCurrentSensorAccess":
                    result.success(getCurrentSensorAccess());
                    break;

                case "getNetworkStats":
                    result.success(getNetworkStats());
                    break;

                case "isDeviceRooted":
                    result.success(isDeviceRooted());
                    break;

                case "blockAppPermission":
                    String blockPkg = call.argument("package");
                    String permission = call.argument("permission");
                    result.success(blockPermission(blockPkg, permission));
                    break;

                default:
                    result.notImplemented();
            }
        });

        // ── Event Channel: App install/uninstall broadcasts ────
        new EventChannel(
            flutterEngine.getDartExecutor().getBinaryMessenger(),
            EVENT_CHANNEL
        ).setStreamHandler(new EventChannel.StreamHandler() {
            @Override
            public void onListen(Object args, EventChannel.EventSink events) {
                mInstallReceiver = new AppInstallReceiver(events);
                mInstallReceiver.register(getContext());
            }

            @Override
            public void onCancel(Object args) {
                if (mInstallReceiver != null) {
                    mInstallReceiver.unregister(getContext());
                }
            }
        });

        // Start camera access monitoring
        mCameraMonitor = new CameraAccessMonitor(getContext());
        mCameraMonitor.startMonitoring();
    }

    // ── Read ALL installed apps directly from Android ───────────
    private String getAllInstalledApps() {
        try {
            PackageManager pm = getPackageManager();
            List<PackageInfo> packages = pm.getInstalledPackages(
                PackageManager.GET_PERMISSIONS
            );

            JSONArray result = new JSONArray();

            for (PackageInfo pkg : packages) {
                ApplicationInfo appInfo = pkg.applicationInfo;

                // Skip system apps
                if ((appInfo.flags & ApplicationInfo.FLAG_SYSTEM) != 0) continue;

                JSONObject app = new JSONObject();
                app.put("appName", pm.getApplicationLabel(appInfo).toString());
                app.put("packageName", pkg.packageName);
                app.put("versionName", pkg.versionName != null ? pkg.versionName : "1.0");
                app.put("installDate", pkg.firstInstallTime);
                app.put("lastUpdated", pkg.lastUpdateTime);
                app.put("isSystemApp", false);

                // Get permissions
                JSONArray perms = new JSONArray();
                if (pkg.requestedPermissions != null) {
                    for (String perm : pkg.requestedPermissions) {
                        perms.put(perm);
                    }
                }
                app.put("permissions", perms);

                result.put(app);
            }

            return result.toString();

        } catch (Exception e) {
            return "[]";
        }
    }

    // ── Get permissions for specific app ────────────────────────
    private List<String> getAppPermissions(String packageName) {
        List<String> perms = new ArrayList<>();
        try {
            PackageInfo info = getPackageManager().getPackageInfo(
                packageName, PackageManager.GET_PERMISSIONS
            );
            if (info.requestedPermissions != null) {
                for (String perm : info.requestedPermissions) {
                    perms.add(perm);
                }
            }
        } catch (PackageManager.NameNotFoundException ignored) {}
        return perms;
    }

    // ── Check which app is using camera/mic RIGHT NOW ────────────
    private Map<String, Object> getCurrentSensorAccess() {
        Map<String, Object> result = new java.util.HashMap<>();

        // Camera access via AppOps
        AppOpsManager appOps = (AppOpsManager)
            getSystemService(Context.APP_OPS_SERVICE);

        String cameraApp = null;
        String micApp = null;
        boolean isCameraActive = false;
        boolean isMicActive = false;

        try {
            PackageManager pm = getPackageManager();
            List<PackageInfo> packages = pm.getInstalledPackages(0);

            for (PackageInfo pkg : packages) {
                int uid = pkg.applicationInfo.uid;

                // Check camera usage
                int camMode = appOps.checkOpNoThrow(
                    AppOpsManager.OPSTR_CAMERA, uid, pkg.packageName
                );
                if (camMode == AppOpsManager.MODE_ALLOWED) {
                    // Check if actually running now
                    int runningMode = appOps.unsafeCheckOpRawNoThrow(
                        AppOpsManager.OPSTR_CAMERA, uid, pkg.packageName
                    );
                    if (runningMode == AppOpsManager.MODE_ALLOWED) {
                        cameraApp = pm.getApplicationLabel(
                            pkg.applicationInfo).toString();
                        isCameraActive = true;
                    }
                }

                // Check microphone usage
                int micMode = appOps.checkOpNoThrow(
                    AppOpsManager.OPSTR_RECORD_AUDIO, uid, pkg.packageName
                );
                if (micMode == AppOpsManager.MODE_ALLOWED && !isMicActive) {
                    micApp = pm.getApplicationLabel(
                        pkg.applicationInfo).toString();
                    isMicActive = true;
                }
            }
        } catch (Exception ignored) {}

        result.put("isCameraActive", isCameraActive);
        result.put("isMicActive", isMicActive);
        result.put("cameraPackage", cameraApp != null ? cameraApp : "");
        result.put("micPackage", micApp != null ? micApp : "");

        return result;
    }

    // ── Get network data usage per app ──────────────────────────
    private String getNetworkStats() {
        try {
            JSONObject result = new JSONObject();

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                NetworkStatsManager nsm = (NetworkStatsManager)
                    getSystemService(Context.NETWORK_STATS_SERVICE);

                PackageManager pm = getPackageManager();
                List<PackageInfo> packages = pm.getInstalledPackages(0);

                long endTime = System.currentTimeMillis();
                long startTime = endTime - (7L * 24 * 60 * 60 * 1000); // 7 days

                for (PackageInfo pkg : packages) {
                    try {
                        int uid = pkg.applicationInfo.uid;
                        NetworkStats.Bucket bucket = new NetworkStats.Bucket();

                        // Mobile data
                        NetworkStats stats = nsm.queryDetailsForUid(
                            ConnectivityManager.TYPE_MOBILE,
                            null, startTime, endTime, uid
                        );

                        long totalTx = 0, totalRx = 0;
                        while (stats.hasNextBucket()) {
                            stats.getNextBucket(bucket);
                            totalTx += bucket.getTxBytes();
                            totalRx += bucket.getRxBytes();
                        }

                        if (totalTx + totalRx > 0) {
                            JSONObject appStats = new JSONObject();
                            appStats.put("txBytes", totalTx);
                            appStats.put("rxBytes", totalRx);
                            result.put(pkg.packageName, appStats);
                        }
                    } catch (Exception ignored) {}
                }
            }

            return result.toString();
        } catch (Exception e) {
            return "{}";
        }
    }

    // ── Check if device is rooted ────────────────────────────────
    private boolean isDeviceRooted() {
        String[] rootPaths = {
            "/system/app/Superuser.apk",
            "/sbin/su", "/system/bin/su",
            "/system/xbin/su", "/data/local/xbin/su",
            "/data/local/bin/su", "/system/sd/xbin/su",
            "/system/bin/failsafe/su", "/data/local/su"
        };
        for (String path : rootPaths) {
            if (new File(path).exists()) return true;
        }
        return false;
    }

    // ── Block app permission via AppOps ──────────────────────────
    private boolean blockPermission(String packageName, String permission) {
        try {
            AppOpsManager appOps = (AppOpsManager)
                getSystemService(Context.APP_OPS_SERVICE);
            int uid = getPackageManager()
                .getApplicationInfo(packageName, 0).uid;

            String opStr = permissionToOpStr(permission);
            if (opStr != null) {
                appOps.setMode(opStr, uid, packageName,
                    AppOpsManager.MODE_IGNORED);
                return true;
            }
        } catch (Exception ignored) {}
        return false;
    }

    private String permissionToOpStr(String permission) {
        switch (permission) {
            case "android.permission.CAMERA":
                return AppOpsManager.OPSTR_CAMERA;
            case "android.permission.RECORD_AUDIO":
                return AppOpsManager.OPSTR_RECORD_AUDIO;
            case "android.permission.ACCESS_FINE_LOCATION":
                return AppOpsManager.OPSTR_FINE_LOCATION;
            case "android.permission.READ_CONTACTS":
                return AppOpsManager.OPSTR_READ_CONTACTS;
            case "android.permission.READ_CLIPBOARD":
                return AppOpsManager.OPSTR_READ_CLIPBOARD;
            default:
                return null;
        }
    }
}
