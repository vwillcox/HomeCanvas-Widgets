import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:home_canvas/dashboard/dashboard_model.dart';
import 'package:home_canvas/dashboard/dashboard_theme.dart';
import 'package:home_canvas/dashboard/widget_registry.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/android_apps/android_apk.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/android_apps/android_installer.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/android_apps/android_library.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/android_apps/android_pages.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/android_apps/android_session.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/android_apps/android_settings.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/android_apps/android_tile.dart';
import 'package:home_canvas/services/guest_screen.dart';

List<int> u16(int v) => [v & 255, v >> 8 & 255];
List<int> u32(int v) => [...u16(v & 0xffff), ...u16(v >> 16 & 0xffff)];

/// A manifest as Android's own tools write one, with as much in it as is
/// read here.
Uint8List manifest({
  String package = 'org.example.app',
  int minSdk = 24,
  String? split,
  bool asUtf8 = false,
}) {
  // The first two have resource ids, as attributes of Android's own do.
  final strings = [
    'versionName', 'minSdkVersion', 'package', 'split', //
    'manifest', 'uses-sdk', '1.2é', package, split ?? '',
  ];
  final data = <int>[], offsets = <int>[];
  for (final s in strings) {
    offsets.addAll(u32(data.length));
    if (asUtf8) {
      final b = utf8.encode(s);
      data.addAll([s.length, b.length, ...b, 0]);
    } else {
      data.addAll([
        ...u16(s.length),
        for (final c in s.codeUnits) ...u16(c),
        ...u16(0),
      ]);
    }
  }
  while (data.length % 4 != 0) {
    data.add(0);
  }
  final pool = [
    ...u16(1), ...u16(28), ...u32(28 + offsets.length + data.length), //
    ...u32(strings.length), ...u32(0), ...u32(asUtf8 ? 0x100 : 0),
    ...u32(28 + offsets.length), ...u32(0), ...offsets, ...data,
  ];
  final ids = [
    ...u16(0x180), ...u16(8), ...u32(16), //
    ...u32(0x0101021c), ...u32(0x0101020c),
  ];
  List<int> attribute(int name, int kind, int value) => [
    ...u32(0xffffffff), ...u32(name), ...u32(kind == 3 ? value : 0xffffffff), //
    ...u16(8), 0, kind, ...u32(value),
  ];
  List<int> element(int name, List<List<int>> attributes) => [
    ...u16(0x102), ...u16(16), ...u32(36 + attributes.length * 20), //
    ...u32(1), ...u32(0xffffffff), ...u32(0xffffffff), ...u32(name),
    ...u16(20), ...u16(20), ...u16(attributes.length), ...u16(0), ...u16(0),
    ...u16(0), ...attributes.expand((a) => a),
  ];
  final body = [
    ...pool,
    ...ids,
    ...element(4, [
      attribute(0, 3, 6),
      attribute(2, 3, 7),
      if (split != null) attribute(3, 3, 8),
    ]),
    ...element(5, [attribute(1, 0x10, minSdk)]),
  ];
  return Uint8List.fromList([
    ...u16(3), ...u16(8), ...u32(8 + body.length), ...body, //
  ]);
}

/// A ZIP of [files]. Checksums are left at nothing: nobody here reads them.
Uint8List zip(Map<String, List<int>> files) {
  final out = <int>[], directory = <int>[];
  files.forEach((name, bytes) {
    final packed = ZLibEncoder(raw: true).convert(bytes);
    final n = utf8.encode(name);
    final common = [
      ...u16(20), ...u16(0), ...u16(8), ...u32(0), ...u32(0), //
      ...u32(packed.length), ...u32(bytes.length), ...u16(n.length), ...u16(0),
    ];
    directory.addAll([
      ...u32(0x02014b50), ...u16(20), ...common, ...u16(0), ...u16(0), //
      ...u16(0), ...u32(0), ...u32(out.length), ...n,
    ]);
    out.addAll([...u32(0x04034b50), ...common, ...n, ...packed]);
  });
  return Uint8List.fromList([
    ...out, ...directory, ...u32(0x06054b50), ...u32(0), //
    ...u16(files.length), ...u16(files.length), ...u32(directory.length),
    ...u32(out.length), ...u16(0),
  ]);
}

