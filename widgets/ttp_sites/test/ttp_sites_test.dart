import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:home_canvas/dashboard/dashboard_model.dart';
import 'package:home_canvas/dashboard/dashboard_theme.dart';
import 'package:home_canvas/dashboard/widget_registry.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/ttp_sites/ttp_feed.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/ttp_sites/ttp_sites.dart';

final _pin = 'a' * 64;
final _token = 'b' * 64;
final _code = 'ttp-status:192.168.1.10:7443/$_pin/$_token';

int _secs(Duration ago) =>
    DateTime.now().subtract(ago).millisecondsSinceEpoch ~/ 1000;

/// A theme drawn as a console, for the tile's other look.
final _lcars = DashboardTheme.fromJson({
  ...kBuiltInThemes.first.toJson(),
  'id': 'lcars',
  'name': 'LCARS',
  'style': 'lcars',
});

/// A status as ttp writes it.
Map<String, Object?> _feed({List<Map<String, Object?>>? sites}) => {
  'version': 1,
  'ttp': '0.1.0',
  'time': _secs(Duration.zero),
  'since': _secs(const Duration(days: 3)),
  'tunnel': 'ok',
  'connections': 4,
  'hourly': [for (var i = 0; i < 24; i++) (i * 37) % 90],
  'sites':
      sites ??
      [
        _site('wiki', ms: 18, day: 1284),
        _site('a-site-with-quite-a-long-name-indeed', ms: 2200, day: 91),
        _site('photos', connector: 'nas', ms: 240),
        _site('shop', state: 'down', problem: 'app', day: 12, errors: 7),
        _site('old', redirect: true, day: 3),
        _site('certain', ms: 9, day: 0, cert: 6),
        _site('spare', state: 'off'),
      ],
};

Map<String, Object?> _site(
  String name, {
  String state = 'up',
  String? problem,
  String connector = 'hub',
  int? ms,
  int? http,
  int day = 0,
  int errors = 0,
  int cert = 41,
  bool redirect = false,
}) => {
  'name': name,
  'host': '$name.example.com',
  'connector': connector,
  'exposure': 'cloudflare',
  'access': name == 'wiki',
  'redirect': redirect,
  'state': state,
  'problem': problem,
  'http': http,
  'ms': ms,
  'since': _secs(const Duration(minutes: 12)),
  'cert': connector == 'hub'
      ? {'state': cert < 14 ? 'expiring' : 'valid', 'days': cert}
      : null,
  'traffic': connector == 'hub'
      ? {
          'hour': day ~/ 20,
          'day': day,
          'errors_hour': 0,
          'errors_day': errors,
          'last': day == 0 ? null : _secs(const Duration(minutes: 2)),
        }
      : null,
};

DashboardWidgetContext _context(
  Map<String, dynamic> options, [
  DashboardTheme? theme,
]) => DashboardWidgetContext(
  config: DashboardWidgetConfig(
    id: 't',
    type: 'ttp_sites',
    x: 0,
    y: 0,
    width: 4,
    height: 4,
    options: options,
  ),
  theme: theme ?? kBuiltInThemes.first,
);

