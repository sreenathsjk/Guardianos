/*
 * GuardianOS AI — App Behavior Tracker
 * Tracks real-time behavior of every app on the device.
 * Runs inside Android OS — zero battery impact with efficient design.
 */

package android.privacy;

import android.content.Context;
import android.util.ArrayMap;
import android.util.Log;

import java.util.ArrayList;
import java.util.LinkedList;
import java.util.List;
import java.util.Map;
import java.util.Queue;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Maintains a behavior profile for every installed app.
 * Updated in real-time as apps perform actions.
 * Used by ThreatDetectionEngine to detect anomalies.
 */
public class AppBehaviorTracker {

    private static final String TAG = "GuardianOS-Tracker";

    // In-memory behavior profiles (also persisted to DB)
    private final ConcurrentHashMap<String, AppBehaviorProfile> mProfiles =
        new ConcurrentHashMap<>();

    private final PrivacyDatabase mDatabase;
    private final Context mContext;

    public AppBehaviorTracker(Context context, PrivacyDatabase database) {
        this.mContext = context;
        this.mDatabase = database;
        _loadProfilesFromDatabase();
    }

    // ── Get or create behavior profile for an app ─────────────
    public AppBehaviorProfile getProfile(String packageName) {
        return mProfiles.computeIfAbsent(packageName,
            pkg -> new AppBehaviorProfile(pkg, mDatabase));
    }

    // ── Analyze all profiles for threat patterns ──────────────
    public void analyzeAllProfiles() {
        int suspiciousApps = 0;
        for (Map.Entry<String, AppBehaviorProfile> entry : mProfiles.entrySet()) {
            AppBehaviorProfile profile = entry.getValue();

            // Save updated profile to database
            mDatabase.updateProfile(profile);

            if (profile.getCombinedThreatScore() > 0.6f) {
                suspiciousApps++;
                Log.w(TAG, "Suspicious app: " + entry.getKey() +
                    " score=" + profile.getCombinedThreatScore());
            }
        }

        if (suspiciousApps > 0) {
            Log.w(TAG, suspiciousApps + " suspicious apps detected");
        }
    }

    private void _loadProfilesFromDatabase() {
        try {
            List<AppBehaviorProfile> saved = mDatabase.loadAllProfiles();
            for (AppBehaviorProfile p : saved) {
                mProfiles.put(p.getPackageName(), p);
            }
            Log.i(TAG, "Loaded " + saved.size() + " app profiles from DB");
        } catch (Exception e) {
            Log.e(TAG, "Failed to load profiles", e);
        }
    }
}

// ══ App Behavior Profile ═══════════════════════════════════════
class AppBehaviorProfile {

    private final String packageName;
    private final PrivacyDatabase database;

    // Event counters with sliding time window
    private final SlidingWindowCounter cameraCounter  = new SlidingWindowCounter(3600);
    private final SlidingWindowCounter micCounter     = new SlidingWindowCounter(3600);
    private final SlidingWindowCounter clipboardCounter = new SlidingWindowCounter(3600);
    private final SlidingWindowCounter locationCounter = new SlidingWindowCounter(3600);
    private final SlidingWindowCounter bgWakeCounter  = new SlidingWindowCounter(3600);

    // Network tracking
    private float dataSentLastHour = 0;
    private final List<String> remoteIps = new ArrayList<>();

    // Permission flags
    private boolean hasContacts = false;
    private boolean hasSms = false;

    // Install time
    private final long installTime;
    private boolean recentlyInstalled;

    public AppBehaviorProfile(String packageName, PrivacyDatabase database) {
        this.packageName = packageName;
        this.database = database;
        this.installTime = System.currentTimeMillis();
        this.recentlyInstalled = true; // New apps are more risky
    }

    // ── Increment counters ────────────────────────────────────
    public void incrementCameraAccess()    { cameraCounter.increment(); }
    public void incrementMicAccess()       { micCounter.increment(); }
    public void incrementClipboardAccess() { clipboardCounter.increment(); }
    public void incrementLocationRequest() { locationCounter.increment(); }
    public void incrementBackgroundWake()  { bgWakeCounter.increment(); }

    public void addNetworkActivity(long bytesSent, String remoteIp) {
        dataSentLastHour += bytesSent / (1024f * 1024f); // Convert to MB
        if (remoteIp != null && !remoteIps.contains(remoteIp)) {
            remoteIps.add(remoteIp);
        }
    }

    // ── Getters ───────────────────────────────────────────────
    public String getPackageName() { return packageName; }
    public float getCameraAccessRatePerHour()    { return cameraCounter.getRate(); }
    public float getMicAccessRatePerHour()       { return micCounter.getRate(); }
    public float getClipboardReadRatePerHour()   { return clipboardCounter.getRate(); }
    public int getClipboardAccessCount()         { return cameraCounter.getCount(); }
    public float getLocationRequestRatePerHour() { return locationCounter.getRate(); }
    public float getBackgroundWakeRate()         { return bgWakeCounter.getRate(); }
    public int getBackgroundWakeCount()          { return bgWakeCounter.getCount(); }
    public float getDataSentLastHourMB()         { return dataSentLastHour; }
    public int getUniqueRemoteIpCount()          { return remoteIps.size(); }
    public int getPermissionRequestCount()       { return 0; } // Set by OS hook
    public boolean hasContactsAccess()           { return hasContacts; }
    public boolean hasSmsAccess()                { return hasSms; }
    public boolean isRecentlyInstalled()         { return recentlyInstalled; }

    public void setHasContactsAccess(boolean v) { hasContacts = v; }
    public void setHasSmsAccess(boolean v)      { hasSms = v; }
    public void setRecentlyInstalled(boolean v) { recentlyInstalled = v; }

    // ── Combined threat score 0.0–1.0 ────────────────────────
    public float getCombinedThreatScore() {
        float score = 0f;
        score += Math.min(0.2f, cameraCounter.getRate() / 10f * 0.2f);
        score += Math.min(0.2f, micCounter.getRate() / 10f * 0.2f);
        score += Math.min(0.15f, clipboardCounter.getRate() / 20f * 0.15f);
        score += Math.min(0.15f, locationCounter.getRate() / 30f * 0.15f);
        score += Math.min(0.2f, dataSentLastHour / 100f * 0.2f);
        score += Math.min(0.1f, remoteIps.size() / 20f * 0.1f);
        if (hasContacts && hasSms) score += 0.1f;
        return Math.min(1.0f, score);
    }
}

// ══ Sliding Window Counter ═════════════════════════════════════
class SlidingWindowCounter {
    private final long windowSizeMs;
    private final Queue<Long> timestamps = new LinkedList<>();

    public SlidingWindowCounter(long windowSizeSeconds) {
        this.windowSizeMs = windowSizeSeconds * 1000L;
    }

    public synchronized void increment() {
        long now = System.currentTimeMillis();
        timestamps.offer(now);
        _evict(now);
    }

    public synchronized float getRate() {
        _evict(System.currentTimeMillis());
        float windowHours = windowSizeMs / 3_600_000f;
        return timestamps.size() / windowHours;
    }

    public synchronized int getCount() {
        _evict(System.currentTimeMillis());
        return timestamps.size();
    }

    private void _evict(long now) {
        while (!timestamps.isEmpty() &&
               now - timestamps.peek() > windowSizeMs) {
            timestamps.poll();
        }
    }
}
