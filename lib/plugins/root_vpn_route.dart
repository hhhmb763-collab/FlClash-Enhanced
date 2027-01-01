import 'dart:io';

import 'package:fl_clash/common/system.dart';
import 'package:fl_clash/host/service.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// "Non-app processes via VPN" (Android only, FlClash Enhanced).
///
/// The stock VPN only captures app uids, so processes that are not
/// Android apps (e.g. a chroot Ubuntu running as root) bypass it.
/// When this toggle is on, starting the proxy first checks root
/// (reminding the user to grant it), starts the original VPN as
/// usual, then uses root to add a policy-routing rule that sends
/// non-app uids into the VPN TUN as well. No other capture engine
/// is involved; the VPN and core stay exactly as upstream.
///
/// When off, nothing here runs: no root check, no routing rule.
///
/// This feature has its own log (separate from the core log) so the
/// user can see exactly what happened: toggle changes, root check,
/// route add/remove and the root script output. It can be copied
/// or exported from Enhanced tools.
class RootVpnRoute {
  RootVpnRoute._();

  static const _enabledKey = 'root_non_app_vpn_route_enabled';
  static const _logsKey = 'root_non_app_vpn_route_logs';
  static const _cloneCacheKey = 'root_clone_apps_cache';
  static const _routesAppliedKey = 'root_vpn_routes_applied';
  static const _maxLogs = 1000;

  static bool _enabled = false;
  static bool _routesApplied = false;
  static List<CloneApp> _cloneCache = const [];
  static final List<String> _logs = [];
  static bool _logsLoaded = false;

  /// Bumped on every new log line so the log page can refresh.
  static final ValueNotifier<int> logRevision = ValueNotifier(0);

  static final ValueNotifier<int> cloneRevision = ValueNotifier(0);

  static bool? _proxySkippedLogged;

  static bool get enabledCached => system.isAndroid && _enabled;

  static Future<bool> get enabled async {
    await load();
    return enabledCached;
  }

  static Future<void> load() async {
    if (!system.isAndroid) return;
    await RootAutoLaunch.load();
    final prefs = await SharedPreferences.getInstance();
    _enabled = prefs.getBool(_enabledKey) ?? false;
    _routesApplied = prefs.getBool(_routesAppliedKey) ?? false;
    final clones = [
      for (final line in prefs.getStringList(_cloneCacheKey) ?? const <String>[])
        ?CloneApp.parseCache(line),
    ];
    if (!listEquals(_cloneCache, clones)) {
      _cloneCache = clones;
      cloneRevision.value++;
    }
    if (!_logsLoaded) {
      _logsLoaded = true;
      _logs
        ..clear()
        ..addAll(prefs.getStringList(_logsKey) ?? const []);
    }
  }

