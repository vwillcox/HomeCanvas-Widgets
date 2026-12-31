import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:home_canvas/addons/addon_host.dart';
import 'package:home_canvas/dashboard/dashboard_model.dart';
import 'package:home_canvas/dashboard/dashboard_theme.dart';
import 'package:home_canvas/dashboard/widget_registry.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/android_apps/android_apps.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/android_apps/android_library.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/android_apps/android_session.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/android_apps/android_tile.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/android_apps/android_voice.dart';
import 'package:home_canvas/services/guest_screen.dart';

/// Stands in for the compositor and the button: a launch opens a window,
/// but for the first [ignored] of them.
class FakeScreen extends Fake implements GuestScreen {
  FakeScreen(this.waydroid);
  final FakeWaydroid waydroid;
  int ignored = 0;
  bool canSay = true;
  final calls = <String>[];

  @override
  Future<void> prepare() async => calls.add('prepare');
  @override
  Future<bool?> isOpen(String package) async => canSay
      ? waydroid.calls.where((c) => c == 'app launch $package').length > ignored
      : null;
  @override
  Future<void> show(String package) async => calls.add('show $package');
  @override
  Future<void> end() async => calls.add('end');
}

/// Stands in for `waydroid`, answering as 1.6.3's own source does.
class FakeWaydroid implements WaydroidRunner {
  bool installed = true;
  bool setUp = true;
  bool up = false;

  /// Whether a session started comes up, and whether one stopped goes.
  bool starts = true;
  bool stops = true;
  Set<String> apps = {'app.organicmaps', 'com.android.settings'};

  /// How many lists, as Android starts, have only some of its apps.
  int partial = 0;
  final calls = <String>[];
  Completer<void>? session;

  String _answer(List<String> a) {
    if (!installed) throw const ProcessException('waydroid', [], 'none', 2);
    calls.add(a.join(' '));
    if (!setUp) return 'Waydroid is not initialized, run "waydroid init"\n';
    switch (a.first) {
      case 'status':
        return up
            ? 'Session:\tRUNNING\nContainer:\tFROZEN\nVendor type:\tMAINLINE\n'
            : 'Session:\tSTOPPED\nVendor type:\tMAINLINE\n';
      case 'session':
        if (stops) {
          up = false;
          if (!(session?.isCompleted ?? true)) session!.complete();
        }
        return '';
      case 'app' when a[1] == 'list':
        return up
            ? [
                for (final p in partial-- > 0 ? {'com.android.settings'} : apps)
                  'Name: x\npackageName: $p\ncategories:\n\tandroid.intent.category.LAUNCHER\n',
              ].join()
            : '';
    }
    return '';
  }

  @override
  Future<String?> run(List<String> a, {required Duration timeout}) async =>
      _answer(a);

  @override
  Future<({Future<void> ended})> begin(List<String> a) async {
    _answer(a);
    session = Completer<void>();
    if (starts) {
      up = true;
    } else {
      session!.complete();
    }
    return (ended: session!.future);
  }
}

const maps = AndroidApp(name: 'Maps', package: 'app.organicmaps');

