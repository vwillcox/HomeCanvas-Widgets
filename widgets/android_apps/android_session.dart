import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:home_canvas/services/guest_screen.dart';

/// One app somebody chose for the tile.
class AndroidApp {
  const AndroidApp({
    required this.name,
    required this.package,
    this.glyph = '',
    this.icon,
  });

  final String name;
  final String package;

  /// An emoji to draw for it, or empty for its first letter.
  final String glyph;

  /// Its own icon, drawn when it has no [glyph].
  final File? icon;

  /// An Android package name: two or more parts with dots between, each
  /// starting with a letter. It is handed to a program as an argument, so
  /// anything else — above all what starts with a dash — is refused.
  static final _package = RegExp(
    r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$',
  );

  static bool validPackage(String package) =>
      package.length <= 255 && _package.hasMatch(package);

  /// Null for a row still being filled in: no package yet.
  static AndroidApp? fromRow(Map<String, dynamic> row, {File? icon}) {
    final package = '${row['package'] ?? ''}'.trim();
    if (package.isEmpty) return null;
    final name = '${row['name'] ?? ''}'.trim();
    return AndroidApp(
      name: name.isEmpty ? package.split('.').last : name,
      package: package,
      glyph: '${row['glyph'] ?? ''}'.trim(),
      icon: icon,
    );
  }
}

/// How `waydroid` is run, so that the tests need none.
abstract class WaydroidRunner {
  /// Runs it to the end and returns what it printed, or null when it took
  /// longer than [timeout] and was ended. Throws a [ProcessException] when
  /// it isn't installed.
  Future<String?> run(List<String> arguments, {required Duration timeout});

  /// Starts it and returns at once. [ended] completes when it exits.
  Future<({Future<void> ended})> begin(List<String> arguments);
}

class SystemWaydroid implements WaydroidRunner {
  const SystemWaydroid();

  @override
  Future<String?> run(
    List<String> arguments, {
    required Duration timeout,
  }) async {
    final process = await Process.start('waydroid', arguments);
    unawaited(process.stderr.drain<void>());
    final printed = process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    var late = false;
    await process.exitCode.timeout(
      timeout,
      onTimeout: () {
        late = true;
        process.kill();
        return -1;
      },
    );
    return late ? null : printed;
  }

  @override
  Future<({Future<void> ended})> begin(List<String> arguments) async {
    final process = await Process.start('waydroid', arguments);
    unawaited(process.stdout.drain<void>());
    unawaited(process.stderr.drain<void>());
    return (ended: process.exitCode.then((_) {}));
  }
}

enum AndroidState {
  /// Not asked yet.
  unknown,

  /// No `waydroid` on the panel.
  missing,

  /// Installed, but `waydroid init` was never run.
  notSetUp,
  stopped,
  starting,
  running,
  stopping,
}

enum AndroidProblem {
  badPackage,
  notInstalled,
  didNotStart,

  /// Android is up, but the app's window never came.
  didNotOpen,
  didNotStop,
}

/// Android on the panel: whether it is up, opening apps in it, and stopping
/// it. One for the whole panel, however many tiles show it.
///
/// `waydroid app launch` with Android stopped starts it, opens the app once
/// it is up, and then stays running for as long as Android does: that
/// process *is* the session. So it is started and left, never waited for.
/// Being a child of the kiosk, it ends when the kiosk is restarted.
class AndroidSession extends ChangeNotifier {
  AndroidSession({
    this.runner = const SystemWaydroid(),
    this.lookAgain = const Duration(seconds: 3),
    this.startLimit = const Duration(minutes: 3),
    this.windowLook = const Duration(seconds: 1),
    this.screenLook = const Duration(milliseconds: 250),
    this._screen,
  });

  static AndroidSession instance = AndroidSession();

  final WaydroidRunner runner;

  /// How long between looks while Android starts, and when to give up.
  final Duration lookAgain;
  final Duration startLimit;

  /// How long between looks for an app's window once it is launched.
  final Duration windowLook;

  /// How often the screen is put back as Android starts with nothing to show.
  final Duration screenLook;

  /// How many looks a launch is given, and how many launches an app is.
  static const int looks = 8;
  static const int launches = 3;

  /// How many looks at a list without the app in it, as Android starts,
  /// before it is taken not to be installed: the list fills as it comes up.
  static const int listings = 8;

  final GuestScreen? _screen;

  /// Puts the app in front, with the button that leads back over it.
  GuestScreen get screen => _screen ?? GuestScreen.instance;

  AndroidState _state = AndroidState.unknown;
  AndroidState get state => _state;

  AndroidProblem? _problem;
  AndroidProblem? get problem => _problem;

  /// The package being opened, until its window is there.
  String? _opening;
  String? get opening => _opening;

  Set<String> _installed = const {};
  Timer? _closeTimer;
  bool _busy = false;

  /// Told to stop while still opening something.
  bool _giveUp = false;

  bool get isUp =>
      _state == AndroidState.running || _state == AndroidState.starting;