Uint8List apk({
  String package = 'org.example.app',
  int minSdk = 24,
  String? split,
  List<String> abis = const [],
  bool asUtf8 = false,
}) => zip({
  'classes.dex': List.filled(5000, 7),
  'AndroidManifest.xml': manifest(
    package: package,
    minSdk: minSdk,
    split: split,
    asUtf8: asUtf8,
  ),
  for (final a in abis) 'lib/$a/libx.so': [1, 2, 3],
});

class _Screen extends Fake implements GuestScreen {
  final calls = <String>[];
  @override
  Future<void> prepare() async => calls.add('prepare');
  @override
  Future<bool?> isOpen(String package) async => true;
  @override
  Future<void> show(String package) async => calls.add('show $package');
  @override
  Future<void> home() async => calls.add('home');
  @override
  Future<void> end() async => calls.add('end');
}

/// Stands in for `waydroid`, and writes shortcuts as it does. It says
/// nothing when it refuses an app, as it does.
class _Waydroid implements WaydroidRunner {
  _Waydroid(this.paths);
  final AndroidPaths paths;
  bool up = false;
  bool starts = true;
  bool refuses = false;

  /// Android 13: `app remove` does nothing, and says nothing here. Its own
  /// page takes the app away if somebody touches Uninstall.
  bool removes = false;
  bool touched = true;
  final apps = {'com.android.settings'};
  final calls = <String>[];
  Uint8List? given;
  Completer<void>? hold;

  void shortcut(String package, {String? name, bool hidden = false}) {
    paths.shortcuts.createSync(recursive: true);
    paths.icons.createSync(recursive: true);
    File('${paths.icons.path}/$package.png').writeAsBytesSync(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
      ),
    );
    File('${paths.shortcuts.path}/waydroid.$package.desktop').writeAsStringSync(
      '[Desktop Entry]\nType=Application\nName=${name ?? package}\n'
      '${hidden ? 'NoDisplay=true\n' : ''}'
      '\n[Desktop Action app-settings]\nName=App Settings\n',
    );
  }

  @override
  Future<String?> run(List<String> a, {required Duration timeout}) async {
    calls.add(a.take(2).join(' '));
    switch (a.first) {
      case 'status':
        return 'Session:\t${up ? 'RUNNING' : 'STOPPED'}\n';
      case 'session':
        up = false;
      case 'prop':
        return '33\n';
      case 'app' when a[1] == 'list':
        return up ? [for (final p in apps) 'packageName: $p\n'].join() : '';
      case 'app' when a[1] == 'install':
        await hold?.future;
        given = File(a[2]).readAsBytesSync();
        if (refuses) return '';
        final package = (await ApkInfo.read(File(a[2]))).package;
        apps.add(package);
        shortcut(package, name: 'An App');
      case 'app' when a[1] == 'remove':
        if (removes) _take(a[2]);
      case 'app' when a[1] == 'intent':
        if (touched) _take(a[3].substring('package:'.length));
    }
    return '';
  }

  void _take(String package) {
    apps.remove(package);
    File('${paths.shortcuts.path}/waydroid.$package.desktop').deleteSync();
  }

  @override
  Future<({Future<void> ended})> begin(List<String> a) async {
    calls.add(a.join(' '));
    up = starts;
    return (ended: starts ? Completer<void>().future : Future<void>.value());
  }
}

