package com.guardianOS.ai;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.net.Uri;

import io.flutter.plugin.common.EventChannel;

import java.util.HashMap;
import java.util.Map;

/**
 * Listens for Android PACKAGE_ADDED and PACKAGE_REMOVED broadcasts.
 * Every time user installs or uninstalls any app on the device,
 * this automatically fires — no user action in GuardianOS needed.
 * 
 * This is registered at OS level, so it works even if GuardianOS
 * is in the background.
 */
public class AppInstallReceiver extends BroadcastReceiver {

    private final EventChannel.EventSink eventSink;

    public AppInstallReceiver(EventChannel.EventSink eventSink) {
        this.eventSink = eventSink;
    }

    @Override
    public void onReceive(Context context, Intent intent) {
        if (intent == null || intent.getAction() == null) return;

        Uri data = intent.getData();
        if (data == null) return;

        String packageName = data.getSchemeSpecificPart();
        if (packageName == null) return;

        Map<String, Object> event = new HashMap<>();
        event.put("packageName", packageName);
        event.put("timestamp", System.currentTimeMillis());

        switch (intent.getAction()) {
            case Intent.ACTION_PACKAGE_ADDED:
                // New app installed — trigger immediate scan
                event.put("type", "PACKAGE_ADDED");
                if (eventSink != null) eventSink.success(event);
                break;

            case Intent.ACTION_PACKAGE_REMOVED:
                // App uninstalled — remove from threat tracking
                event.put("type", "PACKAGE_REMOVED");
                if (eventSink != null) eventSink.success(event);
                break;

            case Intent.ACTION_PACKAGE_REPLACED:
                // App updated — re-scan for new permissions
                event.put("type", "PACKAGE_UPDATED");
                if (eventSink != null) eventSink.success(event);
                break;
        }
    }

    public void register(Context context) {
        IntentFilter filter = new IntentFilter();
        filter.addAction(Intent.ACTION_PACKAGE_ADDED);
        filter.addAction(Intent.ACTION_PACKAGE_REMOVED);
        filter.addAction(Intent.ACTION_PACKAGE_REPLACED);
        filter.addDataScheme("package");
        context.registerReceiver(this, filter);
    }

    public void unregister(Context context) {
        try {
            context.unregisterReceiver(this);
        } catch (IllegalArgumentException ignored) {}
    }
}
