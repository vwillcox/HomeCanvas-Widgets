import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'package:home_canvas/l10n/l10n.dart';

import 'android_apk.dart';
import 'android_library.dart';
import 'android_session.dart';

/// F-Droid, the shop of free and open-source apps: the one release of it
/// this add-on gets, known by its checksum. Once installed it keeps itself
/// and what comes from it up to date, and checks both.
class FDroid {
  static const package = 'org.fdroid.fdroid';

  /// 2.0.3, signed with F-Droid's own key (43238d51…c9ccab).
  static const sha256 =
      'dac55a0d17b1edf7e7286b48cfbd70c7c52fbb32a00af062c68830a437c47959';
  static const size = 12774751;

  /// Releases move from one to the other as newer ones come.
  static final places = [
    Uri.parse('https://f-droid.org/repo/org.fdroid.fdroid_2000053.apk'),
    Uri.parse('https://f-droid.org/archive/org.fdroid.fdroid_2000053.apk'),
  ];
}

enum InstallStep {
  idle,
  fetching,
  receiving,
  starting,
  installing,
  removing,

  /// Android's own page about the app is up on the panel.
  asking,
}

/// Puts apps into Android and takes them out: an APK sent to the panel, or
/// F-Droid. One at a time.
class AndroidInstaller extends ChangeNotifier {
  AndroidInstaller({
    required this.session,
    required this.library,
    this.lookAgain = const Duration(seconds: 2),
    this.fetch = _fetch,
    Set<String>? abis,
  }) : abis = abis ?? _ownAbis();

  static AndroidInstaller instance = AndroidInstaller(
    session: AndroidSession.instance,
    library: AndroidLibrary.instance,
  );

  final AndroidSession session;
  final AndroidLibrary library;
  final Duration lookAgain;

  /// Downloads the first of some addresses that has it into a file.
  final Future<void> Function(List<Uri> places, File into, int limit) fetch;

  /// The processors' code this panel runs; empty when that isn't known.
  final Set<String> abis;

  /// The biggest APK taken.
  static const int limit = 2 << 30;

  /// How many looks Android is given to list an app it was handed.
  static const int looks = 15;

  /// How many looks somebody is given to say yes on the panel.
  static const int patience = 45;

  InstallStep _step = InstallStep.idle;
  InstallStep get step => _step;
  bool get busy => _step != InstallStep.idle;

  String? _problem;
  String? get problem => _problem;

  /// What was last done, to say so.
  String? _done;
  String? get done => _done;

  static Set<String> _ownAbis() => Platform.version.contains('linux_arm64')
      ? const {'arm64-v8a', 'armeabi-v7a', 'armeabi'}
      : const {};

  /// What it is doing, for the page and Settings; null while idle.
  String? get doing => switch (_step) {
    InstallStep.idle => null,
    InstallStep.fetching => tr(
      'widget.android_apps.fetching',
      'Getting F-Droid…',
    ),
    InstallStep.receiving => tr(
      'widget.android_apps.receiving',
      'Receiving the app…',
    ),
    InstallStep.starting => tr(
      'widget.android_apps.startingAndroid',
      'Starting Android…',
    ),
    InstallStep.installing => tr(
      'widget.android_apps.installing',
      'Installing…',
    ),
    InstallStep.removing => tr('widget.android_apps.removing', 'Removing…'),
    InstallStep.asking => tr(
      'widget.android_apps.asking',
      'Look at the panel: touch Uninstall there, then OK.',
    ),
  };

  void _at(InstallStep step) {
    _step = step;
    notifyListeners();
  }

  /// Whether it began; what went wrong after that is in [problem].
  bool _begin(InstallStep step) {
    if (busy) return false;
    _problem = null;
    _done = null;
    _at(step);
    return true;
  }

  Future<File> _place() async {
    final dir = library.paths.waiting;
    await dir.create(recursive: true);
    return File('${dir.path}/app.apk');
  }

  /// Takes away what a panel switched off halfway left waiting.
  Future<void> tidy() async {
    try {
      await library.paths.waiting.delete(recursive: true);
    } on FileSystemException {
      // Nothing was.
    }
  }

