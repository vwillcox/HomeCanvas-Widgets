import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:home_canvas/addons/addon_abilities.dart';
import 'package:home_canvas/addons/addon_host.dart';
import 'package:home_canvas/config/app_config.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/phone_share/phone_receiver.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/phone_share/phone_settings.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/phone_share/phone_share.dart';
import 'package:home_canvas/services/config_service.dart';
import 'package:home_canvas/services/device_channel.dart';
import 'package:home_canvas/services/link_outbox.dart';
import 'package:home_canvas/services/panel_link.dart';
import 'package:home_canvas/services/parcel_carriers.dart';
import 'package:home_canvas/services/sealed_share.dart';
import 'package:home_canvas/services/sealed_stream.dart';
import 'package:home_canvas/services/share_inbox_service.dart';

/// Settings kept in memory, so nothing on this computer is written.
class _Config extends ConfigService {
  var saves = 0;

  @override
  Future<void> save() async => saves++;
}

void main() {
  late _Config config;
  late LinkOutbox outbox;
  late PanelLink link;
  late ShareInboxService cards;
  late List<SharedItem> arrived;
  late Directory dir;
  late PhoneReceiver receiver;
  late HttpServer server;

  setUp(() async {
    // Real requests, which a test binding would otherwise answer itself.
    HttpOverrides.global = null;
    dir = await Directory.systemTemp.createTemp('phone_share');
    config = _Config();
    config.config.shareInbox
      ..senderTokens = [SenderToken(name: 'Sam', token: 'sam-token')]
      ..dndMuted = true;
    outbox = LinkOutbox(senders: () => ['Sam'], persist: false);
    link = PanelLink(config, outbox: outbox);
    arrived = [];
    cards = ShareInboxService(config, link: link)..onShared = arrived.add;
    receiver = PhoneReceiver(
      config,
      cards,
      keys: ShareKeys(directory: '${dir.path}/keys'),
      folder: Directory('${dir.path}/shared'),
    )..register(link);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(link.handle);
  });

  tearDown(() async {
    await server.close(force: true);
    await dir.delete(recursive: true);
  });

  Future<(int, String)> ask(
    String method,
    String path, {
    String token = 'sam-token',
    String? type,
    List<int>? body,
  }) async {
    final client = HttpClient();
    try {
      final r = await client.openUrl(
        method,
        Uri.parse('http://127.0.0.1:${server.port}$path'),
      );
      r.headers.set('authorization', 'Bearer $token');
      if (type != null) r.headers.set('content-type', type);
      if (body != null) r.add(body);
      final response = await r.close();
      return (
        response.statusCode,
        await response.transform(utf8.decoder).join(),
      );
    } finally {
      client.close();
    }
  }

  Future<(int, String)> json(Map<String, Object?> body) => ask(
    'POST',
    '/share',
    type: 'application/json',
    body: utf8.encode(jsonEncode(body)),
  );

  /// [plain] sealed to the panel's key, as the phone app seals it.
  Future<(int, String)> sealed(List<int> plain, {required String mime}) async {
    final key = jsonDecode((await ask('GET', '/pubkey')).$2) as Map;
    final writer = SealedWriter(
      recipientPublicKey: base64Decode(key['key'] as String),
      kid: key['kid'] as String,
    );
    final bytes = [
      await for (final c in writer.seal(Stream.value(plain), mime: mime)) ...c,
    ];
    return ask('POST', '/share', type: PhoneReceiver.sealedMime, body: bytes);
  }

  test('no key until it is loaded', () async {
    expect((await ask('GET', '/pubkey')).$1, HttpStatus.serviceUnavailable);
    await receiver.load();
    final (status, body) = await ask('GET', '/pubkey');
    expect(status, HttpStatus.ok);
    expect(jsonDecode(body), containsPair('kid', receiver.keys.currentKeyId));
  });

  test('only a paired phone is answered', () async {
    await receiver.load();
    expect(
      (await ask('GET', '/pubkey', token: 'guess')).$1,
      HttpStatus.unauthorized,
    );
  });

  test('a sealed note comes up as a card, from who sent it', () async {
    await receiver.load();
    final (status, _) = await sealed(
      utf8.encode(jsonEncode({'type': 'text', 'content': 'Milk'})),
      mime: 'application/json',
    );
    expect(status, HttpStatus.ok);
    final card = arrived.single;
    expect(
      (card.type, card.sender, card.content),
      (ShareType.text, 'Sam', 'Milk'),
    );
    expect(cards.current, same(card));
  });

  test('a sealed photo is kept until seen', () async {
    await receiver.load();
    final (status, _) = await sealed([1, 2, 3, 4], mime: 'image/png');
    expect(status, HttpStatus.ok);
    final card = arrived.single;
    expect(card.type, ShareType.image);
    expect(card.localPath, endsWith('.png'));
    expect(File(card.localPath!).readAsBytesSync(), [1, 2, 3, 4]);
  });

  test('a link, and a tracking number for Parcels', () async {
    await json({'type': 'link', 'content': 'https://example.org/a'});
    await json({
      'type': 'parcel',
      'content': 'AB123456789GB',
      'label': 'Trainers',
    });
    expect(
      [for (final c in arrived) c.type],
      [ShareType.link, ShareType.parcel],
    );
    expect(arrived.last.title, 'Trainers');
    expect(arrived.last.parcel, isNotNull);
  });

  test('a tracking link shared as any link is a parcel', () async {
    await json({
      'type': 'link',
      'content': 'https://track.dpd.co.uk/parcels/15501234567890*19826',
    });
    expect(arrived.single.type, ShareType.parcel);
    expect(arrived.single.parcel!.carrier, Carrier.dpd);
    expect(arrived.single.sender, 'Sam');
  });

  test('what it will not take', () async {
    await receiver.load();
    expect(
      (await json({'type': 'parcel', 'content': 'hello'})).$1,
      HttpStatus.badRequest,
    );
    expect(
      (await json({'type': 'command', 'content': 'x'})).$1,
      HttpStatus.badRequest,
    );
    expect(
      (await ask('POST', '/share', type: 'application/zip', body: [1])).$1,
      HttpStatus.unsupportedMediaType,
    );
    expect(arrived, isEmpty);
  });

  test('unencrypted, when the panel insists on sealed: refused', () async {
    config.config.shareInbox.requireEncryption = true;
    expect(
      (await json({'type': 'text', 'content': 'Milk'})).$1,
      HttpStatus.preconditionFailed,
    );
    expect(arrived, isEmpty);
  });

  test('started: it opens the port and has its settings', () async {
    final abilities = AddonAbilities()
      ..provide<DeviceChannel>(outbox)
      ..provide<PanelLink>(link)
      ..provide<ShareInboxService>(cards)
      ..provide<ConfigService>(config);
    expect(link.inUse, isFalse);
    keyFolder = '${dir.path}/started';
    addTearDown(() => keyFolder = null);
    abilities.start(installed: {'phone_share': start});
    // Its key made before the folder it is in goes.
    while (!File('${dir.path}/started/share_keys.json').existsSync()) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(abilities.started, ['phone_share']);
    expect(link.inUse, isTrue);
    expect(abilities.settingsFor(SettingsTab.sharing), hasLength(1));
    expect(widgetTypes, isEmpty);
  });

  testWidgets('Settings: reading notes aloud', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PhoneSettings(config: config)),
      ),
    );
    expect(find.textContaining('releases'), findsOneWidget);
    await tester.tap(find.text('Share Inbox'));
    await tester.pumpAndSettle();
    final was = config.config.shareInbox.speakNotes;
    await tester.tap(find.text('Read notes aloud'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(config.config.shareInbox.speakNotes, !was);
    expect(config.saves, 1);
  });
}
