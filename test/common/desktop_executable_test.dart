import 'package:fl_clash/common/desktop_executable.dart';
import 'package:test/test.dart';

void main() {
  group('resolveDesktopExecutable', () {
    test('prefers the Nix wrapper beside the bundled executable', () {
      const bundled = '/nix/store/abc-flclashx/app/flclashx/FlClashX';
      const wrapper = '/nix/store/abc-flclashx/bin/FlClashX';

      expect(
        resolveDesktopExecutable(bundled, fileExists: (p) => p == wrapper),
        wrapper,
      );
    });

    test('keeps the executable when no wrapper exists', () {
      const bundled = '/nix/store/abc-flclashx/app/flclashx/FlClashX';

      expect(
        resolveDesktopExecutable(bundled, fileExists: (_) => false),
        bundled,
      );
    });
  });
}
