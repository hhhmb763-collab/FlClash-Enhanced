package com.follow.clash

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** Enabled only while the auto launch setting is on; the manifest keeps it disabled. */
class BootRestoreReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context?, intent: Intent?) {
        if (intent?.action != Intent.ACTION_BOOT_COMPLETED) return
        // FlClash Enhanced: Root boot autostart (service.d) replaces
        // this receiver; never start twice.
        val rootAutoLaunch = context
            ?.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            ?.getBoolean("flutter.root_auto_launch_enabled", false) == true
        if (rootAutoLaunch) return
        handleAsync(Intent.ACTION_BOOT_COMPLETED) { ServiceState.handleBootCompleted() }
    }
}