void main() {
  late FakeWaydroid fake;
  late FakeScreen screen;
  late AndroidSession session;

  setUp(() {
    fake = FakeWaydroid();
    screen = FakeScreen(fake);
    session = AndroidSession(
      runner: fake,
      lookAgain: const Duration(milliseconds: 1),
      startLimit: const Duration(milliseconds: 20),
      windowLook: const Duration(milliseconds: 1),
      screen: screen,
    );
  });
  tearDown(() => session.dispose());

  test('only a package name is ever handed to waydroid', () async {
    for (final good in ['app.organicmaps', 'com.a_b.C3', 'org.x.y.z']) {
      expect(AndroidApp.validPackage(good), isTrue, reason: good);
    }
    for (final bad in [
      '',
      'maps',
      '--help',
      '-v.x',
      'a.b;reboot',
      'a.b c',
      'a..b',
      'a.1b',
      'a.b\n',
      '../a.b',
      'a.${'b' * 300}',
    ]) {
      expect(AndroidApp.validPackage(bad), isFalse, reason: bad);
      await session.open(AndroidApp(name: 'x', package: bad));
      expect(session.problem, AndroidProblem.badPackage, reason: bad);
    }
    expect(fake.calls, isEmpty);
  });

  test('missing, not set up, stopped and running are told apart', () async {
    fake.installed = false;
    await session.refresh();
    expect(session.state, AndroidState.missing);
    fake
      ..installed = true
      ..setUp = false;
    await session.refresh();
    expect(session.state, AndroidState.notSetUp);
    fake.setUp = true;
    await session.refresh();
    expect(session.state, AndroidState.stopped);
    fake.up = true;
    await session.refresh();
    expect(session.state, AndroidState.running);
    expect(AndroidSession.read('Traceback'), isNull);
  });

  test('opening one with Android stopped starts it, and says so', () async {
    final seen = <AndroidState>[];
    final opening = <String?>{};
    session.addListener(() {
      seen.add(session.state);
      opening.add(session.opening);
    });
    await session.open(maps);
    expect(opening, contains('app.organicmaps'));
    expect(seen.toSet().toList(), [
      AndroidState.starting,
      AndroidState.running,
    ]);
    expect(session.problem, isNull);
    expect(session.opening, isNull);
    expect(fake.calls.where((c) => c.startsWith('app launch')), [
      'app launch app.organicmaps',
    ]);
  });

  test('an app taken but never shown is launched again', () async {
    screen.ignored = 1;
    await session.open(maps);
    expect(session.state, AndroidState.running);
    expect(session.problem, isNull);
    expect(
      fake.calls.where((c) => c == 'app launch app.organicmaps').length,
      2,
    );
    expect(screen.calls, ['prepare', 'show app.organicmaps']);
  });

  test('a list still filling as Android starts is looked at again', () async {
    fake.partial = 3;
    screen.ignored = 1;
    await session.open(maps);
    expect(session.problem, isNull);
    expect(session.state, AndroidState.running);
    expect(screen.calls.last, 'show app.organicmaps');
  });

  test('its window there is enough, whatever the list says', () async {
    fake.partial = 99;
    await session.open(maps);
    expect(session.problem, isNull);
    expect(screen.calls.last, 'show app.organicmaps');
  });

  test('one never listed after a cold start is said not to be there', () async {
    fake.apps = {'com.android.settings'};
    screen.ignored = 99;
    await session.open(maps);
    expect(session.problem, AndroidProblem.notInstalled);
    expect(fake.calls.where((c) => c == 'app list').length, 8);
  });

  test('one that never shows is said, and Android left up', () async {
    screen.ignored = 99;
    for (final up in [false, true]) {
      fake.up = up;
      fake.calls.clear();
      await session.open(maps);
      expect(session.state, AndroidState.running);
      expect(session.problem, AndroidProblem.didNotOpen);
      expect(session.opening, isNull);
      expect(
        fake.calls.where((c) => c == 'app launch app.organicmaps').length,
        AndroidSession.launches,
      );
    }
    expect(screen.calls, isNot(contains('show app.organicmaps')));
  });

  test('where nobody can say, it is launched into Android once up', () async {
    screen.canSay = false;
    await session.open(maps);
    expect(
      fake.calls.where((c) => c == 'app launch app.organicmaps').length,
      2,
    );
    await session.open(maps);
    expect(
      fake.calls.where((c) => c == 'app launch app.organicmaps').length,
      3,
    );
    expect(screen.calls.last, 'show app.organicmaps');
  });

  test('told to stop while an app opens in Android already up', () async {
    fake.up = true;
    screen.ignored = 99;
    final opened = session.open(maps);
    await pumpEventQueue(times: 5);
    expect(session.opening, 'app.organicmaps');
    expect(await session.stop(), isTrue);
    await opened;
    expect(session.state, AndroidState.stopped);
    expect(session.problem, isNull);
    expect(screen.calls.last, 'end');
  });

  test('one that never comes up is stopped, and said', () async {
    fake.starts = false;
    await session.open(maps);
    expect(session.state, AndroidState.stopped);
    expect(session.problem, AndroidProblem.didNotStart);
    expect(fake.calls.last, 'session stop');
  });

  test('told to stop while starting, it gives up quietly', () async {
    final opened = session.open(maps);
    await pumpEventQueue(times: 3);
    expect(session.state, AndroidState.starting);
    expect(await session.stop(), isTrue);
    await opened;
    expect(session.state, AndroidState.stopped);
    expect(session.problem, isNull);
    expect(fake.up, isFalse);
  });

  test('an app that is not there is not launched', () async {
    fake.up = true;
    await session.open(const AndroidApp(name: 'x', package: 'org.none.here'));
    expect(session.problem, AndroidProblem.notInstalled);
    expect(fake.calls.any((c) => c.startsWith('app launch')), isFalse);
    // One already listed is not looked for again.
    await session.open(maps);
    await session.open(maps);
    expect(session.problem, isNull);
    expect(fake.calls.where((c) => c == 'app list').length, 1);
  });

  test('stopped somewhere else, it is noticed', () async {
    await session.open(maps);
    fake.up = false;
    fake.session!.complete();
    await pumpEventQueue();
    expect(session.state, AndroidState.stopped);
  });

  testWidgets('it stops by itself, counted from the last app opened', (
    tester,
  ) async {
    fake.up = true;
    await session.open(maps, closeAfter: const Duration(minutes: 30));
    await tester.pump(const Duration(minutes: 20));
    await session.open(maps, closeAfter: const Duration(minutes: 30));
    await tester.pump(const Duration(minutes: 20));
    expect(session.state, AndroidState.running);
    await tester.pump(const Duration(minutes: 11));
    await tester.pump();
    expect(session.state, AndroidState.stopped);
    // And left on when that is what was asked.
    fake.up = true;
    await session.open(maps);
    await tester.pump(const Duration(hours: 5));
    expect(fake.up, isTrue);
  });

  test('the voice turns it off, and only while it is up', () async {
    final voice = AndroidVoice(session);
    expect(voice.ready, isFalse);
    await session.open(maps);
    expect(voice.ready, isTrue);
    fake.stops = false;
    expect(await voice.setPower(false), "Android didn't stop.");
    expect(session.problem, AndroidProblem.didNotStop);
    fake.stops = true;
    expect(await voice.setPower(false), isNull);
    expect(session.state, AndroidState.stopped);
    expect(voice, isA<Switchable>());
  });

  group('the tile', () {
    Future<void> show(
      WidgetTester tester, {
      Size size = const Size(460, 250),
      int apps = 2,
      DashboardTheme? theme,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox.fromSize(
                size: size,
                child: AndroidTile(
                  session: session,
                  library: AndroidLibrary(
                    AndroidPaths(data: '/nowhere', cache: '/nowhere'),
                  ),
                  w: DashboardWidgetContext(
                    config: DashboardWidgetConfig(
                      id: 'a',
                      type: 'android_apps',
                      x: 0,
                      y: 0,
                      width: 3,
                      height: 2,
                      options: {
                        'apps': [
                          {
                            'name': 'Maps',
                            'package': 'app.organicmaps',
                            'glyph': '🗺️',
                          },
                          for (var i = 1; i < apps; i++)
                            {'name': '', 'package': 'org.example.app$i'},
                          {'name': 'Half filled in', 'package': ' '},
                        ].take(apps == 0 ? 0 : apps + 1).toList(),
                      },
                    ),
                    theme: theme ?? kBuiltInThemes.first,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('says what is missing', (tester) async {
      fake.installed = false;
      await show(tester);
      expect(find.textContaining('isn’t installed'), findsOneWidget);
      fake
        ..installed = true
        ..setUp = false;
      await session.refresh();
      await tester.pump();
      expect(find.textContaining('waydroid init'), findsOneWidget);
      fake.setUp = true;
      await session.refresh();
      await show(tester, apps: 0);
      expect(find.textContaining('No Android apps yet'), findsOneWidget);
    });

    testWidgets('a touch opens; stopping takes two', (tester) async {
      await show(tester);
      expect(find.text('Stopped'), findsOneWidget);
      expect(find.text('Half filled in'), findsNothing);
      expect(find.text('app1'), findsOneWidget);
      await tester.tap(find.text('Maps'));
      await tester.pump();
      expect(find.text('Starting…'), findsOneWidget);
      expect(find.text('Opening…'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 5));
      await tester.pump();
      expect(find.text('Running · Stop'), findsOneWidget);

      await tester.tap(find.text('Running · Stop'));
      await tester.pump();
      expect(find.text('Touch again to stop'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      expect(find.text('Running · Stop'), findsOneWidget);
      expect(fake.up, isTrue);

      await tester.tap(find.text('Running · Stop'));
      await tester.pump();
      await tester.tap(find.text('Touch again to stop'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Stopped'), findsOneWidget);
      expect(fake.up, isFalse);
    });

    testWidgets('fits whatever tile and theme it is given', (tester) async {
      tester.view
        ..physicalSize = const Size(1920, 1200)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      fake.up = true;
      await session.refresh();
      for (final size in const [
        Size(134, 109),
        Size(292, 109),
        Size(134, 244),
        Size(450, 244),
        Size(1884, 109),
        Size(134, 1064),
        Size(1884, 1064),
      ]) {
        for (final n in [1, 3, 12]) {
          for (final theme in kBuiltInThemes) {
            await show(tester, size: size, apps: n, theme: theme);
            expect(tester.takeException(), isNull, reason: '$size, $n apps');
          }
        }
      }
    });
  });

  test('it is described for the editor', () {
    expect(widgetTypes.single.type, 'android_apps');
    expect(androidAppsWidgetType.options.map((o) => o.key), [
      'apps',
      'show',
      'closeAfter',
    ]);
  });
}