  void _set(AndroidState state, {AndroidProblem? problem}) {
    if (state == _state && problem == _problem) return;
    _state = state;
    _problem = problem;
    if (state != AndroidState.running && state != AndroidState.starting) {
      _installed = const {};
      if (state != AndroidState.stopping) {
        _closeTimer?.cancel();
        unawaited(screen.end());
      }
    }
    notifyListeners();
  }

  /// Asks how Android is. Left alone while it is being started or stopped,
  /// which see to that themselves.
  Future<void> refresh() async {
    if (_busy) return;
    final now = await _ask();
    if (_busy || now == null) return;
    _set(now, problem: now == _state ? _problem : null);
  }

  Future<AndroidState?> _ask() async {
    try {
      final said = await runner.run(const [
        'status',
      ], timeout: const Duration(seconds: 15));
      return said == null ? null : read(said);
    } on ProcessException {
      return AndroidState.missing;
    }
  }

  /// What `waydroid status` said. A frozen container is Android asleep,
  /// which opening an app wakes: running, as far as anyone here minds.
  @visibleForTesting
  static AndroidState? read(String said) {
    if (said.contains('not initialized')) return AndroidState.notSetUp;
    final session = RegExp(
      r'^Session:\s*(\w+)',
      multiLine: true,
    ).firstMatch(said);
    return switch (session?.group(1)) {
      'RUNNING' => AndroidState.running,
      'STOPPED' => AndroidState.stopped,
      _ => null,
    };
  }

  /// The packages `waydroid app list` named. Empty until Android is up.
  Future<Set<String>> _list(Duration timeout) async {
    final said = await runner.run(const ['app', 'list'], timeout: timeout);
    return {
      for (final m in RegExp(
        r'^packageName:\s*(\S+)',
        multiLine: true,
      ).allMatches(said ?? ''))
        m.group(1)!,
    };
  }

  /// Opens [app] full screen, starting Android first if it is stopped.
  /// Android is stopped again [closeAfter] from now, unless another app is
  /// opened in the meantime; null leaves it on.
  Future<void> open(AndroidApp app, {Duration? closeAfter}) async {
    if (_busy) return;
    if (!AndroidApp.validPackage(app.package)) {
      _problem = AndroidProblem.badPackage;
      notifyListeners();
      return;
    }
    _busy = true;
    _giveUp = false;
    try {
      final now = await _ask();
      switch (now) {
        case AndroidState.missing || AndroidState.notSetUp:
          _set(now!);
        case AndroidState.running:
          await _openInRunning(app, closeAfter);
        default:
          await _startWith(app, closeAfter);
      }
    } on ProcessException {
      _set(AndroidState.missing);
    } finally {
      _busy = false;
      if (_opening != null) {
        _opening = null;
        notifyListeners();
      }
    }
    // Asked for while an app was being opened in Android already up.
    if (_giveUp && _state == AndroidState.running) await stop();
  }

  Future<void> _openInRunning(AndroidApp app, Duration? closeAfter) async {
    // Waydroid says nothing about an app that isn't there, so look. Only
    // for one not seen before: each look is a second on a Pi.
    if (!_installed.contains(app.package)) {
      _installed = await _list(const Duration(seconds: 15));
      if (_installed.isNotEmpty && !_installed.contains(app.package)) {
        _set(AndroidState.running, problem: AndroidProblem.notInstalled);
        return;
      }
    }
    _closeIn(closeAfter);
    _opening = app.package;
    notifyListeners();
    await screen.prepare();
    _set(AndroidState.running, problem: await _bringUp(app));
  }

  /// Launches [app] and waits for its window, and launches it again when
  /// none comes: an app asked for just as Android finishes starting is
  /// sometimes taken and never shown. [launched] when that was done already.
  Future<AndroidProblem?> _bringUp(
    AndroidApp app, {
    bool launched = false,
  }) async {
    for (var i = 0; i < launches && !_giveUp; i++) {
      if (i > 0 || !launched) {
        await runner.run([
          'app',
          'launch',
          app.package,
        ], timeout: const Duration(seconds: 30));
      }
      for (var look = 0; look < looks && !_giveUp; look++) {
        final open = await screen.isOpen(app.package);
        if (open ?? false) {
          await screen.show(app.package);
          return null;
        }
        await Future<void>.delayed(windowLook);
        if (open == null) {
          // Nobody can say. One launch into Android already up is enough.
          if (i == 0 && launched) break;
          await screen.show(app.package);
          return null;
        }
      }
    }
    return _giveUp ? null : AndroidProblem.didNotOpen;
  }

