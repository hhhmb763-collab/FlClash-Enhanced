package com.follow.clash

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import com.follow.clash.common.Components
import com.follow.clash.common.GlobalState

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

internal fun startAtBoot(wanted: Boolean) {
    val packages = GlobalState.application.packageManager
    val receiver = Components.bootRestoreReceiver
    val state = if (wanted) {
        PackageManager.COMPONENT_ENABLED_STATE_ENABLED
    } else {
        PackageManager.COMPONENT_ENABLED_STATE_DISABLED
    }
    runCatching { packages.setComponentEnabledSetting(receiver, state, PackageManager.DONT_KILL_APP) }
        .onFailure { GlobalState.log("Unable to set the start at boot to $wanted: $it") }
}