  static Future<void> setEnabled(bool value) async {
    _enabled = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, value);
    log('开关${value ? '打开' : '关闭'}');
  }

  // ---------------------------------------------------------------- log

  static List<String> get logs => List.unmodifiable(_logs);

  static String get exportText => _logs.isEmpty
      ? '（暂无日志）'
      : _logs.join('\n');

  static void log(String message) {
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final stamp =
        '${now.year}-${two(now.month)}-${two(now.day)} '
        '${two(now.hour)}:${two(now.minute)}:${two(now.second)}';
    for (final line in message.split('\n')) {
      if (line.trim().isEmpty) continue;
      _logs.add('[$stamp] $line');
    }
    if (_logs.length > _maxLogs) {
      _logs.removeRange(0, _logs.length - _maxLogs);
    }
    logRevision.value++;
    _persistLogs();
  }

  static Future<void> _persistLogs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_logsKey, List.of(_logs));
  }

  static Future<void> clearLogs() async {
    _logs.clear();
    logRevision.value++;
    await _persistLogs();
  }

  static void section(String title) => log('========== $title ==========');

  static String diagnosticReport(String appVersion) {
    return [
      'FlClash Enhanced 诊断报告',
      '生成时间: ${DateTime.now()}',
      '软件版本: $appVersion',
      '系统: ${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
      '非App进程开关: ${_enabled ? '开' : '关'}，root 路由已应用: $_routesApplied',
      '分身缓存: ${_cloneCache.map((a) => '${a.entry} uid=${a.uid}').join(', ')}',
      '',
      '========== 完整日志 ==========',
      exportText,
    ].join('\n');
  }

  /// Run after reproducing a problem: counters show where packets stopped.
  static Future<RootRouteResult> diagnoseSnapshot() async {
    await load();
    section('诊断快照（手动采集）');
    final res = await service?.rootDiagnose([
      for (final app in _cloneCache) app.uid,
    ]);
    final result =
        res ??
        const RootRouteResult(ok: false, message: 'diagnose unavailable');
    log('诊断快照${result.ok ? '完成' : '失败'}:\n${result.message}');
    return result;
  }

  // -------------------------------------------------------------- actions

  /// Asks for root (KernelSU/Magisk prompt may appear). Only call
  /// when the user starts the proxy with the toggle on.
  static Future<RootRouteResult> checkRoot() async {
    log('启动检测 root…');
    final res = await service?.rootCheck();
    final result =
        res ??
        const RootRouteResult(ok: false, message: 'root check unavailable');
    log('root 检测${result.ok ? '通过' : '失败'}: ${result.message}');
    return result;
  }

  // ---------------------------------------------------------- clone apps

  /// Clone apps seen on the last root enumeration (access page or a
  /// start that needed them). Cached so a global/blacklist start knows
  /// clones exist without probing root on every start.
  static List<CloneApp> get cloneCache => _cloneCache;

  static CloneApp? cloneByUid(int uid) {
    for (final app in _cloneCache) {
      if (app.uid == uid) return app;
    }
    return null;
  }

  static bool _cloneCacheEnsured = false;

  static Future<void> ensureCloneCacheForRequests() async {
    if (_cloneCacheEnsured || !system.isAndroid) return;
    _cloneCacheEnsured = true;
    await load();
    if (_cloneCache.isEmpty && _routesApplied) {
      await loadCloneApps();
    }
  }

  static bool get routesApplied => _routesApplied;

  /// Enumerates ColorOS clone-user apps (user 999, some models 10)
  /// through root. Returns null when root is unavailable; the caller
  /// degrades to main-user apps only and says so.
  static Future<List<CloneApp>?> loadCloneApps() async {
    if (!system.isAndroid) return const [];
    final res = await service?.rootCloneApps();
    if (res == null || !res.ok) {
      log('分身应用枚举失败（需要 root）: ${res?.message ?? 'unavailable'}');
      return null;
    }
    final apps = res.apps;
    if (!listEquals(_cloneCache, apps)) {
      _cloneCache = apps;
      cloneRevision.value++;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_cloneCacheKey, [
      for (final app in apps) app.cacheLine,
    ]);
    log(
      '分身应用枚举: ${apps.length} 个'
      '${apps.isEmpty ? '' : ' (${apps.map((a) => a.entry).join(', ')})'}',
    );
    return apps;
  }

  /// Which clone uids to route for the current access-control state.
  /// [needsRoot] is true when clone routing is in play at all, so the
  /// caller can demand root instead of silently leaving clones direct.
  static CloneRoutePlan clonePlan({
    required bool accessEnabled,
    required bool acceptMode,
    required List<String> acceptList,
    required List<String> rejectList,
    required List<CloneApp> clones,
  }) {
    final selected = (acceptMode ? acceptList : rejectList)
        .where(CloneApp.isEntry)
        .toSet();
    if (!accessEnabled) {
      // Global proxy for the main user means clones too.
      return CloneRoutePlan(
        needsRoot: clones.isNotEmpty,
        uids: [for (final app in clones) app.uid],
        reason: '访问控制未开启，分身全部走代理',
      );
    }
    if (acceptMode) {
      final uids = [
        for (final app in clones)
          if (selected.contains(app.entry)) app.uid,
      ];
      return CloneRoutePlan(
        needsRoot: selected.isNotEmpty,
        uids: uids,
        reason: '白名单勾选分身 ${selected.length} 个',
      );
    }
    final uids = [
      for (final app in clones)
        if (!selected.contains(app.entry)) app.uid,
    ];
    return CloneRoutePlan(
      needsRoot: clones.isNotEmpty || selected.isNotEmpty,
      uids: uids,
      reason: '黑名单排除分身 ${selected.length} 个，其余分身走代理',
    );
  }

  /// A covered clone sees the VPN's HTTP proxy at 127.0.0.1, which Android 17
  /// blocks across profiles.
  static bool clonesCoveredByVpn({
    required bool accessEnabled,
    required bool acceptMode,
    required List<String> acceptList,
    required List<String> rejectList,
    required List<CloneApp> clones,
  }) {
    if (clones.isEmpty) return false;
    if (!accessEnabled) return true;
    if (acceptMode) {
      return clones.any(
        (app) =>
            acceptList.contains(app.packageName) ||
            acceptList.contains(app.entry),
      );
    }
    return clones.any((app) => !rejectList.contains(app.packageName));
  }

  /// The VPN options are made by the host now, so the clone HTTP
  /// proxy skip is handed to the Android VpnService through
  /// SharedPreferences (read natively when the tunnel is built).
  static Future<void> setCloneProxySkip(bool skipped) async {
    if (!system.isAndroid) return;
    logCloneProxySkipped(skipped);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('clone_proxy_skip', skipped);
  }

  static void logCloneProxySkipped(bool skipped) {
    if (_proxySkippedLogged == skipped) return;
    _proxySkippedLogged = skipped;
    if (skipped) {
      log('分身使用 VPN：跳过 VPN HTTP 代理（Android 17 跨用户回环受限）');
    }
  }

  /// Adds the root routing rules into the running VPN TUN: the
  /// non-app uidrange when [nonApp] is on, plus one rule per clone
  /// uid in [cloneUids]. One script so cleanup cannot wipe the other.
  static Future<RootRouteResult> startRoute({
    bool nonApp = true,
    List<int> cloneUids = const [],
  }) async {
    log(
      'VPN 已启动，添加 root 路由规则（非App=${nonApp ? '开' : '关'}，'
      '分身 uid ${cloneUids.length} 个）…',
    );
    final res = await service?.rootVpnRouteStart(
      nonApp: nonApp,
      cloneUids: cloneUids,
    );
    final result =
        res ??
        const RootRouteResult(ok: false, message: 'root route unavailable');
    log('添加路由${result.ok ? '成功' : '失败'}:\n${result.message}');
    if (result.ok) await _setRoutesApplied(true);
    return result;
  }

  static Future<void> _setRoutesApplied(bool value) async {
    _routesApplied = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_routesAppliedKey, value);
  }

  /// On app open: if the app was killed without a normal stop, the
  /// kernel rules outlive the TUN. Remove those stale rules; keep
  /// them while the VPN is still running.
  static Future<void> cleanupStaleRoute() async {
    if (!enabledCached && !_routesApplied) return;
    final res = await service?.rootVpnRouteCleanupStale();
    if (res != null && res.message.contains('stale rule removed')) {
      log('检测到非正常停止残留规则（含分身规则），已自动清理');
      await _setRoutesApplied(false);
    }
  }

  /// Removes the root routing rules (non-app and clone).
  static Future<RootRouteResult> stopRoute() async {
    log('移除 root 路由规则（非App+分身）…');
    final res = await service?.rootVpnRouteStop();
    final result =
        res ??
        const RootRouteResult(ok: false, message: 'root route unavailable');
    log('移除路由${result.ok ? '成功' : '失败'}: ${result.message}');
    if (result.ok) await _setRoutesApplied(false);
    return result;
  }
}