  /// Installs the APK in [bytes]. Completes with whether it was taken in,
  /// once it has all arrived; [finished] with the rest of it.
  Future<({bool taken, Future<void> finished})> receive(
    Stream<List<int>> bytes,
  ) async {
    if (!_begin(InstallStep.receiving)) {
      return (taken: false, finished: Future<void>.value());
    }
    final File file;
    try {
      file = await _place();
      final out = file.openWrite();
      var got = 0;
      try {
        await out.addStream(
          bytes.map((b) {
            got += b.length;
            if (got > limit) throw const _TooBig();
            return b;
          }),
        );
      } finally {
        await out.close();
      }
    } catch (e) {
      debugPrint('Android apps: an APK did not arrive: $e');
      await _end(
        e is _TooBig
            ? tr(
                'widget.android_apps.tooBig',
                'That file is over 2 GB, which is more than the panel takes.',
              )
            : tr(
                'widget.android_apps.didNotArrive',
                'The app didn’t arrive whole. Try sending it again.',
              ),
      );
      return (taken: false, finished: Future<void>.value());
    }
    return (taken: true, finished: _install(file));
  }

  /// Downloads F-Droid, checks it is the one this add-on knows, and
  /// installs it.
  Future<void> getFDroid() async {
    if (!_begin(InstallStep.fetching)) return;
    final File file;
    try {
      file = await _place();
      await fetch(FDroid.places, file, FDroid.size);
      final sum = await sha256.bind(file.openRead()).first;
      if ('$sum' != FDroid.sha256) throw const FormatException('checksum');
    } catch (e) {
      debugPrint('Android apps: F-Droid: $e');
      await _end(
        tr(
          'widget.android_apps.noFDroid',
          'F-Droid couldn’t be downloaded. Try again later, or get it from '
              'f-droid.org and send the file here.',
        ),
      );
      return;
    }
    await _install(file);
  }

  Future<void> _end(String? problem) async {
    await tidy();
    _problem = problem;
    _at(InstallStep.idle);
  }

  Future<void> _install(File file) async {
    String? problem;
    try {
      final apk = await ApkInfo.read(file);
      problem = _refused(apk);
      if (problem == null) {
        _at(InstallStep.starting);
        final up = await session.whileUp(() async {
          _at(InstallStep.installing);
          problem = await _give(file, apk);
        });
        if (!up) problem = _notUp;
      }
    } on ApkException catch (e) {
      problem = switch (e.problem) {
        ApkProblem.notApk => tr(
          'widget.android_apps.notApk',
          'That isn’t an Android app. The file’s name should end in .apk.',
        ),
        ApkProblem.inParts => tr(
          'widget.android_apps.inParts',
          'That app comes in parts (.xapk, .apkm or a split APK), which can’t '
              'be installed here. Look for a single APK of it.',
        ),
      };
    } catch (e) {
      debugPrint('Android apps: installing: $e');
      problem = _notTaken;
    }
    await _end(problem);
  }

  static String get _notUp => tr(
    'widget.android_apps.notUp',
    'Android didn’t start, or is busy. Try again in a minute.',
  );

  static String get _notTaken => tr(
    'widget.android_apps.notTaken',
    'Android didn’t take the app. It may be damaged, or made for another kind '
        'of device.',
  );

  String? _refused(ApkInfo apk) {
    if (!AndroidApp.validPackage(apk.package)) return _notTaken;
    if (abis.isNotEmpty &&
        apk.abis.isNotEmpty &&
        apk.abis.intersection(abis).isEmpty) {
      return tr(
        'widget.android_apps.wrongProcessor',
        'That app is made for another kind of processor ({kinds}). Look for '
            'an arm64-v8a or universal APK.',
        {'kinds': (apk.abis.toList()..sort()).join(', ')},
      );
    }
    return null;
  }