Future<void> _show(
  WidgetTester tester, {
  Map<String, dynamic>? options,
  Size size = const Size(420, 420),
  DashboardTheme? theme,
}) async {
  tester.view.physicalSize = const Size(1920, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox.fromSize(
            size: size,
            child: TtpSitesWidget(
              w: _context(options ?? {'code': _code}, theme),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  tearDown(() => TtpSitesWidget.debugFetch = null);

  group('the code', () {
    test('is read whole, however it was pasted', () {
      final c = TtpCode.parse(
        ' ttp-status:192.168.1.10:7443/\n$_pin/$_token ',
      )!;
      expect(c.base.toString(), 'https://192.168.1.10:7443');
      expect((c.pin, c.token), (_pin, _token));
      expect(
        TtpCode.parse('ttp-status:[fd00::1]:7443/$_pin/$_token')!.base.port,
        7443,
      );
    });

    test('is refused when it is not one, or points outside the house', () {
      for (final bad in [
        '',
        'hello',
        'https://192.168.1.10:7443',
        'ttp-status:192.168.1.10/$_pin/$_token',
        'ttp-status:192.168.1.10:0/$_pin/$_token',
        'ttp-status:192.168.1.10:99999/$_pin/$_token',
        'ttp-status:192.168.1.10:7443/abc/$_token',
        'ttp-status:203.0.113.9:7443/$_pin/$_token',
        'ttp-status:172.32.0.1:7443/$_pin/$_token',
        'ttp-status:[2001:db8::1]:7443/$_pin/$_token',
        'ttp-status:evil.example.com:7443/$_pin/$_token',
      ]) {
        expect(TtpCode.parse(bad), isNull, reason: bad);
      }
    });
  });

  group('the feed', () {
    test('is totalled over the sites', () {
      final s = TtpStatus.parse(jsonEncode(_feed()));
      expect((s.down, s.requests, s.errors), (1, 1390, 7));
      expect(s.soonestCert, 6);
      expect(s.watched.length, 6);
      expect(s.sites[2].traffic, isNull);
      expect(s.hourly.length, 24);
    });

    test('puts up with fields it does not expect, but not with nonsense', () {
      final s = TtpStatus.parse(
        '{"version":1,"hourly":"x","sites":[{"name":"a","state":"odd",'
        '"ms":"fast","cert":3,"traffic":[],"since":1e300},{"host":"b"},7]}',
      );
      expect(s.sites.single.state, SiteState.checking);
      expect((s.sites.single.ms, s.sites.single.since), (null, null));
      for (final bad in ['', '<html>', '[]', '{}']) {
        expect(() => TtpStatus.parse(bad), throwsFormatException);
      }
      expect(
        () => TtpStatus.parse('{"version":2,"sites":[]}'),
        throwsA(isA<TtpVersionException>()),
      );
    });
  });

  group('the tile', () {
    testWidgets('lists trouble first and says what it is', (tester) async {
      TtpSitesWidget.debugFetch = (_) async =>
          TtpStatus.parse(jsonEncode(_feed()));
      await _show(tester);
      expect(find.text('1 down'), findsOneWidget);
      expect(find.text('no reply'), findsOneWidget);
      expect(find.text('cert: 6 days'), findsOneWidget);
      expect(find.text('redirects'), findsOneWidget);
      double y(String name) => tester.getTopLeft(find.text(name)).dy;
      expect(y('shop'), lessThan(y('certain')));
      expect(y('certain'), lessThan(y('wiki')));
      expect(y('wiki'), lessThan(y('spare')));
    });

    testWidgets('says when a site that is down went down', (tester) async {
      TtpSitesWidget.debugFetch = (_) async =>
          TtpStatus.parse(jsonEncode(_feed()));
      await _show(tester);
      expect(find.text('1 down'), findsOneWidget);
      await tester.tap(find.text('no reply'));
      await tester.pumpAndSettle();
      expect(find.textContaining('went down 12 min ago'), findsOneWidget);
    });

    testWidgets('tells more about a site that is touched', (tester) async {
      TtpSitesWidget.debugFetch = (_) async =>
          TtpStatus.parse(jsonEncode(_feed()));
      await _show(tester);
      await tester.tap(find.text('wiki'));
      await tester.pump();
      expect(find.textContaining('wiki.example.com'), findsOneWidget);
      expect(find.textContaining('behind a login'), findsOneWidget);
      expect(find.textContaining('41 days left'), findsOneWidget);
      await tester.tap(find.text('wiki'));
      await tester.pump();
      expect(find.textContaining('wiki.example.com'), findsNothing);
    });

    testWidgets('uses columns when it is wide and low', (tester) async {
      TtpSitesWidget.debugFetch = (_) async => TtpStatus.parse(
        jsonEncode(_feed(sites: [for (var i = 0; i < 14; i++) _site('s$i')])),
      );
      await _show(tester, size: const Size(1240, 370));
      Offset at(String name) => tester.getTopLeft(find.text(name));
      expect(at('s5').dy, at('s0').dy);
      expect(at('s5').dx, greaterThan(at('s0').dx));
      expect(at('s13').dy, lessThan(370));
      await _show(tester, size: const Size(420, 900));
      expect(at('s5').dx, at('s0').dx);
    });

    testWidgets('does not call a site up when ttp cannot tell', (tester) async {
      TtpSitesWidget.debugFetch = (_) async => TtpStatus.parse(
        jsonEncode(_feed(sites: [_site('blog', state: 'unknown')])),
      );
      await _show(tester);
      expect(find.text('not checked'), findsOneWidget);
      expect(find.text('All up'), findsNothing);
      await tester.tap(find.text('blog'));
      await tester.pump();
      expect(find.textContaining('can’t check this one'), findsOneWidget);
    });

    testWidgets('can list only what is wrong', (tester) async {
      var feed = _feed();
      TtpSitesWidget.debugFetch = (_) async =>
          TtpStatus.parse(jsonEncode(feed));
      final options = {'code': _code, 'onlyProblems': true};
      await _show(tester, options: options);
      expect(find.text('shop'), findsOneWidget);
      expect(find.text('wiki'), findsNothing);
      feed = _feed(sites: [_site('wiki', ms: 3)]);
      await tester.pump(const Duration(seconds: 31));
      await tester.pump();
      expect(find.text('All up'), findsOneWidget);
      expect(find.text('1 sites, nothing wrong.'), findsOneWidget);
    });

    testWidgets('keeps the last reading, marked old, when ttp goes quiet', (
      tester,
    ) async {
      var up = true;
      TtpSitesWidget.debugFetch = (_) async => up
          ? TtpStatus.parse(jsonEncode(_feed()))
          : throw const SocketException('down');
      await _show(tester);
      up = false;
      await tester.pump(const Duration(seconds: 31));
      await tester.pump();
      expect(find.text('No answer'), findsOneWidget);
      expect(find.textContaining('ttp isn’t answering.'), findsOneWidget);
      expect(find.text('wiki'), findsOneWidget);
      up = true;
      await tester.pump(const Duration(seconds: 31));
      await tester.pump();
      expect(find.text('1 down'), findsOneWidget);
    });

    testWidgets('drops an answer for a code that has been changed', (
      tester,
    ) async {
      final slow = Completer<TtpStatus>();
      final other = 'ttp-status:192.168.1.20:7443/$_pin/$_token';
      TtpSitesWidget.debugFetch = (c) => c.base.host == '192.168.1.20'
          ? Future.value(
              TtpStatus.parse(jsonEncode(_feed(sites: [_site('new')]))),
            )
          : slow.future;
      await _show(tester);
      await _show(tester, options: {'code': other});
      expect(find.text('new'), findsOneWidget);
      slow.complete(TtpStatus.parse(jsonEncode(_feed())));
      await tester.pump();
      expect(find.text('wiki'), findsNothing);
      expect(find.text('new'), findsOneWidget);
    });

    testWidgets('says what to do without a code, or with a bad one', (
      tester,
    ) async {
      await _show(tester, options: {});
      expect(find.textContaining('ttp status code'), findsOneWidget);
      await _show(tester, options: {'code': 'nope'});
      expect(find.textContaining('isn’t a connection code'), findsOneWidget);
    });

    for (final theme in [kBuiltInThemes.first, _lcars]) {
      testWidgets('fits every size of tile in ${theme.name}', (tester) async {
        TtpSitesWidget.debugFetch = (_) async =>
            TtpStatus.parse(jsonEncode(_feed()));
        for (final size in const [
          Size(150, 70),
          Size(150, 300),
          Size(200, 200),
          Size(300, 140),
          Size(420, 420),
          Size(900, 260),
          Size(1800, 1000),
        ]) {
          await _show(tester, size: size, theme: theme);
          expect(tester.takeException(), isNull, reason: '$size');
          final row = find.text('shop');
          if (row.evaluate().isNotEmpty) {
            await tester.tap(row, warnIfMissed: false);
            await tester.pump();
            expect(tester.takeException(), isNull, reason: '$size, open');
          }
        }
      });
    }
  });

  group('the connection', () {
    // Real TLS on this machine, with a certificate made for the test.
    late Directory dir;
    late HttpServer server;
    late String pin;
    final asked = <String?>[];
    var answer = (200, '');

    setUp(() async {
      // Flutter's tests answer every request themselves unless told not to.
      HttpOverrides.global = null;
      asked.clear();
      dir = await Directory.systemTemp.createTemp('ttp');
      final made = await Process.run('openssl', [
        ...['req', '-x509', '-newkey', 'ec', '-pkeyopt'],
        ...['ec_paramgen_curve:prime256v1', '-nodes', '-days', '2'],
        ...['-subj', '/CN=ttp-status', '-keyout', '${dir.path}/key.pem'],
        ...['-out', '${dir.path}/cert.pem'],
      ]);
      expect(made.exitCode, 0, reason: '${made.stderr}');
      final pem = await File('${dir.path}/cert.pem').readAsString();
      final der = base64.decode(
        pem.split('\n').where((l) => !l.startsWith('-')).join(),
      );
      pin = sha256.convert(der).toString();
      server = await HttpServer.bindSecure(
        '127.0.0.1',
        0,
        SecurityContext(withTrustedRoots: false)
          ..useCertificateChain('${dir.path}/cert.pem')
          ..usePrivateKey('${dir.path}/key.pem'),
      );
      server.listen((r) {
        asked.add(r.headers.value('authorization'));
        r.response
          ..statusCode = answer.$1
          ..write(answer.$2)
          ..close();
      }, onError: (_) {});
    });

    tearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });

    TtpClient client(String pin) => TtpClient(
      TtpCode.parse('ttp-status:127.0.0.1:${server.port}/$pin/$_token')!,
    );

    test('reads the feed with the token', () async {
      answer = (200, jsonEncode(_feed()));
      final c = client(pin);
      expect((await c.fetch()).sites.length, 7);
      expect(asked, ['Bearer $_token']);
      answer = (401, 'no');
      await expectLater(c.fetch(), throwsA(isA<TtpTokenException>()));
      answer = (302, '');
      await expectLater(c.fetch(), throwsA(isA<HttpException>()));
      c.close();
    });

    test(
      'never sends the token to anything with another certificate',
      () async {
        final c = client('0' * 64);
        await expectLater(c.fetch(), throwsA(isA<TtpIdentityException>()));
        expect(asked, isEmpty);
        c.close();
      },
    );
  });
}
