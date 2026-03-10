package com.guardianOS.ai;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/**
 * Auto-starts GuardianOS monitoring service when phone boots.
 * Registered in AndroidManifest for BOOT_COMPLETED action.
 * Works even if user never opens the app manually.
 */
public class BootReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        if (Intent.ACTION_BOOT_COMPLETED.equals(intent.getAction()) ||
            "android.intent.action.QUICKBOOT_POWERON".equals(intent.getAction())) {

            // Start GuardianOS monitoring service on boot
            Intent serviceIntent = new Intent(context, GuardianMonitorService.class);
            serviceIntent.putExtra("source", "boot");
            context.startForegroundService(serviceIntent);
        }
    }
}
