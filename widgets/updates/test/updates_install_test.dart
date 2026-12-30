import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:home_canvas/dashboard/dashboard_model.dart';
import 'package:home_canvas/dashboard/dashboard_theme.dart';
import 'package:home_canvas/dashboard/widget_registry.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/updates/updates_install.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/updates/updates_widget.dart';
import 'package:home_canvas/dashboard/widgets/tile_bits.dart';
import 'package:home_canvas/services/config_service.dart';
import 'package:home_canvas/services/home_assistant_service.dart';
import 'package:home_canvas/services/immich_service.dart';
import 'package:home_canvas/services/unifi_service.dart';
import 'package:provider/provider.dart';

import '../../tile_shapes.dart';

/// A made-up Home Assistant: its update entities, and what it does when
/// asked to install one.
class _Home implements HttpClientAdapter {
  final states = <String, Map<String, dynamic>>{};
  final calls = <Map<String, dynamic>>[];

  /// What it answers an install with: a status, or null for no answer in
  /// the time the panel waits.
  int? answer = 200;
  bool down = false;

  void add(
    String id,
    String title, {
    String from = '1.2.0',
    String to = '1.3.0',
    int features = 23,
  }) => states['update.$id'] = {
    'entity_id': 'update.$id',
    'state': 'on',
    'attributes': <String, dynamic>{
      'title': title,
      'installed_version': from,
      'latest_version': to,
      'skipped_version': null,
      'in_progress': false,
      'update_percentage': null,
      'supported_features': features,
    },
  };

  Map<String, dynamic> of(String id) =>
      states['update.$id']!['attributes'] as Map<String, dynamic>;

  void progress(String id, Object? running, [num? percent]) => of(id)
    ..['in_progress'] = running
    ..['update_percentage'] = percent;

  void finish(String id) {
    progress(id, false);
    of(id)['installed_version'] = of(id)['latest_version'];
    states['update.$id']!['state'] = 'off';
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions o,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (down) {
      throw DioException.connectionError(requestOptions: o, reason: 'down');
    }
    ResponseBody json(Object body, [int status = 200]) =>
        ResponseBody.fromString(
          jsonEncode(body),
          status,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
    if (o.method == 'GET') return json(states.values.toList());
    expect(o.uri.path, '/api/services/update/install');
    calls.add(Map<String, dynamic>.from(o.data as Map));
    final status = answer;
    if (status == null) {
      const wait = Duration(seconds: 10);
      await Future<void>.delayed(wait);
      throw DioException.receiveTimeout(timeout: wait, requestOptions: o);
    }
    return json(status == 200 ? [] : {'message': 'no'}, status);
  }

  @override
  void close({bool force = false}) {}
}

/// The app's own service, but for keeping an answer five seconds: it goes by
/// the real clock, which stands still in a test.
class _Service extends HomeAssistantService {
  _Service(super.config, {super.dio});
  bool _asking = false;

