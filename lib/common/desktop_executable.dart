import 'dart:io';

import 'package:path/path.dart' as p;

/// Picks the entry point for desktop entries the app writes itself (autostart,
/// URL-scheme handler).
///
/// A Nix package installs the bundle binary at `<prefix>/app/<name>/<exe>` and
/// a wrapper carrying the runtime environment (notably `LD_LIBRARY_PATH`) at
/// `<prefix>/bin/<exe>`. `Platform.resolvedExecutable` follows symlinks, so it
/// names the bundle binary even when the wrapper started the process; prefer
/// the wrapper beside it when present so a later launch by the desktop keeps
/// that environment. Elsewhere (AppImage, tarball) the fallback is the
/// executable itself.
String resolveDesktopExecutable(
  String executable, {
  bool Function(String path)? fileExists,
}) {
  final wrapper = p.join(
    p.dirname(p.dirname(p.dirname(executable))),
    'bin',
    p.basename(executable),
  );
  final exists = fileExists ?? (path) => File(path).existsSync();
  if (exists(wrapper)) {
    return wrapper;
  }
  return executable;
}

String get desktopExecutablePath =>
    resolveDesktopExecutable(Platform.resolvedExecutable);
