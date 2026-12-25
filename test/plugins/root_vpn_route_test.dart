import 'package:fl_clash/plugins/root_vpn_route.dart';
import 'package:flutter_test/flutter_test.dart';

const _clone = CloneApp(
  userId: 999,
  packageName: 'com.example.chat',
  uid: 99910123,
);

bool _covered({
  required bool accessEnabled,
  required bool acceptMode,
  List<String> acceptList = const [],
  List<String> rejectList = const [],
  List<CloneApp> clones = const [_clone],
}) {
  return RootVpnRoute.clonesCoveredByVpn(
    accessEnabled: accessEnabled,
    acceptMode: acceptMode,
    acceptList: acceptList,
    rejectList: rejectList,
    clones: clones,
  );
}

void main() {
  group('RootVpnRoute.clonesCoveredByVpn', () {
    test('is false without clones', () {
      expect(
        _covered(accessEnabled: false, acceptMode: true, clones: const []),
        isFalse,
      );
    });

    test('covers clones in global mode', () {
      expect(_covered(accessEnabled: false, acceptMode: true), isTrue);
    });

    test('covers a clone whose main package is allowed', () {
      expect(
        _covered(
          accessEnabled: true,
          acceptMode: true,
          acceptList: const ['com.example.chat'],
        ),
        isTrue,
      );
    });

    test('covers a selected clone entry', () {
      expect(
        _covered(
          accessEnabled: true,
          acceptMode: true,
          acceptList: const ['999:com.example.chat'],
        ),
        isTrue,
      );
    });

    test('ignores an unselected clone in whitelist mode', () {
      expect(
        _covered(
          accessEnabled: true,
          acceptMode: true,
          acceptList: const ['com.example.other'],
        ),
        isFalse,
      );
    });

    test('covers a clone whose main package is not rejected', () {
      expect(
        _covered(
          accessEnabled: true,
          acceptMode: false,
          rejectList: const ['com.example.other'],
        ),
        isTrue,
      );
    });

    test('excludes a clone whose main package is rejected', () {
      expect(
        _covered(
          accessEnabled: true,
          acceptMode: false,
          rejectList: const ['com.example.chat'],
        ),
        isFalse,
      );
    });
  });
}