  Future<void> _startWith(AndroidApp app, Duration? closeAfter) async {
    _opening = app.package;
    _set(AndroidState.starting);
    await screen.prepare();
    final session = await runner.begin(['app', 'launch', app.package]);
    var ended = false;
    unawaited(
      session.ended.then((_) {
        ended = true;
        // Stopped from somewhere else, once it was up.
        if (!_busy) unawaited(refresh());
      }),
    );
    final tries = startLimit.inMilliseconds ~/ lookAgain.inMilliseconds;
    var without = 0;
    for (var i = 0; i < tries && !ended && !_giveUp; i++) {
      await Future<void>.delayed(lookAgain);
      if (ended) break;
      _installed = await _list(const Duration(seconds: 30));
      if (_installed.isEmpty || _giveUp) continue;
      final there =
          _installed.contains(app.package) ||
          (await screen.isOpen(app.package) ?? false);
      if (!there && ++without < listings) continue;
      _closeIn(closeAfter);
      final problem = there
          ? await _bringUp(app, launched: true)
          : AndroidProblem.notInstalled;
      if (ended || _giveUp) break;
      _opening = null;
      _set(AndroidState.running, problem: problem);
      return;
    }
    // Whatever half-started is not left holding memory, or the screen.
    await runner.run(const [
      'session',
      'stop',
    ], timeout: const Duration(seconds: 30));
    _set(
      AndroidState.stopped,
      problem: _giveUp ? null : AndroidProblem.didNotStart,
    );
  }

  void _closeIn(Duration? after) {
    _closeTimer?.cancel();
    _closeTimer = after == null
        ? null
        : Timer(after, () {
            // Not from under an app being installed.
            if (_held > 0) return _closeIn(const Duration(minutes: 5));
            unawaited(stop());
          });
  }

  int _held = 0;

  /// Runs [work] with Android up, starting it first if need be, with
  /// nothing on the screen; Android started for it is stopped again
  /// [idle] after. False when it did not start, or is in the middle of
  /// starting or stopping.
  Future<bool> whileUp(
    Future<void> Function() work, {
    Duration idle = const Duration(minutes: 10),
  }) async {
    if (_busy) return false;
    _busy = true;
    _giveUp = false;
    try {
      final now = await _ask();
      switch (now) {
        case AndroidState.missing || AndroidState.notSetUp:
          _set(now!);
          return false;
        case AndroidState.running:
          _set(AndroidState.running);
        default:
          if (!await _startAlone()) return false;
          _closeIn(idle);
      }
    } on ProcessException {
      _set(AndroidState.missing);
      return false;
    } finally {
      _busy = false;
    }
    _held++;
    try {
      await work();
    } finally {
      _held--;
      // What is installed may have changed: asked for again when needed.
      _installed = const {};
    }
    return true;
  }

  Future<bool> _startAlone() async {
    _set(AndroidState.starting);
    // Coming up, Android opens a window for an instant. Without this it is
    // beside the kiosk; with it, the screen is left on an empty workspace.
    await screen.prepare();
    final until = Stopwatch()..start();
    var upAt = startLimit;
    var looking = false;
    Timer.periodic(screenLook, (timer) async {
      if (until.elapsed > upAt + screenLook * 20 || _opening != null) {
        return timer.cancel();
      }
      if (looking) return;
      looking = true;
      await screen.end();
      looking = false;
    });
    final session = await runner.begin(const ['session', 'start']);
    var ended = false;
    unawaited(
      session.ended.then((_) {
        ended = true;
        if (!_busy) unawaited(refresh());
      }),
    );
    final tries = startLimit.inMilliseconds ~/ lookAgain.inMilliseconds;
    for (var i = 0; i < tries && !ended && !_giveUp; i++) {
      await Future<void>.delayed(lookAgain);
      if (ended) break;
      if ((await _list(const Duration(seconds: 30))).isEmpty) continue;
      if (ended || _giveUp) break;
      upAt = until.elapsed;
      _set(AndroidState.running);
      return true;
    }
    upAt = until.elapsed;
    await runner.run(const [
      'session',
      'stop',
    ], timeout: const Duration(seconds: 30));
    _set(
      AndroidState.stopped,
      problem: _giveUp ? null : AndroidProblem.didNotStart,
    );
    return false;
  }

  /// Shows Android's own page about [package], where it can be uninstalled,
  /// with the button back over it. False when it didn't come.
  Future<bool> showDetails(String package) async {
    await screen.prepare();
    await runner.run([
      'app',
      'intent',
      'android.settings.APPLICATION_DETAILS_SETTINGS',
      'package:$package',
    ], timeout: const Duration(seconds: 30));
    for (var look = 0; look < looks; look++) {
      if (await screen.isOpen(_settings) ?? true) {
        await screen.show(_settings);
        return true;
      }
      await Future<void>.delayed(windowLook);
    }
    return false;
  }

  static const _settings = 'com.android.settings';

  /// The packages installed now, with Android up.
  Future<Set<String>> packages() => _list(const Duration(seconds: 15));

  /// Stops Android and every app in it, which gives back its memory and
  /// takes its window off the screen. False when it would not.
  Future<bool> stop() async {
    if (_opening != null || (_busy && _state == AndroidState.starting)) {
      return _giveUp = true;
    }
    if (_busy) return false;
    _busy = true;
    try {
      _set(AndroidState.stopping);
      await runner.run(const [
        'session',
        'stop',
      ], timeout: const Duration(seconds: 30));
      final now = await _ask() ?? AndroidState.running;
      final still = now == AndroidState.running;
      _set(now, problem: still ? AndroidProblem.didNotStop : null);
      return !still;
    } on ProcessException {
      _set(AndroidState.missing);
      return true;
    } finally {
      _busy = false;
    }
  }

  @override
  void dispose() {
    _closeTimer?.cancel();
    super.dispose();
  }
}
