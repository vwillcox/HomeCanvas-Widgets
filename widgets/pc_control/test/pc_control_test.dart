import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:home_canvas/addons/addon_abilities.dart';
import 'package:home_canvas/addons/addon_host.dart';
import 'package:home_canvas/dashboard/dashboard_model.dart';
import 'package:home_canvas/dashboard/dashboard_theme.dart';
import 'package:home_canvas/dashboard/widget_registry.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/pc_control/pc_control.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/pc_control/pc_settings.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/pc_control/pc_tile.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/pc_control/pc_voice.dart';
import 'package:home_canvas/services/computer_power.dart';
import 'package:home_canvas/services/device_channel.dart';
import 'package:home_canvas/services/link_outbox.dart';

void main() {
  late DateTime now;
  late LinkOutbox outbox;
  late List<String> woken;
  late ComputerPower power;

  setUp(() {
    now = DateTime(2026, 11, 28, 21);
    outbox = LinkOutbox(
      senders: () => ['PC'],
      clock: () => now,
      persist: false,
    );
    woken = [];
    power = ComputerPower(
      outbox,
      wake: (mac, host) async {
        woken.add(mac);
        return true;
      },
      wakeWait: Duration.zero,
    );
  });

  /// The helper on a computer called [name] asking.
  Future<OutboxPoll> ask({
    String name = 'study',
    int key = 1,
    String? mac = 'aa:bb:cc:dd:ee:ff',
    Set<String> can = const {'shutdown', 'sleep'},
    int after = 0,
  }) => outbox.poll(
    sender: 'PC',
    publicKey: List<int>.filled(32, key),
    name: name,
    kind: 'computer',
    after: after,
    address: InternetAddress('192.168.1.20'),
    wakeMac: mac,
    can: can,
  );

  OutboxDevice computer([String name = 'study']) =>
      outbox.devices.firstWhere((d) => d.name == name);

  Widget page(Widget child) => MaterialApp(
    home: Scaffold(
      body: Center(child: SizedBox(width: 520, height: 260, child: child)),
    ),
  );

  Future<void> showTile(
    WidgetTester tester, {
    Map<String, dynamic> options = const {},
  }) => tester.pumpWidget(
    page(
      PcTile(
        power: power,
        w: DashboardWidgetContext(
          config: DashboardWidgetConfig(
            id: 'w',
            type: 'pc_control',
            x: 0,
            y: 0,
            width: 3,
            height: 2,
            options: Map.of(options),
          ),
          theme: kBuiltInThemes.first,
        ),
      ),
    ),
  );

  /// Takes the tile down, so its clock does not outlast the test.
  Future<void> close(WidgetTester tester) =>
      tester.pumpWidget(const SizedBox());

  testWidgets('says how to get started with none', (tester) async {
    await showTile(tester);
    expect(find.textContaining('No computers yet'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a new computer is asked how to switch off, then does', (
    tester,
  ) async {
    await ask();
    await showTile(tester);
    expect(find.text('study'), findsOneWidget);
    expect(find.text('On'), findsOneWidget);
    expect(find.text('Switch off'), findsNothing);

    await tester.tap(find.text('Set up'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Shut down'));
    await tester.pumpAndSettle();
    expect(computer().settings['off'], 'shutdown');

    await tester.tap(find.text('Switch off'));
    await tester.pumpAndSettle();
    expect(find.text('Asked to switch off'), findsOneWidget);
    // One command for it, and no second press to send another.
    expect(find.text('Switch off'), findsNothing);
    expect((await ask()).items, hasLength(1));
    await close(tester);
  });

  testWidgets('sleep is not offered for a helper that cannot', (tester) async {
    await ask(can: const {});
    await showTile(tester);
    await tester.tap(find.text('Set up'));
    await tester.pumpAndSettle();
    expect(find.text('Sleep'), findsNothing);
    expect(find.textContaining('needs the newer helper'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(computer().settings, isEmpty);
    await close(tester);
  });

  testWidgets('one that has stopped asking is woken', (tester) async {
    await ask();
    now = now.add(const Duration(hours: 9));
    await showTile(tester);
    expect(find.text('Off or asleep'), findsOneWidget);
    await tester.tap(find.text('Wake'));
    await tester.pumpAndSettle();
    expect(woken, ['aa:bb:cc:dd:ee:ff']);
    expect(find.text('It didn’t wake up'), findsOneWidget);
    await close(tester);
  });

  testWidgets('that it did not wake is not said once it has come', (
    tester,
  ) async {
    await ask();
    now = now.add(const Duration(hours: 9));
    await showTile(tester);
    await tester.tap(find.text('Wake'));
    await tester.pumpAndSettle();
    expect(find.text('It didn’t wake up'), findsOneWidget);
    await ask();
    await tester.pump(const Duration(seconds: 6));
    expect(find.text('It didn’t wake up'), findsNothing);
    expect(find.text('On'), findsOneWidget);
    await close(tester);
  });

  testWidgets('nothing to wake it by: no button for that', (tester) async {
    await ask(mac: null);
    now = now.add(const Duration(hours: 9));
    await showTile(tester);
    expect(find.text('Wake'), findsNothing);
    await close(tester);
  });

  testWidgets('every computer, or only the one named', (tester) async {
    await ask();
    await ask(name: 'den', key: 2);
    await showTile(tester);
    expect(find.text('study'), findsOneWidget);
    expect(find.text('den'), findsOneWidget);
    await showTile(tester, options: {'computer': 'Den'});
    expect(find.text('study'), findsNothing);
    expect(find.text('den'), findsOneWidget);
    await showTile(tester, options: {'computer': 'attic'});
    expect(find.textContaining('No computer called attic'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a narrow, short tile holds two without overflowing', (
    tester,
  ) async {
    await ask(name: 'a-computer-with-a-very-long-name');
    await ask(name: 'den', key: 2);
    await tester.pumpWidget(
      page(
        Center(
          child: SizedBox(
            width: 200,
            height: 130,
            child: PcTile(
              power: power,
              w: DashboardWidgetContext(
                config: DashboardWidgetConfig(
                  id: 'w',
                  type: 'pc_control',
                  x: 0,
                  y: 0,
                  width: 2,
                  height: 1,
                ),
                theme: kBuiltInThemes.first,
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('Settings names it, chooses off and the wake address', (
    tester,
  ) async {
    await ask(mac: null);
    await tester.pumpWidget(page(PcSettings(channel: outbox)));
    expect(
      find.text('Off: not chosen yet · can’t be woken yet'),
      findsOneWidget,
    );

    await tester.tap(find.text('study'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Study PC');
    await tester.tap(find.text('Sleep'));
    await tester.enterText(fields.at(1), 'not an address');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Six pairs'), findsOneWidget);
    expect(computer().settings, isEmpty);

    await tester.enterText(fields.at(1), '00-00-5E-00-53-01');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(computer().settings, {
      'name': 'Study PC',
      'off': 'sleep',
      'wake': '00:00:5e:00:53:01',
    });
    expect(
      find.text('Off: sleeps · wakes on 00:00:5e:00:53:01'),
      findsOneWidget,
    );
    expect(power.names, ['Study PC']);
  });

  test('started: switched by voice, offered, and set up in Settings', () async {
    final abilities = AddonAbilities()..provide<DeviceChannel>(outbox);
    abilities.start(installed: {'pc_control': start});
    expect(abilities.started, ['pc_control']);
    expect(abilities.find<ComputerPower>(), same(pcPower));
    expect(abilities.settingsFor(SettingsTab.sharing), hasLength(1));

    final voice = abilities.switchable('pc')!;
    expect(voice.ready, isFalse);
    await ask();
    expect(voice.ready, isTrue);
    expect(voice.names, ['study']);
    expect(
      await voice.setPower(false),
      'Choose in Settings whether the PC shuts down or sleeps.',
    );
    await outbox.configure(computer(), 'off', 'sleep');
    expect(await voice.setPower(false), isNull);
  });

  test('says what went wrong, and nothing when it went as asked', () {
    String? said(PcSwitch r, {bool on = true}) => PcVoice.said(r, on: on);
    expect(said(PcSwitch.done), isNull);
    expect(said(PcSwitch.none), isNull);
    expect(said(PcSwitch.already), 'The PC is already on.');
    expect(said(PcSwitch.already, on: false), 'The PC is already off.');
    expect(said(PcSwitch.notWoken), "The PC didn't wake up.");
    expect(
      said(PcSwitch.cannotWake),
      "The PC hasn't told the panel how to wake it yet.",
    );
    expect(said(PcSwitch.notChosen), contains('Choose in Settings'));
    expect(said(PcSwitch.cannotSleep), contains('too old'));
  });

  test('without a channel to devices, it brings nothing', () {
    final abilities = AddonAbilities();
    abilities.start(installed: {'pc_control': start});
    expect(abilities.switchables, isEmpty);
  });

  test('its type', () {
    expect(widgetTypes.single.type, 'pc_control');
    expect(widgetTypes.single.preview, isNotEmpty);
  });
}
