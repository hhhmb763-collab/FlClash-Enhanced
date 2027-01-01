part of '../action.dart';

@Riverpod(keepAlive: true)
class SetupAction extends _$SetupAction {
  late final RunHost _host = switch (ref.read(coreHostingProvider)) {
    ChildProcessHosting() => const ListenerRun(),
    AndroidServiceHosting(:final service) => ListenerRun(
      CoreHere(() => _openService(service), onLost: _tellLost),
    ),
    TunnelHosting(:final host) => TunnelRun(
      ref,
      host,
      CoreHere(host.openOfflineCore, onLost: () {}),
      onLost: _tellLost,
    ),
  };

  @override
  void build() {}

  Future<ConcordLibrary> _openService(Service service) async {
    final failure = await service.init();
    if (failure.isNotEmpty) {
      throw StateError(failure);
    }
    return concordLibraryOf(DynamicLibrary.open('libconcord.so'));
  }

  void _tellLost([String? code]) {
    if (!ref.mounted) return;
    final message = runFailureMessage(
      RunFailure(code: code),
      currentAppLocalizations,
    );
    commonPrint.log(message, logLevel: LogLevel.warning);
    ref.read(coreStopReasonProvider.notifier).value = message;
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      dialogs.showBanner(message, level: BannerLevel.error);
    }
  }

  /// Completes once the first config had its outcome, or the Core is there to
  /// be given one [afterCrash].
  Future<void> begin({required bool afterCrash}) async {
    final opened = globalState.safeRun(() async {
      await _host.open();
      return true;
    });
    await host.client.beginRun(afterCrash: afterCrash);
    final isOpen = await opened ?? false;
    if (!afterCrash) {
      final autoRun = ref.read(appSettingProvider).autoRun;
      await globalState.safeRun(() => _host.restore(autoRun: autoRun));
    }
    // FlClash Enhanced: a run the system kept (tile/boot/shortcut)
    // still needs its root rules.
    if (system.isAndroid &&
        !RootVpnRoute.routesApplied &&
        ref.read(runStateProvider).running) {
      unawaited(_rootRouteAfterStart(external: true));
    }
    // An extension's Core is there only while its tunnel is up.
    if (isOpen && ref.read(coreHostingProvider) is! TunnelHosting) {
      await decideByRun(
        ref,
        (run) =>
            !run.applying &&
                (run.core == CoreStatus.connected ||
                    run.core == CoreStatus.disconnected &&
                        (run.stoppedBy != null || run.session > 0))
            ? true
            : null,
      );
    }
  }

  Future<void> setRunning(bool running) async {
    if (!system.isAndroid) {
      await _host.setRunning(running);
      return;
    }
    if (!running) {
      RootVpnRoute.section('停止');
      if (await RootVpnRoute.enabled || RootVpnRoute.routesApplied) {
        await RootVpnRoute.stopRoute();
      }
      await _host.setRunning(false);
      return;
    }
    final enabled = await RootVpnRoute.enabled;
    final plan = _clonePlan(RootVpnRoute.cloneCache);
    _logAccessState('点击启动', enabled, plan);
    await RootVpnRoute.setCloneProxySkip(_clonesCovered());
    if (enabled || plan.needsRoot) {
      final root = await RootVpnRoute.checkRoot();
      if (!root.ok) {
        await dialogs.showMessage(
          title: enabled ? '非App进程走代理需要 root' : '代理分身软件需要 root',
          message: const TextSpan(
            text:
                '未检测到 root 授权，已取消启动。请在 KernelSU / Magisk 的超级用户列表中给 FlClash Enhanced 授权 root 后重试。',
          ),
        );
        return;
      }
    }
    await _host.setRunning(true);
    if (await _waitRunning()) {
      await _rootRouteAfterStart();
    }
  }

  Future<bool> _waitRunning() async {
    if (ref.read(runStateProvider).running) return true;
    try {
      return await decideByRun(
        ref,
        (run) => run.running
            ? true
            : run.stoppedBy != null
            ? false
            : null,
      ).timeout(const Duration(seconds: 15));
    } on TimeoutException {
      return ref.read(runStateProvider).running;
    }
  }

  bool _clonesCovered() {
    final access = ref.read(vpnSettingProvider).accessControlProps;
    return RootVpnRoute.clonesCoveredByVpn(
      accessEnabled: access.enable,
      acceptMode: access.mode == AccessControlMode.acceptSelected,
      acceptList: access.acceptList,
      rejectList: access.rejectList,
      clones: RootVpnRoute.cloneCache,
    );
  }

  void _logAccessState(String trigger, bool nonApp, CloneRoutePlan plan) {
    final access = ref.read(vpnSettingProvider).accessControlProps;
    RootVpnRoute.section('启动: $trigger');
    RootVpnRoute.log(
      '访问控制: ${access.enable ? (access.mode == AccessControlMode.acceptSelected ? '白名单（只代理勾选）' : '黑名单（排除勾选）') : '未开启（全局代理）'}',
    );
    RootVpnRoute.log(
      '白名单 acceptList(${access.acceptList.length}): ${access.acceptList}',
    );
    RootVpnRoute.log(
      '黑名单 rejectList(${access.rejectList.length}): ${access.rejectList}',
    );
    RootVpnRoute.log(
      '非App进程开关=${nonApp ? '开' : '关'}，分身计划: ${plan.reason}，uid=${plan.uids}，needsRoot=${plan.needsRoot}',
    );
    RootVpnRoute.log(
      '分身缓存(${RootVpnRoute.cloneCache.length}): ${RootVpnRoute.cloneCache.map((a) => '${a.entry} uid=${a.uid}').join(', ')}',
    );
  }

  /// Clone routing plan for the saved access-control state.
  CloneRoutePlan _clonePlan(List<CloneApp> clones) {
    final access = ref.read(vpnSettingProvider).accessControlProps;
    return RootVpnRoute.clonePlan(
      accessEnabled: access.enable,
      acceptMode: access.mode == AccessControlMode.acceptSelected,
      acceptList: access.acceptList,
      rejectList: access.rejectList,
      clones: clones,
    );
  }

  /// FlClash Enhanced: after the original VPN is up, route non-app
  /// uids and the planned clone uids into it too. On failure stop
  /// the VPN so they do not silently go direct (unless [fatal] is
  /// false, for re-applying after a VPN restart).
  Future<bool> _rootRouteAfterStart({
    bool external = false,
    bool fatal = true,
  }) async {
    final nonApp = await RootVpnRoute.enabled;
    var plan = _clonePlan(RootVpnRoute.cloneCache);
    if (!nonApp && !plan.needsRoot) return true;
    if (external) {
      _logAccessState('外部启动（磁贴/开机/快捷方式）', nonApp, plan);
      final root = await RootVpnRoute.checkRoot();
      if (!root.ok) {
        dialogs.showBanner(
          '非App/分身代理未生效：没有 root 授权，请在 KernelSU / Magisk 给 FlClash Enhanced 授权',
          level: BannerLevel.error,
        );
        return false;
      }
    }
    // Refresh the clone list so uid changes and newly cloned apps
    // are picked up; fall back to the cache if enumeration fails.
    final fresh = await RootVpnRoute.loadCloneApps();
    if (fresh != null) plan = _clonePlan(fresh);
    await RootVpnRoute.setCloneProxySkip(_clonesCovered());
    RootVpnRoute.log('分身路由计划（枚举刷新后）: ${plan.reason}，uid=${plan.uids}');
    if (!nonApp && plan.uids.isEmpty) {
      // Planned clones are gone (uncloned since); clear old rules.
      if (RootVpnRoute.routesApplied) await RootVpnRoute.stopRoute();
      return true;
    }
    final res = await RootVpnRoute.startRoute(
      nonApp: nonApp,
      cloneUids: plan.uids,
    );
    if (res.ok) {
      if (res.message.contains('RESULT: FAIL')) {
        dialogs.showBanner(
          '分身/非App路由校验 FAIL，VPN 保持运行，请到非App进程日志复制诊断报告',
          level: BannerLevel.error,
        );
      }
      return true;
    }
    if (!fatal) {
      dialogs.showBanner(
        '非App/分身路由重加失败，请看非App进程日志',
        level: BannerLevel.error,
      );
      return false;
    }
    await RootVpnRoute.stopRoute();
    await _host.setRunning(false);
    await dialogs.showMessage(
      title: '非App/分身路由失败',
      message: TextSpan(
        text:
            '${res.message}\n\nVPN 已停止，避免只有主应用走代理、非App/分身直连。请确认已在 KernelSU / Magisk 给本 App 授权 root 后重试。',
      ),
    );
    return false;
  }

  Future<void> resume({required bool on}) async {
    await _host.resume(on: on);
    if (!system.isAndroid) return;
    if (!on) {
      if (RootVpnRoute.routesApplied) await RootVpnRoute.stopRoute();
    } else if (await _waitRunning()) {
      await _rootRouteAfterStart(external: true, fatal: false);
    }
  }

  Future<void> restartCore() => _host.restartCore();

  Future<void> restartVpn() async {
    await globalState.safeRun(host.client.renewRun);
    // The TUN is rebuilt; re-apply root rules so a changed clone
    // selection takes effect with the restart the user just tapped.
    if (system.isAndroid && RootVpnRoute.routesApplied) {
      unawaited(
        Future<void>.delayed(
          const Duration(seconds: 2),
          () => _rootRouteAfterStart(external: true, fatal: false),
        ),
      );
    }
  }

  Future<void> restartTunnel(TunnelRestartTarget target) async {
    if (_host case final TunnelRun run) await run.restartFrom(target);
  }

  /// False when the Core refused the config, or there is none to take it.
  Future<bool> applyProfile() => _applyWith(() => host.client.applyConfig());

  Future<bool> _applyWith(Future<void> Function() apply) async {
    final applied = await globalState.loadingRun(
      () => _apply(apply),
      tag: LoadingTag.proxies,
      silence: true,
    );
    return applied ?? false;
  }

  Future<bool> _apply(Future<void> Function() apply) async {
    try {
      await apply();
      return true;
    } on CoreMethodException catch (error) {
      if (!error.isCoreUnavailable) {
        dialogs.showBanner(
          userFacingErrorMessage(error, currentAppLocalizations),
          level: BannerLevel.error,
        );
      }
      return false;
    }
  }

  void applyProfileLater() {
    unawaited(globalState.safeRun(host.client.applyConfigLater));
  }

  /// For leaving an editor: what the Core already runs is not sent again.
  void autoApplyProfile() => runAfterFrame(applyProfile);

  /// For leaving an editor of what [RunStatus.unapplied] tells.
  void autoApplyEdits() =>
      runAfterFrame(() => _applyWith(() => host.client.applyOwnEdits()));

  /// The whole config the profile's recipe makes, as the Core would run it.
  Future<String> getProfileWithId(int profileId) async {
    try {
      return await host.client.previewConfig(profileId);
    } catch (error) {
      dialogs.showBanner(
        userFacingErrorMessage(error, currentAppLocalizations),
        level: BannerLevel.error,
      );
    }
    return '';
  }
}
