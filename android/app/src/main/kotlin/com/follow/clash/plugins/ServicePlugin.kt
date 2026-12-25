package com.follow.clash.plugins

import com.follow.clash.ServiceState
import com.follow.clash.common.GlobalState
import com.follow.clash.core.Core
import com.follow.clash.core.NativeCore
import android.content.Context
import com.follow.clash.rootroute.RootAutoLaunch
import com.follow.clash.rootroute.RootVpnRoute
import com.follow.clash.service.NetworkObserver
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

class ServicePlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    internal lateinit var serviceChannel: ServiceChannel
        private set
    private lateinit var scope: CoroutineScope
    private lateinit var appContext: Context

    @Volatile
    private var dartSession = 0L

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        // The main thread is also Flutter's UI thread, where "init" would load it.
        scope.launch {
            runCatching { Core.load() }
                .onFailure { error -> GlobalState.log("Unable to load the Core: $error") }
        }
        serviceChannel =
            ServiceChannel(binding.binaryMessenger, ServiceState.machine, scope, onPluginCall = this)
        serviceChannel.reportUsageKept()
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        serviceChannel.detach()
        scope.cancel()
        closeDartSession()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "init" -> initialize(result)
            "session" -> attachSession(call, result)
            "rootCheck" -> runRoot(result) { RootVpnRoute.checkRoot() }
            "rootVpnRouteStart" -> runRoot(result) {
                RootVpnRoute.start(
                    nonApp = call.argument<Boolean>("nonApp") != false,
                    cloneUids = call.argument<List<*>>("cloneUids")
                        ?.mapNotNull { (it as? Number)?.toInt() }
                        ?: emptyList(),
                )
            }
            "rootCloneApps" -> runRoot(result) {
                RootVpnRoute.cloneApps(appContext.packageName)
            }
            "rootVpnRouteStop" -> runRoot(result) { RootVpnRoute.stop() }
            "rootDiagnose" -> runRoot(result) {
                RootVpnRoute.diagnose(
                    cloneUids = call.argument<List<*>>("cloneUids")
                        ?.mapNotNull { (it as? Number)?.toInt() }
                        ?: emptyList(),
                )
            }
            "rootVpnRouteCleanupStale" -> runRoot(result) { RootVpnRoute.cleanupStale() }
            "rootAutoLaunchSet" -> runRoot(result) {
                RootAutoLaunch.setEnabled(
                    appContext,
                    call.argument<Boolean>("enabled") == true,
                )
            }
            else -> result.notImplemented()
        }
    }

    private fun runRoot(
        result: MethodChannel.Result,
        action: () -> RootVpnRoute.Result,
    ) {
        scope.launch(Dispatchers.IO) {
            val res = runCatching(action)
                .getOrElse { RootVpnRoute.Result(false, it.message ?: "root error") }
            launch(Dispatchers.Main) { result.success(res.toMap()) }
        }
    }

    private fun initialize(result: MethodChannel.Result) {
        NetworkObserver.start()
        scope.launch {
            runCatching { Core.load() }
                .onSuccess { result.success("") }
                .onFailure { error -> result.success(error.message.orEmpty()) }
        }
    }

    private fun attachSession(call: MethodCall, result: MethodChannel.Result) {
        dartSession = (call.arguments as? Number)?.toLong() ?: 0L
        result.success(null)
    }

    private fun closeDartSession() {
        val session = dartSession
        dartSession = 0L
        if (session != 0L) NativeCore.close(session)
    }
}