class RootRouteResult {
  final bool ok;
  final String message;
  final List<CloneApp> apps;

  const RootRouteResult({
    required this.ok,
    required this.message,
    this.apps = const [],
  });

  factory RootRouteResult.fromMap(Map<dynamic, dynamic>? map) {
    if (map == null) {
      return const RootRouteResult(ok: false, message: 'no result');
    }
    return RootRouteResult(
      ok: map['ok'] == true,
      message: map['message']?.toString() ?? '',
      apps: [
        for (final raw in (map['apps'] as List<dynamic>? ?? const []))
          if (raw is Map<dynamic, dynamic>) ?CloneApp.fromMap(raw),
      ],
    );
  }
}

/// One app installed in a ColorOS clone user (999, some models 10).
/// Access-control lists store it as `999:com.example.app` so it never
/// collides with the main-user entry of the same package.
class CloneApp {
  final int userId;
  final String packageName;
  final int uid;

  const CloneApp({
    required this.userId,
    required this.packageName,
    required this.uid,
  });

  String get entry => '$userId:$packageName';

  String get cacheLine => '$userId:$packageName:$uid';

  static final _entryPattern = RegExp(r'^(999|10):([a-zA-Z]\w*(\.[a-zA-Z]\w*)+)$');

  static bool isEntry(String value) => _entryPattern.hasMatch(value);