  /// Hands [file] to Android and waits for the app to be there.
  Future<String?> _give(File file, ApkInfo apk) async {
    final sdk = int.tryParse(
      (await session.runner.run(const [
                'prop',
                'get',
                'ro.build.version.sdk',
              ], timeout: const Duration(seconds: 15)) ??
              '')
          .trim(),
    );
    if (sdk != null && apk.minSdk > sdk) {
      return tr(
        'widget.android_apps.tooNew',
        'That app needs a newer Android than this panel has. Look for an '
            'older version of it.',
      );
    }
    final before = (await session.packages()).contains(apk.package);
    final said = await session.runner.run([
      'app',
      'install',
      file.path,
    ], timeout: const Duration(minutes: 5));
    if (said == null) return _notTaken;
    for (var i = 0; i < looks; i++) {
      if ((await session.packages()).contains(apk.package)) {
        await _settle(apk.package);
        final name = library.find(apk.package)?.name ?? apk.package;
        // Android takes no newer copy signed by somebody else, and
        // Waydroid doesn't pass that on: it can't be told apart here.
        _done = before
            ? tr(
                'widget.android_apps.updated',
                '{name} was here already, and Android was given this copy '
                    '({version}). If the app hasn’t changed, remove it and '
                    'send it again.',
                {'name': name, 'version': apk.version},
              )
            : tr('widget.android_apps.installedApp', '{name} is installed.', {
                'name': name,
              });
        return null;
      }
      await Future<void>.delayed(lookAgain);
    }
    return _notTaken;
  }

  /// Waits for Waydroid to write an app's shortcut.
  Future<void> _settle(String package) async {
    for (var i = 0; i < looks; i++) {
      await library.refresh();
      if (library.has(package)) return;
      await Future<void>.delayed(lookAgain);
    }
  }

  /// Whether an app's shortcut goes, within so many looks.
  Future<bool> _gone(String package, int looks) async {
    for (var i = 0; i < looks; i++) {
      await Future<void>.delayed(lookAgain);
      await library.refresh();
      if (!library.has(package)) return true;
    }
    return false;
  }

  /// Takes [package] out of Android, with all it kept. Only an app that
  /// somebody installed: what came with Android stays.
  Future<void> remove(String package) async {
    final app = library.find(package);
    if (app == null || !_begin(InstallStep.removing)) return;
    String? problem;
    try {
      final up = await session.whileUp(() async {
        await session.runner.run([
          'app',
          'remove',
          package,
        ], timeout: const Duration(minutes: 1));
        // Waydroid's own way is refused by Android 13, without a word of it
        // here. Then Android asks on the panel, as it would on a phone.
        var gone = await _gone(package, 2);
        if (!gone && await session.showDetails(package)) {
          _at(InstallStep.asking);
          gone = await _gone(package, patience);
          if (gone) await session.screen.home();
        }
        if (gone) {
          _done = tr('widget.android_apps.removedApp', '{name} is removed.', {
            'name': app.name,
          });
        } else {
          problem = tr(
            'widget.android_apps.notRemoved',
            '{name} is still there. To remove it, touch Uninstall on the '
                'panel when Android shows it.',
            {'name': app.name},
          );
        }
      });
      if (!up) problem = _notUp;
    } catch (e) {
      debugPrint('Android apps: removing: $e');
      problem = _notUp;
    }
    await _end(problem);
  }

  static Future<void> _fetch(List<Uri> places, File into, int limit) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..userAgent = 'HomeCanvas';
    try {
      for (final place in places) {
        final request = await client.getUrl(place);
        final response = await request.close().timeout(
          const Duration(seconds: 30),
        );
        if (response.statusCode != HttpStatus.ok) {
          await response.drain<void>();
          continue;
        }
        final out = into.openWrite();
        var got = 0;
        try {
          await out.addStream(
            response.timeout(const Duration(seconds: 30)).map((b) {
              got += b.length;
              if (got > limit) throw const _TooBig();
              return b;
            }),
          );
        } finally {
          await out.close();
        }
        return;
      }
      throw const HttpException('nowhere has it');
    } finally {
      client.close(force: true);
    }
  }
}

class _TooBig implements Exception {
  const _TooBig();
}