  @override
  Future<void> refresh() async {
    if (_asking) return super.refresh();
    _asking = true;
    try {
      await choices();
    } finally {
      _asking = false;
    }
  }
}

const lcars = DashboardTheme(
  id: 'lcars',
  name: 'LCARS',
  background: [Color(0xFF000000)],
  surface: Color(0xFF15131C),
  border: Color(0x999999FF),
  textPrimary: Color(0xFFFFCC99),
  textSecondary: Color(0xFFAAAAFF),
  accent: Color(0xFFFF9900),
  style: ThemeStyle.lcars,
  palette: [Color(0xFFFF9900), Color(0xFFCC99CC), Color(0xFF9999FF)],
);

void main() {
  late _Home home;
  late ConfigService config;
  late _Service ha;

  setUp(() {
    Installs.debugReset();
    home = _Home();
    config = ConfigService();
    config.config.homeAssistant
      ..baseUrl = 'http://ha.example:8123'
      ..token = 'made-up';
    ha = _Service(config, dio: Dio()..httpClientAdapter = home);
  });

  Future<void> draw(
    WidgetTester tester, {
    (int, int) shape = (4, 3),
    DashboardTheme? theme,
    Map<String, dynamic>? options,
  }) async {
    tester.view
      ..physicalSize = const Size(1920, 1200)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final w = DashboardWidgetContext(
      theme: theme ?? kBuiltInThemes.first,
      config: DashboardWidgetConfig(
        id: 'w',
        type: 'updates',
        x: 0,
        y: 0,
        width: shape.$1,
        height: shape.$2,
        options: options,
      ),
    );
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ConfigService>.value(value: config),
          ChangeNotifierProvider<HomeAssistantService>.value(value: ha),
          ChangeNotifierProvider(create: (_) => UnifiService(config)),
          Provider(create: (_) => ImmichService(config)),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox.fromSize(
                size: tile(shape.$1, shape.$2),
                child: UpdatesWidget(w: w),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
  }

  Future<void> polls(WidgetTester tester, [int n = 1]) async {
    for (var i = 0; i < n; i++) {
      await tester.pump(Installs.poll);
      await tester.pump(const Duration(milliseconds: 1));
    }
  }

  final inDialog = find.byType(AlertDialog);
  Finder button(String text) =>
      find.descendant(of: inDialog, matching: find.text(text));

  Future<void> press(WidgetTester tester, String text) async {
    await tester.tap(find.text(text).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> agree(WidgetTester tester, [String text = 'Install']) async {
    await tester.tap(button(text));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> gone(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    // Lets an install still being followed run out.
    for (var i = 0; i < 200 && Installs.instance.busy; i++) {
      await polls(tester);
    }
    await tester.pump(const Duration(seconds: 15));
  }

  testWidgets('asks first, and cancelling installs nothing', (tester) async {
    home.add('kettle', 'Smart Kettle');
    await draw(tester);
    await press(tester, 'Install');
    expect(button('Install Smart Kettle?'), findsOneWidget);
    expect(button('1.2.0 → 1.3.0'), findsOneWidget);
    expect(find.textContaining('may need a restart'), findsOneWidget);
    expect(find.textContaining('major version'), findsNothing);
    expect(find.textContaining('backup'), findsNothing);
    await agree(tester, 'Cancel');
    await polls(tester);
    expect(home.calls, isEmpty);
    // Nor does a tap beside it.
    await press(tester, 'Install');
    await tester.tapAt(const Offset(1900, 1180));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(inDialog, findsNothing);
    expect(home.calls, isEmpty);
    await gone(tester);
  });

  testWidgets('installs, shows how far it is, and says when it is in', (
    tester,
  ) async {
    home
      ..add('kettle', 'Smart Kettle')
      ..add('lamp', 'Lamp Card')
      ..answer = null;
    await draw(tester);
    await press(tester, 'Install');
    await agree(tester);
    expect(home.calls, [
      {'entity_id': 'update.kettle'},
    ]);
    expect(find.text('Installing…'), findsOneWidget);
    // Nothing else can be started meanwhile.
    expect(find.text('Install'), findsNothing);
    expect(find.text('Install all'), findsNothing);
    home.progress('kettle', true, 40);
    await polls(tester);
    expect(find.text('40%'), findsOneWidget);
    // Past the panel's own patience: not a failure.
    await polls(tester, 20);
    expect(find.text('40%'), findsOneWidget);
    expect(find.textContaining('Not installed'), findsNothing);
    home.finish('kettle');
    await polls(tester);
    expect(find.text('1.3.0 installed'), findsOneWidget);
    expect(find.text('1 waiting'), findsOneWidget);
    // As HACS says it of an integration.
    home.of('kettle')['release_summary'] =
        "<ha-alert alert-type='error'>Restart of Home Assistant required"
        '</ha-alert>';
    unawaited(ha.refresh());
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pump();
    expect(find.text('Restart Home Assistant to finish'), findsOneWidget);
    expect(home.calls, hasLength(1));
    expect(find.text('Install'), findsOneWidget);
    await gone(tester);
  });

  testWidgets('a quick answer is not success until the version says so', (
    tester,
  ) async {
    home.add('kettle', 'Smart Kettle');
    await draw(tester);
    await press(tester, 'Install');
    await agree(tester);
    await polls(tester, 2);
    expect(find.textContaining('installed'), findsNothing);
    expect(find.text('Installing…'), findsOneWidget);
    await polls(tester, 10);
    await press(tester, 'Try again');
    expect(find.textContaining('still lists it as waiting'), findsOneWidget);
    await gone(tester);
  });

  testWidgets('says plainly when Home Assistant refuses', (tester) async {
    home
      ..add('kettle', 'Smart Kettle')
      ..answer = 500;
    await draw(tester);
    await press(tester, 'Install');
    await agree(tester);
    await polls(tester);
    expect(find.text('Not installed: tap for why'), findsOneWidget);
    await press(tester, 'Smart Kettle');
    expect(find.textContaining('open the Marketplace'), findsOneWidget);
    await gone(tester);
  });

  testWidgets('says so when Home Assistant cannot be reached', (tester) async {
    home.add('kettle', 'Smart Kettle');
    await draw(tester);
    home.down = true;
    await press(tester, 'Install');
    await agree(tester);
    await polls(tester, 2);
    expect(home.calls, isEmpty);
    expect(
      Installs.instance.failed['update.kettle'],
      'Could not reach Home Assistant',
    );
    await gone(tester);
  });

  testWidgets('an install that stops half way is a failure', (tester) async {
    home
      ..add('kettle', 'Smart Kettle')
      ..answer = null;
    await draw(tester);
    await press(tester, 'Install');
    await agree(tester);
    home.progress('kettle', true);
    await polls(tester, 3);
    home.progress('kettle', false);
    await polls(tester, 11);
    expect(
      Installs.instance.failed['update.kettle'],
      contains('stopped without finishing'),
    );
    await gone(tester);
  });

  testWidgets('waits while Home Assistant restarts', (tester) async {
    home
      ..add('core', 'Home Assistant Core', from: '2026.11.1', to: '2026.12.0')
      ..answer = null;
    await draw(tester);
    await press(tester, 'Install');
    await agree(tester);
    home.progress('core', true);
    await polls(tester, 2);
    home.down = true;
    await polls(tester, 20);
    expect(find.text('Home Assistant Core'), findsOneWidget);
    expect(Installs.instance.busy, isTrue);
    home
      ..down = false
      ..finish('core');
    await polls(tester);
    expect(Installs.instance.busy, isFalse);
    expect(find.text('2026.12.0 installed'), findsOneWidget);
    await gone(tester);
  });

  testWidgets('goes on with the tile gone, and is there when it is back', (
    tester,
  ) async {
    home
      ..add('kettle', 'Smart Kettle')
      ..answer = null;
    await draw(tester);
    await press(tester, 'Install');
    await agree(tester);
    home.progress('kettle', true, 10);
    await tester.pumpWidget(const SizedBox());
    await polls(tester, 3);
    await draw(tester);
    expect(find.text('10%'), findsOneWidget);
    expect(find.text('Install'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    home.finish('kettle');
    await polls(tester);
    await draw(tester);
    expect(find.text('1.3.0 installed'), findsOneWidget);
    expect(home.calls, hasLength(1));
    await gone(tester);
  });

  testWidgets('warns of a major version, and asks for a backup where it can', (
    tester,
  ) async {
    home
      ..add('hub', 'Hub Firmware', from: '1.9.0', to: '2.0.0', features: 1 | 8)
      ..answer = 200;
    await draw(tester);
    await press(tester, 'Install');
    expect(find.textContaining('new major version'), findsOneWidget);
    expect(find.textContaining('make a backup first'), findsOneWidget);
    await agree(tester);
    expect(home.calls, [
      {'entity_id': 'update.hub', 'backup': true},
    ]);
    home.finish('hub');
    await gone(tester);
  });

  testWidgets('a version that changed since is not installed', (tester) async {
    home.add('kettle', 'Smart Kettle');
    await draw(tester);
    await press(tester, 'Install');
    home.of('kettle')['latest_version'] = '2.0.0';
    await agree(tester);
    await polls(tester);
    expect(home.calls, isEmpty);
    expect(
      Installs.instance.failed['update.kettle'],
      contains('different version'),
    );
    await gone(tester);
  });

  testWidgets('one that cannot be installed has no button, and says where', (
    tester,
  ) async {
    home.add('router', 'Old Router', features: 16);
    await draw(tester);
    expect(find.text('Install'), findsNothing);
    await press(tester, 'Old Router');
    expect(find.textContaining('not installed from the panel'), findsOneWidget);
    await gone(tester);
  });

  testWidgets('one started elsewhere is followed, not started again', (
    tester,
  ) async {
    home
      ..add('kettle', 'Smart Kettle')
      ..progress('kettle', true, 70);
    await draw(tester);
    expect(find.text('70%'), findsOneWidget);
    expect(find.text('Install'), findsNothing);
    home.finish('kettle');
    await tester.pump(const Duration(seconds: 11));
    await tester.pump();
    expect(find.text('Everything is up to date'), findsOneWidget);
    await gone(tester);
  });

  testWidgets('switched off, it only lists', (tester) async {
    home
      ..add('kettle', 'Smart Kettle')
      ..add('lamp', 'Lamp Card');
    await draw(tester, options: {'install': false});
    expect(find.text('Smart Kettle'), findsOneWidget);
    expect(find.text('Install'), findsNothing);
    expect(find.text('Install all'), findsNothing);
    await gone(tester);
  });

  group('all of them', () {
    setUp(() {
      home
        ..add('core', 'Home Assistant Core')
        ..add('kettle', 'Smart Kettle')
        ..add('lamp', 'Lamp Card')
        ..add('router', 'Old Router', features: 16);
    });

    testWidgets('one after another, Home Assistant itself last', (
      tester,
    ) async {
      await draw(tester);
      await press(tester, 'Install all');
      expect(button('Install 3 updates?'), findsOneWidget);
      for (final name in ['Smart Kettle', 'Lamp Card', 'Home Assistant Core']) {
        expect(button(name), findsOneWidget);
      }
      expect(button('Old Router'), findsNothing);
      await agree(tester, 'Install all');
      for (final (i, id) in ['kettle', 'lamp', 'core'].indexed) {
        await polls(tester, 2);
        expect(home.calls, hasLength(i + 1));
        expect(home.calls.last['entity_id'], 'update.$id');
        home.finish(id);
        await polls(tester);
      }
      expect(Installs.instance.busy, isFalse);
      expect(home.calls, hasLength(3));
      await gone(tester);
    });

    testWidgets('stops at the first that fails', (tester) async {
      home.answer = 500;
      await draw(tester);
      await press(tester, 'Install all');
      await agree(tester, 'Install all');
      expect(find.text('Queued'), findsNWidgets(2));
      await polls(tester, 5);
      expect(home.calls, hasLength(1));
      expect(find.text('Queued'), findsNothing);
      expect(find.text('Not installed: tap for why'), findsOneWidget);
      await gone(tester);
    });

    testWidgets('can be stopped after the one going in', (tester) async {
      await draw(tester);
      await press(tester, 'Install all');
      await agree(tester, 'Install all');
      await press(tester, 'Stop after this');
      home.finish('kettle');
      await polls(tester, 3);
      expect(home.calls, hasLength(1));
      expect(Installs.instance.busy, isFalse);
      await gone(tester);
    });
  });

  for (final theme in [kBuiltInThemes.first, lcars]) {
    testWidgets('fits every size, ${theme.name}', (tester) async {
      home
        ..add('kettle', 'Smart Kettle With A Very Long Name Indeed')
        ..add('lamp', 'Lamp Card', from: 'a1b2c3d', to: '10.11.12-beta.13')
        ..add('router', 'Old Router', features: 0)
        ..answer = null;
      final sizes = [
        for (final s in shapes)
          if (s.$1 >= 2) s,
      ];
      Future<void> sweep(String state) async {
        for (final s in sizes) {
          await draw(tester, shape: s, theme: theme);
          expect(tester.takeException(), isNull, reason: '$state at $s');
        }
      }

      await sweep('waiting');
      expect(
        find.text(theme.isLcars ? 'INSTALL' : 'Install'),
        findsNWidgets(2),
      );
      await draw(tester, theme: theme, shape: (2, 1));
      expect(find.byType(TileLabel), findsOneWidget);
      await press(tester, theme.isLcars ? 'INSTALL' : 'Install');
      await agree(tester);
      home.progress('kettle', true, 55);
      await polls(tester);
      await sweep('installing');
      home.progress('kettle', false);
      await polls(tester, 12);
      await sweep('failed');
      expect(Installs.instance.failed, isNotEmpty);
      home.finish('lamp');
      await gone(tester);
    });
  }

  test('a major version is told from the first number', () {
    bool major(String from, String to) =>
        PendingUpdate('', '', from: from, to: to).major;
    expect(major('v1.9.0', '2.0.0'), isTrue);
    expect(major('1.9.0', 'v1.10.0'), isFalse);
    expect(major('a1b2c3d', '9f8e7d6'), isFalse);
    expect(major('1.9.0', '9f8e7d6'), isFalse);
  });
}