  static String basePackage(String entry) =>
      isEntry(entry) ? entry.split(':').last : entry;

  static CloneApp? fromMap(Map<dynamic, dynamic> map) {
    final userId = (map['userId'] as num?)?.toInt();
    final uid = (map['uid'] as num?)?.toInt();
    final packageName = map['packageName']?.toString() ?? '';
    if (userId == null || uid == null || packageName.isEmpty) return null;
    return CloneApp(userId: userId, packageName: packageName, uid: uid);
  }

  static CloneApp? parseCache(String line) {
    final parts = line.split(':');
    if (parts.length != 3) return null;
    final userId = int.tryParse(parts[0]);
    final uid = int.tryParse(parts[2]);
    if (userId == null || uid == null || parts[1].isEmpty) return null;
    return CloneApp(userId: userId, packageName: parts[1], uid: uid);
  }

  @override
  bool operator ==(Object other) =>
      other is CloneApp && other.entry == entry && other.uid == uid;

  @override
  int get hashCode => Object.hash(entry, uid);
}

class CloneRoutePlan {
  final bool needsRoot;
  final List<int> uids;
  final String reason;

  const CloneRoutePlan({
    required this.needsRoot,
    required this.uids,
    required this.reason,
  });
}

/// Root boot autostart (Android only, FlClash Enhanced).
///
/// Installs a service.d script (KernelSU/Magisk/APatch) that starts
/// the app at boot with root priority, replacing the normal
/// BOOT_COMPLETED auto-launch. The two toggles are mutually
/// exclusive; enabling one turns the other off. Enabling checks
/// root first and reminds the user to grant it.
class RootAutoLaunch {
  RootAutoLaunch._();

  static const _enabledKey = 'root_auto_launch_enabled';
  static bool _enabled = false;

  static bool get enabledCached => system.isAndroid && _enabled;

  static Future<bool> get enabled async {
    await load();
    return enabledCached;
  }

  static Future<void> load() async {
    if (!system.isAndroid) return;
    final prefs = await SharedPreferences.getInstance();
    _enabled = prefs.getBool(_enabledKey) ?? false;
  }

  /// Installs/removes the service.d script. Returns the result;
  /// the persisted toggle only changes on success.
  static Future<RootRouteResult> setEnabled(bool value) async {
    RootVpnRoute.log('[Root自启动] ${value ? '开启，检测 root 并安装脚本…' : '关闭，移除脚本…'}');
    if (value) {
      final root = await RootVpnRoute.checkRoot();
      if (!root.ok) {
        RootVpnRoute.log('[Root自启动] 没有 root，未开启');
        return root;
      }
    }
    final res = await service?.rootAutoLaunchSet(value);
    final result =
        res ??
        const RootRouteResult(ok: false, message: 'root autostart unavailable');
    RootVpnRoute.log(
      '[Root自启动] ${value ? '安装' : '移除'}${result.ok ? '成功' : '失败'}:\n${result.message}',
    );
    if (result.ok) {
      _enabled = value;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_enabledKey, value);
    }
    return result;
  }
}
