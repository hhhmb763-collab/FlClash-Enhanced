import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/launch.dart';
import 'package:fl_clash/plugins/root_vpn_route.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// FlClash Enhanced tools: non-app processes via VPN (root), its log,
/// and root boot autostart. Android only.
class EnhancedToolsSection extends StatelessWidget {
  const EnhancedToolsSection({super.key});

  @override
  Widget build(BuildContext context) {
    if (!system.isAndroid) return const SizedBox.shrink();
    return generateSection(
      title: '增强工具',
      items: const [_NonAppRouteItem(), _NonAppLogItem()],
    );
  }
}

class _NonAppRouteItem extends StatefulWidget {
  const _NonAppRouteItem();

  @override
  State<_NonAppRouteItem> createState() => _NonAppRouteItemState();
}

class _NonAppRouteItemState extends State<_NonAppRouteItem> {
  bool _enabled = RootVpnRoute.enabledCached;

  @override
  void initState() {
    super.initState();
    RootVpnRoute.enabled.then((value) {
      if (mounted) setState(() => _enabled = value);
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListItem.toggle(
      leading: const GlyphIcon(AppGlyphs.vpn),
      title: const Text('非App进程走代理（Root）'),
      subtitle: const Text('chroot Ubuntu 等非 App 进程也走 VPN，启动时检测 root'),
      value: _enabled,
      onChanged: (value) async {
        await RootVpnRoute.setEnabled(value);
        if (mounted) setState(() => _enabled = value);
      },
    );
  }
}

class _NonAppLogItem extends StatelessWidget {
  const _NonAppLogItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.logs),
      title: const Text('非App进程日志'),
      subtitle: const Text('单独记录，不和核心日志混，可复制诊断报告'),
      widget: const NonAppRouteLogView(),
    );
  }
}

class NonAppRouteLogView extends StatefulWidget {
  const NonAppRouteLogView({super.key});

  @override
  State<NonAppRouteLogView> createState() => _NonAppRouteLogViewState();
}

class _NonAppRouteLogViewState extends State<NonAppRouteLogView> {
  @override
  void initState() {
    super.initState();
    RootVpnRoute.logRevision.addListener(_refresh);
  }

  @override
  void dispose() {
    RootVpnRoute.logRevision.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return BaseScaffold(
      title: '非App进程日志',
      body: Column(
        children: [
          generateSection(
            items: [
              ListItem(
                title: const Text('复制诊断报告'),
                subtitle: const Text('设备/版本/模式/名单/规则/校验打包，出问题发这个'),
                onTap: () async {
                  await Clipboard.setData(
                    ClipboardData(
                      text: RootVpnRoute.diagnosticReport(
                        '${globalState.packageInfo.version}+${globalState.packageInfo.buildNumber}',
                      ),
                    ),
                  );
                  dialogs.showBanner('诊断报告已复制');
                },
              ),
              ListItem(
                title: const Text('采集诊断快照'),
                subtitle: const Text('复现问题后点：记录当前规则、防火墙计数、逐 uid 校验、DNS'),
                onTap: () async {
                  final res = await RootVpnRoute.diagnoseSnapshot();
                  dialogs.showBanner(
                    res.ok ? '诊断快照已写入日志' : '诊断快照失败：${res.message}',
                    level: res.ok ? BannerLevel.info : BannerLevel.error,
                  );
                  _refresh();
                },
              ),
              ListItem(
                title: const Text('复制全部'),
                onTap: () async {
                  await Clipboard.setData(
                    ClipboardData(text: RootVpnRoute.exportText),
                  );
                  dialogs.showBanner('已复制');
                },
              ),
              ListItem(
                title: const Text('导出 txt'),
                onTap: () async {
                  await picker.saveFile(
                    'flclash-enhanced-non-app-log.txt',
                    Uint8List.fromList(utf8.encode(RootVpnRoute.exportText)),
                  );
                },
              ),
              ListItem(
                title: const Text('清空'),
                onTap: () async {
                  await RootVpnRoute.clearLogs();
                  _refresh();
                },
              ),
            ],
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: SelectableText(
                RootVpnRoute.exportText,
                style: const TextStyle(fontSize: 12, height: 1.5),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Root boot autostart toggle for the general settings startup
/// section. Mutually exclusive with the normal auto-launch toggle:
/// enabling this turns auto-launch off, and vice versa (the
/// auto-launch item calls [disableRootAutoLaunch] when turned on).
class RootAutoLaunchItem extends ConsumerStatefulWidget {
  const RootAutoLaunchItem({super.key});

  @override
  ConsumerState<RootAutoLaunchItem> createState() =>
      _RootAutoLaunchItemState();
}

class _RootAutoLaunchItemState extends ConsumerState<RootAutoLaunchItem> {
  bool _enabled = RootAutoLaunch.enabledCached;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    RootAutoLaunch.enabled.then((value) {
      if (mounted) setState(() => _enabled = value);
    });
  }

  Future<void> _toggle(bool value) async {
    if (_busy) return;
    setState(() => _busy = true);
    final res = await RootAutoLaunch.setEnabled(value);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _enabled = RootAutoLaunch.enabledCached;
    });
    if (!res.ok) {
      await dialogs.showMessage(
        title: 'Root 开机自启动${value ? '开启' : '关闭'}失败',
        message: TextSpan(
          text: value
              ? '未检测到 root 授权，未开启。请在 KernelSU / Magisk 的超级用户列表中给 FlClash Enhanced 授权 root 后重试。\n\n${res.message}'
              : res.message,
        ),
      );
      return;
    }
    if (value) {
      // Mutually exclusive with the normal auto-launch.
      ref
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(autoLaunch: false));
      unawaited(autoLaunch?.updateStatus(false));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListItem.toggle(
      title: const Text('Root 开机自启动'),
      subtitle: const Text(
        'service.d 脚本开机自启动，优先级最高，与开机启动二选一；日志 /data/adb/service.d/flclash-enhanced.log',
      ),
      value: _enabled,
      onChanged: _busy ? null : _toggle,
    );
  }
}

/// Called when the normal auto-launch is turned on: remove the root
/// autostart script so the two never run together.
Future<void> disableRootAutoLaunch() async {
  if (!await RootAutoLaunch.enabled) return;
  await RootAutoLaunch.setEnabled(false);
}