void main() {
  late Directory home;
  late AndroidPaths paths;
  late _Waydroid waydroid;
  late AndroidSession session;
  late _Screen screen;
  late AndroidLibrary library;
  late AndroidInstaller installer;
  Uint8List? shop;

  setUp(() {
    shop = null;
    home = Directory.systemTemp.createTempSync('android_apps');
    paths = AndroidPaths(data: '${home.path}/data', cache: '${home.path}/c');
    waydroid = _Waydroid(paths);
    library = AndroidLibrary(paths);
    session = AndroidSession(
      runner: waydroid,
      lookAgain: const Duration(milliseconds: 1),
      startLimit: const Duration(milliseconds: 20),
      windowLook: const Duration(milliseconds: 1),
      screenLook: const Duration(milliseconds: 1),
      screen: screen = _Screen(),
    );
    installer = AndroidInstaller(
      session: session,
      library: library,
      lookAgain: const Duration(milliseconds: 1),
      abis: const {'arm64-v8a', 'armeabi-v7a'},
      fetch: (places, into, limit) async {
        if (shop == null) throw const HttpException('no');
        await into.writeAsBytes(shop!);
      },
    );
  });
  tearDown(() {
    session.dispose();
    home.deleteSync(recursive: true);
  });

  Future<void> give(List<int> bytes) async {
    final got = await installer.receive(
      Stream.fromIterable([bytes.sublist(0, 9), bytes.sublist(9)]),
    );
    await got.finished;
  }

  group('an APK says', () {
    Future<ApkInfo> read(List<int> bytes) {
      final f = File('${home.path}/x.apk')..writeAsBytesSync(bytes);
      return ApkInfo.read(f);
    }

    Matcher throwsProblem(ApkProblem p) =>
        throwsA(isA<ApkException>().having((e) => e.problem, 'problem', p));

    test('what it is, whichever way its words are kept', () async {
      for (final asUtf8 in [true, false]) {
        final info = await read(
          apk(abis: ['arm64-v8a', 'x86'], asUtf8: asUtf8),
        );
        expect(info.package, 'org.example.app');
        expect(info.version, '1.2é');
        expect(info.minSdk, 24);
        expect(info.abis, {'arm64-v8a', 'x86'});
      }
    });

    test('that it is only part of an app', () async {
      await expectLater(
        () => read(apk(split: 'config.arm64_v8a')),
        throwsProblem(ApkProblem.inParts),
      );
      await expectLater(
        () => read(
          zip({
            'base.apk': [1],
            'manifest.json': [2],
          }),
        ),
        throwsProblem(ApkProblem.inParts),
      );
    });

    test('nothing, when it is no APK or is broken anywhere', () async {
      for (final bytes in [
        <int>[],
        utf8.encode('<html>Not found</html>' * 50),
        zip({
          'word/document.xml': [1],
        }),
        zip({'AndroidManifest.xml': utf8.encode('<manifest/>')}),
      ]) {
        await expectLater(() => read(bytes), throwsProblem(ApkProblem.notApk));
      }
      final whole = apk();
      for (var cut = 1; cut < whole.length; cut += 97) {
        await expectLater(
          () => read(whole.sublist(0, whole.length - cut)),
          throwsProblem(ApkProblem.notApk),
        );
      }
      // Any byte wrong is an answer or a refusal, never anything else.
      for (var i = 0; i < whole.length; i += 3) {
        final bent = Uint8List.fromList(whole)..[i] ^= 0xff;
        try {
          await read(bent);
        } on ApkException {
          // As it should.
        }
      }
    });

    test('and one that unpacks to far too much is stopped', () async {
      final bomb = zip({'AndroidManifest.xml': Uint8List(40 << 20)});
      expect(bomb.length, lessThan(1 << 20));
      await expectLater(() => read(bomb), throwsProblem(ApkProblem.notApk));
    });
  });

  test('what is installed is known with Android stopped', () async {
    await library.refresh();
    expect(library.apps, isEmpty);
    waydroid
      ..shortcut('org.b', name: 'Zebra')
      ..shortcut('org.a', name: 'apple')
      ..shortcut('com.android.settings', name: 'Settings', hidden: true)
      ..shortcut('--help', name: 'Nasty');
    File('${paths.shortcuts.path}/firefox.desktop').writeAsStringSync('x');
    await library.refresh();
    expect(library.apps.map((a) => a.name), ['apple', 'Zebra']);
    expect(library.apps.first.icon, isNotNull);
    expect(waydroid.calls, isEmpty);
  });

  test('an APK sent is installed, starting Android for it', () async {
    final bytes = apk(abis: ['arm64-v8a']);
    await give(bytes);
    expect(installer.problem, isNull);
    expect(installer.done, 'An App is installed.');
    expect(installer.busy, isFalse);
    expect(waydroid.calls, contains('session start'));
    expect(waydroid.given, bytes);
    expect(library.has('org.example.app'), isTrue);
    expect(paths.waiting.existsSync(), isFalse, reason: 'nothing left behind');
    // Again: it can't be told whether a newer copy was taken.
    await give(bytes);
    expect(installer.done, contains('was here already'));
  });

  test('removing asks on the panel only when Waydroid cannot', () async {
    await give(apk());
    screen.calls.clear();
    waydroid.removes = true;
    await installer.remove('org.example.app');
    expect(installer.done, 'An App is removed.');
    expect(screen.calls, isNot(contains('show com.android.settings')));

    await give(apk());
    waydroid.removes = false;
    final steps = <InstallStep>{};
    installer.addListener(() => steps.add(installer.step));
    await installer.remove('org.example.app');
    expect(steps, contains(InstallStep.asking));
    expect(
      screen.calls,
      containsAllInOrder(['prepare', 'show com.android.settings', 'home']),
    );
    expect(installer.done, 'An App is removed.');

    await give(apk());
    waydroid.touched = false;
    await installer.remove('org.example.app');
    expect(installer.problem, contains('still there'));
    expect(library.has('org.example.app'), isTrue);
  });

  test('the screen is put back as Android starts for an install', () async {
    await give(apk());
    expect(screen.calls.first, 'prepare');
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(screen.calls, contains('end'));
    final n = screen.calls.length;
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(screen.calls.length, n, reason: 'and left alone after');
  });

  test('one that could never work is refused before Android starts', () async {
    await give(apk(abis: ['x86_64']));
    expect(installer.problem, contains('x86_64'));
    await give(utf8.encode('not an app at all'));
    expect(installer.problem, contains('.apk'));
    await give(apk(split: 'config.en'));
    expect(installer.problem, contains('parts'));
    await give(apk(package: 'nodots'));
    expect(installer.problem, isNotNull);
    expect(waydroid.calls, isEmpty);
  });

  test('one for a newer Android, or that Android refuses, is said', () async {
    await give(apk(minSdk: 34));
    expect(installer.problem, contains('newer Android'));
    expect(waydroid.calls, isNot(contains('app install')));
    waydroid.refuses = true;
    await give(apk());
    expect(installer.problem, contains('didn’t take'));
    expect(paths.waiting.existsSync(), isFalse);
  });

  test('Android that will not start is said, and not left half up', () async {
    waydroid.starts = false;
    await give(apk());
    expect(installer.problem, contains('didn’t start'));
    expect(session.state, AndroidState.stopped);
  });

  test('one cut off on the way is not installed', () async {
    final got = await installer.receive(
      Stream<List<int>>.fromFutures([
        Future.value([1, 2]),
        Future.error(const HttpException('gone')),
      ]),
    );
    expect(got.taken, isFalse);
    expect(installer.busy, isFalse);
    expect(installer.problem, contains('whole'));
  });

  test('F-Droid is installed only if it is the one known', () async {
    await installer.getFDroid();
    expect(installer.problem, contains('F-Droid'));
    shop = apk(package: FDroid.package);
    await installer.getFDroid();
    expect(installer.problem, contains('F-Droid'), reason: 'wrong checksum');
    expect(waydroid.calls, isEmpty);
  });

  testWidgets('Android is not stopped under an app going in', (tester) async {
    waydroid.up = true;
    await session.open(
      const AndroidApp(name: 'S', package: 'com.android.settings'),
      closeAfter: const Duration(minutes: 1),
    );
    final hold = Completer<void>();
    unawaited(session.whileUp(() => hold.future));
    await tester.pump(const Duration(minutes: 2));
    expect(waydroid.up, isTrue);
    hold.complete();
    await tester.pump(const Duration(minutes: 6));
    expect(waydroid.up, isFalse);
  });

  group('the page', () {
    late HttpServer server;
    late final client = HttpClient();

    setUp(() async {
      HttpOverrides.global = null;
      final pages = AndroidPages(installer);
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) async {
        final rest = r.uri.path.substring(1);
        final done = r.method == 'POST'
            ? await pages.change(r, rest)
            : await pages.answer(r, rest);
        if (!done) {
          r.response.statusCode = 404;
          await r.response.close();
        }
      });
    });
    tearDown(() => server.close(force: true));

    Future<(int, List<int>)> ask(
      String path, {
      String method = 'GET',
      List<int>? body,
    }) async {
      final r = await client.openUrl(
        method,
        Uri.parse('http://127.0.0.1:${server.port}/$path'),
      );
      if (body != null) {
        r.contentLength = body.length;
        r.add(body);
      }
      final a = await r.close();
      return (a.statusCode, await a.expand((b) => b).toList());
    }

    Future<Map<String, dynamic>> state() async =>
        jsonDecode(utf8.decode((await ask('state.json')).$2))
            as Map<String, dynamic>;

    Future<Map<String, dynamic>> settled() async {
      for (var i = 0; i < 200; i++) {
        final s = await state();
        if (s['busy'] == false) return s;
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      fail('still busy');
    }

    test('takes an APK, lists it, and removes it', () async {
      final (code, html) = await ask('');
      expect(code, 200);
      expect(utf8.decode(html), contains('Get F-Droid'));
      expect((await state())['apps'], isEmpty);

      expect((await ask('apk', method: 'POST', body: apk())).$1, 202);
      var now = await settled();
      expect(now['done'], 'An App is installed.');
      expect(now['apps'], [
        {'name': 'An App', 'package': 'org.example.app', 'icon': true},
      ]);
      expect((await ask('icon/org.example.app')).$2.take(4), [
        0x89, 0x50, 0x4e, 0x47, //
      ]);

      expect((await ask('remove/org.example.app', method: 'POST')).$1, 202);
      now = await settled();
      expect(now['apps'], isEmpty);
      expect(now['done'], 'An App is removed.');
    });

    test('only what is in the list can be removed, or its icon read', () async {
      waydroid.shortcut('com.android.settings', name: 'Settings', hidden: true);
      await library.refresh();
      for (final path in [
        'remove/com.android.settings',
        'remove/--help',
        'remove/',
        'remove/org.nobody',
        'other',
      ]) {
        expect((await ask(path, method: 'POST')).$1, 404, reason: path);
      }
      expect((await ask('icon/com.android.settings')).$1, 404);
      expect((await ask('icon/..%2f..%2fsecret')).$1, 404);
      expect(waydroid.calls, isEmpty);
    });

    test('one thing at a time', () async {
      waydroid.hold = Completer<void>();
      expect((await ask('apk', method: 'POST', body: apk())).$1, 202);
      expect((await state())['busy'], isTrue);
      expect((await ask('apk', method: 'POST', body: apk())).$1, 409);
      expect((await ask('fdroid', method: 'POST')).$1, 409);
      waydroid.hold!.complete();
      expect((await settled())['done'], isNotNull);
    });
  });

  group('on the panel', () {
    Future<void> show(
      WidgetTester tester,
      Map<String, dynamic> options, {
      Size size = const Size(460, 250),
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox.fromSize(
              size: size,
              child: AndroidTile(
                session: session,
                library: library,
                w: DashboardWidgetContext(
                  config: DashboardWidgetConfig(
                    id: 'a',
                    type: 'android_apps',
                    x: 0,
                    y: 0,
                    width: 3,
                    height: 2,
                    options: options,
                  ),
                  theme: kBuiltInThemes.first,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    const chosen = [
      {'name': 'My maps', 'package': 'org.maps', 'glyph': ''},
    ];

    testWidgets('the tile shows what is installed, the chosen first', (
      tester,
    ) async {
      AndroidPages.address = () => 'http://192.0.2.10/addon/android_apps/';
      addTearDown(() => AndroidPages.address = () => null);
      await session.refresh();
      await show(tester, {});
      expect(find.textContaining('http://192.0.2.10/'), findsOneWidget);

      await tester.runAsync(() async {
        waydroid
          ..shortcut('org.maps', name: 'Organic Maps')
          ..shortcut('org.chess', name: 'Chess');
        await library.refresh();
      });
      await tester.pump();
      expect(find.text('Chess'), findsOneWidget);
      expect(find.byType(Image), findsNWidgets(2));

      await show(tester, {'apps': chosen});
      expect(find.text('My maps'), findsOneWidget);
      expect(find.text('Organic Maps'), findsNothing);
      expect(
        tester.getTopLeft(find.text('My maps')).dx,
        lessThan(tester.getTopLeft(find.text('Chess')).dx),
      );
      await show(tester, {'apps': chosen, 'show': 'chosen'});
      expect(find.text('Chess'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Settings offers F-Droid, and says where to send an APK', (
      tester,
    ) async {
      AndroidPages.address = () => 'http://192.0.2.10/addon/android_apps/';
      addTearDown(() => AndroidPages.address = () => null);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: AndroidSettings(installer: installer)),
        ),
      );
      await tester.pump();
      expect(find.text('Get F-Droid'), findsOneWidget);
      expect(find.textContaining('http://192.0.2.10/'), findsOneWidget);
      await tester.runAsync(() async {
        waydroid.shortcut(FDroid.package, name: 'F-Droid');
        await library.refresh();
      });
      await tester.pump();
      expect(find.byIcon(Icons.check), findsOneWidget);
    });
  });
}
