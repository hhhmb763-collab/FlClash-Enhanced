import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/plugins/root_vpn_route.dart' show RootRouteResult;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class Service {
  static Service? _instance;
  late MethodChannel methodChannel;

  @visibleForTesting
  static void resetInstance() {
    _instance = null;
  }

  factory Service() {
    _instance ??= Service._internal();
    return _instance!;
  }

  Service._internal() {
    methodChannel = const MethodChannel('$packageName/service');
  }

  /// Has the service follow the host, which it opens unless the app has.
  Future<String> init() async {
    return await methodChannel.invokeMethod<String>('init') ?? '';
  }

  /// Takes the VPN down too.
  Future<void> leaveHost() => methodChannel.invokeMethod<void>('leaveHost');

  /// Where earlier versions kept usage, which the host takes in as it starts.
  Future<String> usageDirectory() async =>
      (await methodChannel.invokeMethod<String>('usageDirectory'))!;

  /// Where the system can put the updates it downloads; null without storage.
  Future<String?> updateDirectory() =>
      methodChannel.invokeMethod<String>('updateDirectory');

  // FlClash Enhanced root features (see root_vpn_route.dart).
  Future<RootRouteResult> rootCheck() async {
    final res = await methodChannel.invokeMethod<Map<dynamic, dynamic>>(
      'rootCheck',
    );
    return RootRouteResult.fromMap(res);
  }

  Future<RootRouteResult> rootVpnRouteStart({
    bool nonApp = true,
    List<int> cloneUids = const [],
  }) async {
    final res = await methodChannel.invokeMethod<Map<dynamic, dynamic>>(
      'rootVpnRouteStart',
      {'nonApp': nonApp, 'cloneUids': cloneUids},
    );
    return RootRouteResult.fromMap(res);
  }

  Future<RootRouteResult> rootCloneApps() async {
    final res = await methodChannel.invokeMethod<Map<dynamic, dynamic>>(
      'rootCloneApps',
    );
    return RootRouteResult.fromMap(res);
  }

  Future<RootRouteResult> rootVpnRouteStop() async {
    final res = await methodChannel.invokeMethod<Map<dynamic, dynamic>>(
      'rootVpnRouteStop',
    );
    return RootRouteResult.fromMap(res);
  }

  Future<RootRouteResult> rootVpnRouteCleanupStale() async {
    final res = await methodChannel.invokeMethod<Map<dynamic, dynamic>>(
      'rootVpnRouteCleanupStale',
    );
    return RootRouteResult.fromMap(res);
  }

  Future<RootRouteResult> rootDiagnose(List<int> cloneUids) async {
    final res = await methodChannel.invokeMethod<Map<dynamic, dynamic>>(
      'rootDiagnose',
      {'cloneUids': cloneUids},
    );
    return RootRouteResult.fromMap(res);
  }

  Future<RootRouteResult> rootAutoLaunchSet(bool enabled) async {
    final res = await methodChannel.invokeMethod<Map<dynamic, dynamic>>(
      'rootAutoLaunchSet',
      {'enabled': enabled},
    );
    return RootRouteResult.fromMap(res);
  }
}

Service? get service => system.isAndroid ? Service() : null;
