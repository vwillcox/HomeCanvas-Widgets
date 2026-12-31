import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'android_session.dart';

/// Where the add-on and Waydroid keep things for whoever runs the panel.
class AndroidPaths {
  AndroidPaths({required this.data, required this.cache});

  /// As the desktop's own rules say: XDG_DATA_HOME and XDG_CACHE_HOME, or
  /// their usual places in the home folder.
  factory AndroidPaths.ofPanel() {
    final env = Platform.environment;
    String at(String name, String usual) {
      final set = env[name] ?? '';
      return set.startsWith('/') ? set : '${env['HOME'] ?? ''}/$usual';
    }

    return AndroidPaths(
      data: at('XDG_DATA_HOME', '.local/share'),
      cache: at('XDG_CACHE_HOME', '.cache'),
    );
  }

  final String data;
  final String cache;

  Directory get shortcuts => Directory('$data/applications');
  Directory get icons => Directory('$data/waydroid/data/icons');

  /// Where an APK waits to be installed. On the disk, not in /tmp, which on
  /// most panels is memory.
  Directory get waiting => Directory('$cache/homecanvas/android_apps');
}

/// An app somebody installed in Android, by the name it gives itself.
class InstalledApp {
  const InstalledApp({required this.name, required this.package, this.icon});

  final String name;
  final String package;

  /// Its own icon, a PNG, when Waydroid has written it out.
  final File? icon;
}

/// The apps installed in Android, known whether or not it is running:
/// Waydroid writes a shortcut and an icon for each, and takes them away
/// with the app. Those that came with Android are marked not to be shown,
/// and are left out.
class AndroidLibrary extends ChangeNotifier {
  AndroidLibrary(this.paths);

  static AndroidLibrary instance = AndroidLibrary(AndroidPaths.ofPanel());

  final AndroidPaths paths;

  List<InstalledApp> _apps = const [];
  List<InstalledApp> get apps => _apps;

  bool has(String package) => _apps.any((a) => a.package == package);

  InstalledApp? find(String package) =>
      _apps.where((a) => a.package == package).firstOrNull;

  static final _file = RegExp(r'/waydroid\.([^/]+)\.desktop$');

  Future<void> refresh() async {
    final found = <InstalledApp>[];
    try {
      await for (final entry in paths.shortcuts.list(followLinks: false)) {
        final package = _file.firstMatch(entry.path)?.group(1);
        if (package == null || !AndroidApp.validPackage(package)) continue;
        final name = nameIn(
          await File(entry.path)
              .openRead(0, 16384)
              .transform(const Utf8Decoder(allowMalformed: true))
              .join(),
        );
        if (name == null) continue;
        final icon = File('${paths.icons.path}/$package.png');
        found.add(
          InstalledApp(
            name: name.isEmpty ? package.split('.').last : name,
            package: package,
            icon: await icon.exists() ? icon : null,
          ),
        );
      }
    } on FileSystemException {
      // No shortcuts yet, or one taken away while it was read: what was
      // found stands, and the next look puts it right.
    }
    found.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    String key(List<InstalledApp> l) =>
        l.map((a) => '${a.package}\t${a.name}\t${a.icon != null}').join('\n');
    if (key(found) == key(_apps)) return;
    _apps = List.unmodifiable(found);
    notifyListeners();
  }

  /// The app's name in a shortcut, or null for one that isn't to be shown.
  @visibleForTesting
  static String? nameIn(String shortcut) {
    String? name;
    var inEntry = false;
    for (final line in const LineSplitter().convert(shortcut)) {
      if (line.startsWith('[')) {
        if (inEntry) break;
        inEntry = line.trim() == '[Desktop Entry]';
      } else if (inEntry && line.startsWith('Name=')) {
        name = line.substring(5).trim();
      } else if (inEntry && line.trim() == 'NoDisplay=true') {
        return null;
      }
    }
    return name;
  }
}
