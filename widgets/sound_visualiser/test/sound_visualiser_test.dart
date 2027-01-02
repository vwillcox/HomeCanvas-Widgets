import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:home_canvas/dashboard/dashboard_model.dart';
import 'package:home_canvas/dashboard/dashboard_theme.dart';
import 'package:home_canvas/dashboard/widget_registry.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/sound_visualiser/full_screen.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/sound_visualiser/microphones.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/sound_visualiser/scene.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/sound_visualiser/scene_meters.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/sound_visualiser/sound_analyser.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/sound_visualiser/sound_view.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/sound_visualiser/sound_visualiser.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/sound_visualiser/styles.dart';
import 'package:home_canvas/dashboard/widgets/custom/addons/sound_visualiser/talktech_logo.dart';

const _rate = SoundAnalyser.sampleRate;

/// [seconds] of what [left] and [right] say, as the microphone gives it.
Int16List _pcm(
  double seconds,
  double Function(double t) left, [
  double Function(double t)? right,
]) {
  final n = (seconds * _rate).round();
  final out = Int16List(n * 2);
  for (var i = 0; i < n; i++) {
    final t = i / _rate;
    final l = left(t), r = right == null ? l : right(t);
    out[i * 2] = (l * 32767).round().clamp(-32768, 32767);
    out[i * 2 + 1] = (r * 32767).round().clamp(-32768, 32767);
  }
  return out;
}

double _tone(double t, double hz) => math.sin(2 * math.pi * hz * t);

void _feed(SoundAnalyser a, Int16List pcm) {
  for (var i = 0; i < pcm.length; i += 480) {
    a.add(Int16List.sublistView(pcm, i, math.min(i + 480, pcm.length)));
  }
}

class _Fake extends MicrophoneSource {
  _Fake({this.names = const ['a']});

  List<String?> names;
  final List<StreamController<List<int>>> mics = [];
  int finds = 0, closed = 0;

  @override
  Future<List<String?>> find(String choice) async {
    finds++;
    return names;
  }

  @override
  Future<OpenMicrophone> open(String? name) async {
    final c = StreamController<List<int>>();
    mics.add(c);
    return OpenMicrophone(bytes: c.stream, close: () async => closed++);
  }
}

DashboardWidgetContext _context([Map<String, dynamic> options = const {}]) =>
    DashboardWidgetContext(
      config: DashboardWidgetConfig(
        id: 'w',
        type: 'sound_visualiser',
        x: 0,
        y: 0,
        width: 4,
        height: 2,
        options: options,
      ),
      theme: kBuiltInThemes.first,
    );

void main() {
  final noise = math.Random(4);
  double hiss(double _) => (noise.nextDouble() - 0.5) * 0.004;

  group('the analyser', () {
    test('a low note is on the left, a high one on the right', () {
      for (final (hz, low) in [(110.0, true), (5000.0, false)]) {
        final a = SoundAnalyser();
        _feed(a, _pcm(1, hiss));
        _feed(a, _pcm(0.5, (t) => hiss(t) + 0.1 * _tone(t, hz)));
        final b = a.sound.bands;
        final top = b.indexOf(b.reduce(math.max));
        expect(top < Sound.bandCount / 2, low, reason: '$hz Hz in band $top');
        expect(b[top], greaterThan(0.8));
      }
    });

    test('learns a fan and leaves it out, then still hears music', () {
      final a = SoundAnalyser();
      double fan(double t) =>
          (noise.nextDouble() - 0.5) * 0.02 + 0.01 * _tone(t, 120);
      _feed(a, _pcm(50, fan));
      var most = 0.0;
      for (var i = 0; i < 40; i++) {
        _feed(a, _pcm(0.05, fan));
        most = math.max(most, a.sound.level);
      }
      expect(most, lessThan(0.06));
      _feed(a, _pcm(0.3, (t) => fan(t) + 0.15 * _tone(t, 440)));
      expect(a.sound.bands.reduce(math.max), greaterThan(0.8));
    });

    test('music that goes on does not fade away', () {
      final a = SoundAnalyser();
      double song(double t) {
        final beat = math.exp(-(t % 0.5) * 9);
        return hiss(t) + 0.12 * beat * (_tone(t, 90) + 0.6 * _tone(t, 700));
      }

      // The same two minutes long.
      for (var i = 0; i < 24; i++) {
        _feed(a, _pcm(5, song));
      }
      var most = 0.0;
      for (var i = 0; i < 20; i++) {
        _feed(a, _pcm(0.05, song));
        most = math.max(most, a.sound.bands.reduce(math.max));
      }
      expect(most, greaterThan(0.7));
    });

    test('a song with no gaps in it swings the meters into the red', () {
      final a = SoundAnalyser();
      final needle = Needle();
      var peak = 0.0, low = 1.0;
      for (var i = 0; i < 600; i++) {
        _feed(
          a,
          _pcm(1 / 30, (t) {
            final at = i / 30 + t;
            return hiss(t) +
                0.06 * _tone(at, 330) +
                0.2 * math.exp(-(at % 0.5) * 10) * _tone(at, 70);
          }),
        );
        needle.step(MetersScene.deflection(a.sound.loud), 1 / 30, hold: 1);
        if (i < 300) continue;
        peak = math.max(peak, needle.at);
        low = math.min(low, needle.at);
      }
      expect(peak, greaterThan(MetersScene.place(-3)));
      expect(peak - low, greaterThan(0.3));
    });

    test('counts the beats', () {
      final a = SoundAnalyser();
      _feed(a, _pcm(2, hiss));
      final before = a.sound.beats;
      _feed(
        a,
        _pcm(
          5,
          (t) => hiss(t) + 0.3 * math.exp(-(t % 0.5) * 16) * _tone(t, 80),
        ),
      );
      expect(a.sound.beats - before, inInclusiveRange(8, 11));
    });

    test('pure nothing is quiet, and so is the sound fading', () {
      final a = SoundAnalyser();
      _feed(a, _pcm(1, (_) => 0));
      expect(a.sound.quiet, isTrue);
      _feed(a, _pcm(0.3, (t) => 0.2 * _tone(t, 300)));
      expect(a.sound.quiet, isFalse);
      for (var i = 0; i < 80; i++) {
        a.fade();
      }
      expect(a.sound.quiet, isTrue);
    });

    test('tells left from right, and one ear from two', () {
      final a = SoundAnalyser(), one = SoundAnalyser();
      for (final x in [a, one]) {
        _feed(x, _pcm(1, hiss));
      }
      _feed(
        a,
        _pcm(0.3, (t) => 0.2 * _tone(t, 300), (t) => 0.02 * _tone(t, 300)),
      );
      expect(a.sound.stereo, isTrue);
      expect(a.sound.left, greaterThan(a.sound.right + 0.2));

      _feed(one, _pcm(0.3, (t) => 0.3 * _tone(t, 300)));
      expect(one.sound.stereo, isFalse);
      // The two-eared one is believed about sides, whichever comes first.
      for (final pair in [
        [a.sound, one.sound],
        [one.sound, a.sound],
      ]) {
        final both = Sound();
        combine(pair, both);
        expect(both.left, a.sound.left);
        expect(both.right, a.sound.right);
      }
    });
  });

  group('two microphones with one ear each', () {
    double talk(double t) =>
        hiss(t) + 0.2 * math.exp(-(t % 0.5) * 9) * _tone(t, 300);
    double hum(double t) =>
        hiss(t) + 0.1 * _tone(t, 100) + 0.05 * _tone(t, 200);

    test('have a dial each', () {
      final near = SoundAnalyser(), far = SoundAnalyser();
      for (final x in [near, far]) {
        _feed(x, _pcm(6, talk));
      }
      _feed(near, _pcm(0.3, (t) => 0.2 * _tone(t, 300)));
      _feed(far, _pcm(0.3, hiss));
      final both = Sound();
      combine([near.sound, far.sound], both);
      expect(both.stereo, isFalse);
      expect(both.left, near.sound.loud);
      expect(both.right, far.sound.loud);
      expect(both.left, greaterThan(both.right + 0.2));
    });

    test('but one that only hums has none, and leaves no dial dead', () {
      final socket = SoundAnalyser(), webcam = SoundAnalyser();
      _feed(socket, _pcm(8, hum));
      _feed(webcam, _pcm(8.05, talk));
      expect(socket.sound.hears, isFalse);
      expect(webcam.sound.hears, isTrue);
      final both = Sound();
      combine([socket.sound, webcam.sound], both);
      expect(both.left, greaterThan(0.3));
      expect(both.right, both.left);
    });
  });

  group('which microphones', () {
    String node(String kind, String name, String says) => jsonEncode({
      'info': {
        'props': {
          'media.class': kind,
          'node.name': name,
          'node.description': says,
        },
      },
    });
    final dump =
        '[{"id":1},${[node('Audio/Source', 'alsa_input.usb-Acer', 'Acer A640'), node('Audio/Source', 'alsa_input.usb-Generic', 'Buildwin Mono'), node('Audio/Source', 'bluez_input.D8', 'Kiosk Speaker'), node('Audio/Source/Virtual', 'echo-cancel', 'Echo-cancelled'), node('Audio/Sink', 'alsa_output.usb-Acer', 'A speaker')].join(',')}]';

    test('every one, but not Bluetooth’s nor a speaker', () {
      expect(PipeWireMicrophones.choose(dump, '*'), [
        'alsa_input.usb-Acer',
        'alsa_input.usb-Generic',
      ]);
    });

    test('one by part of its name, Bluetooth’s too if it is asked for', () {
      expect(PipeWireMicrophones.choose(dump, 'acer a6'), [
        'alsa_input.usb-Acer',
      ]);
      expect(PipeWireMicrophones.choose(dump, 'kiosk'), ['bluez_input.D8']);
      expect(PipeWireMicrophones.choose(dump, 'nothing'), isEmpty);
      expect(PipeWireMicrophones.choose('not JSON', '*'), isEmpty);
    });
  });

  group('the microphones', () {
    testWidgets('open for the first picture, close after the last', (
      tester,
    ) async {
      final fake = _Fake(names: ['a', 'b']);
      final room = RoomSound('*', source: fake);
      room
        ..attach()
        ..attach();
      await tester.pump();
      expect(fake.mics, hasLength(2));
      room.detach();
      await tester.pump(const Duration(seconds: 5));
      expect(fake.closed, 0);
      room.detach();
      await tester.pump(const Duration(seconds: 1));
      expect(fake.closed, 0, reason: 'it may be wanted again at once');
      await tester.pump(const Duration(seconds: 2));
      expect(fake.closed, 2);
      expect(room.listening, isFalse);
      room.dispose();
    });

    testWidgets('bytes cut anywhere come to the same sound', (tester) async {
      final pcm = _pcm(0.5, (t) => 0.2 * _tone(t, 500), (t) => 0.0);
      final bytes = pcm.buffer.asUint8List();
      final fake = _Fake();
      final room = RoomSound('', source: fake)..attach();
      await tester.pump();
      for (var i = 0; i < bytes.length; i += 333) {
        fake.mics.first.add(bytes.sublist(i, math.min(i + 333, bytes.length)));
      }
      await tester.pump();
      final straight = SoundAnalyser()..add(pcm);
      expect(room.read().right, 0);
      expect(room.read().left, greaterThan(0.5));
      expect(straight.sound.right, 0);
      room.dispose();
    });

    testWidgets('one unplugged leaves the other; both, and it tries again', (
      tester,
    ) async {
      final fake = _Fake(names: ['a', 'b']);
      final room = RoomSound('*', source: fake)..attach();
      await tester.pump();
      unawaited(fake.mics[0].close());
      await tester.pump();
      expect(room.listening, isTrue);
      fake.names = [];
      unawaited(fake.mics[1].close());
      await tester.pump();
      expect(room.listening, isFalse);
      await tester.pump(const Duration(seconds: 3));
      expect(room.problem, MicrophoneProblem.notFound);
      fake.names = ['a'];
      await tester.pump(const Duration(seconds: 10));
      expect(room.listening, isTrue);
      fake.mics.last.add(Uint8List(4096));
      await tester.pump();
      expect(room.problem, MicrophoneProblem.none);
      room.dispose();
    });
  });

  group('the VU meters', () {
    test('the dial is a VU meter’s: 0 VU two thirds round, crowded below', () {
      expect(MetersScene.place(-20), 0);
      expect(MetersScene.place(3), 1);
      expect(MetersScene.zero, closeTo(0.68, 0.02));
    });

    test('one dial to eight', () {
      for (var n = 1; n <= 8; n++) {
        final m = MetersScene(MeterSetup(dials: n));
        expect(m.needles, hasLength(n));
        expect({for (var i = 0; i < n; i++) MetersScene.label(i, n)}.length, n);
      }
      expect(MetersScene.label(1, 2), 'R');
    });

    test('the needle takes about 300 ms, and hardly overshoots', () {
      final n = Needle();
      var t = 0.0, most = 0.0;
      double? there;
      while (t < 1) {
        n.step(0.68, 1 / 60, hold: 1);
        t += 1 / 60;
        most = math.max(most, n.at);
        if (n.at > 0.68 * 0.99) there ??= t;
      }
      expect(there, closeTo(0.3, 0.08));
      expect(most, lessThan(0.68 * 1.03));
      expect(n.at, closeTo(0.68, 0.005));
    });

    test('the peak needle waits, then comes down', () {
      final n = Needle();
      for (var i = 0; i < 40; i++) {
        n.step(0.8, 1 / 60, hold: 1);
      }
      final peak = n.peak;
      for (var i = 0; i < 35; i++) {
        n.step(0, 1 / 60, hold: 1);
      }
      expect(n.at, lessThan(0.05));
      expect(n.peak, peak);
      expect(n.lamp, greaterThan(0));
      for (var i = 0; i < 200; i++) {
        n.step(0, 1 / 60, hold: 1);
      }
      expect(n.peak, lessThan(0.01));
      expect(n.moving, isFalse);
    });

    test('dials fill the shape they are given', () {
      expect(MetersScene.columns(2, const Size(600, 200)), 2);
      expect(MetersScene.columns(2, const Size(200, 400)), 1);
      expect(MetersScene.columns(8, const Size(800, 300)), 4);
    });
  });

  test('the logo is all there', () {
    expect(TalktechLogo.talktech, hasLength(8));
    expect(TalktechLogo.info, hasLength(5));
    for (final p in [...TalktechLogo.talktech, ...TalktechLogo.info]) {
      final b = p.getBounds();
      expect(b.isEmpty, isFalse);
      expect(TalktechLogo.bounds.contains(b.center), isTrue);
    }
  });

  group('every picture', () {
    final inks = inksFor('rainbow', kBuiltInThemes.first);

    for (final style in styleNames.keys) {
      test('$style draws at any size, and comes to rest', () {
        final scene = sceneFor(style, const MeterSetup(dials: 5));
        final a = SoundAnalyser();
        _feed(a, _pcm(0.5, hiss));
        void draw() {
          for (final size in const [
            Size(40, 30),
            Size(900, 60),
            Size(90, 500),
            Size(1280, 720),
          ]) {
            final r = ui.PictureRecorder();
            scene.paint(Canvas(r), size, a.sound, inks);
            r.endRecording().dispose();
          }
        }

        draw();
        for (var i = 0; i < 90; i++) {
          _feed(
            a,
            _pcm(
              1 / 30,
              (t) =>
                  hiss(t) +
                  (i % 15 < 5 ? 0.3 : 0.03) *
                      (_tone(t, 80) + 0.4 * _tone(t, 3000)),
            ),
          );
          scene.step(1 / 30, a.sound);
        }
        draw();
        for (var i = 0; i < 300; i++) {
          a.fade();
          scene.step(1 / 30, a.sound);
        }
        expect(a.sound.quiet, isTrue);
        expect(scene.busy, isFalse);
        draw();
      });
    }

    test('has a name, and they go round', () {
      var s = 'bars';
      for (var i = 0; i < styleNames.length; i++) {
        s = styleAfter(s, 1);
      }
      expect(s, 'bars');
      expect(styleAfter('bars', -1), styleNames.keys.last);
    });
  });

  group('the tile', () {
    Future<(_Fake, RoomSound)> show(
      WidgetTester tester, [
      Map<String, dynamic> options = const {},
    ]) async {
      final fake = _Fake();
      final room = RoomSound('*', source: fake);
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 400,
              height: 200,
              child: SoundVisualiserTile(w: _context(options), room: room),
            ),
          ),
        ),
      );
      await tester.pump();
      return (fake, room);
    }

    String shownStyle(WidgetTester tester) =>
        tester.widget<SoundView>(find.byType(SoundView)).style;

    Future<void> leave(WidgetTester tester, RoomSound room) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
      expect(room.listening, isFalse);
      room.dispose();
    }

    testWidgets('asks for no frames in the quiet, and wakes at a sound', (
      tester,
    ) async {
      final (fake, room) = await show(tester);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.binding.hasScheduledFrame, isFalse);
      fake.mics.first.add(
        _pcm(0.3, (t) => 0.3 * _tone(t, 300)).buffer.asUint8List(),
      );
      await tester.idle();
      expect(tester.binding.hasScheduledFrame, isTrue);
      // Thirty pictures a second, and no frames asked for in between.
      await tester.pump();
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.pump(const Duration(milliseconds: 34));
      await leave(tester, room);
    });

    testWidgets('touched, it fills the screen; swiped, it changes; and the '
        'tile stays on that one', (tester) async {
      final (fake, room) = await show(tester, {'style': 'lamps'});
      await tester.tap(find.byType(SoundVisualiserTile));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(FullScreenSound), findsOneWidget);
      expect(find.text('Hi-fi lamps'), findsOneWidget);
      await tester.fling(
        find.byType(FullScreenSound),
        const Offset(-300, 0),
        1000,
      );
      await tester.pump();
      expect(find.text('VU meters'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.add));
      await tester.pump();
      expect(tester.widget<SoundView>(find.byType(SoundView)).meters.dials, 3);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(FullScreenSound), findsNothing);
      expect(shownStyle(tester), 'meters');
      expect(fake.mics, hasLength(1), reason: 'the microphone stayed open');
      await leave(tester, room);
    });

    testWidgets('changes by itself when it is told to', (tester) async {
      final (_, room) = await show(tester, {'every': 10});
      expect(shownStyle(tester), 'bars');
      await tester.pump(const Duration(seconds: 11));
      await tester.pump();
      expect(shownStyle(tester), 'mirror');
      await leave(tester, room);
    });

    testWidgets('lets go of the microphone when it cannot be seen', (
      tester,
    ) async {
      final fake = _Fake();
      final room = RoomSound('*', source: fake);
      Widget under(bool on) => MaterialApp(
        home: TickerMode(
          enabled: on,
          child: SoundVisualiserTile(w: _context(), room: room),
        ),
      );
      await tester.pumpWidget(under(true));
      await tester.pump();
      expect(room.listening, isTrue);
      await tester.pumpWidget(under(false));
      await tester.pump(const Duration(seconds: 3));
      expect(room.listening, isFalse);
      await tester.pumpWidget(under(true));
      await tester.pump();
      expect(room.listening, isTrue);
      await leave(tester, room);
    });

    test('its settings have the defaults they say', () {
      final said = {
        for (final o in soundVisualiserWidgetType.options)
          o.key: o.defaultValue,
      };
      final bare = VisualiserSetup(_context());
      final full = VisualiserSetup(_context(said.cast<String, dynamic>()));
      expect(bare.style, full.style);
      expect(bare.colours, full.colours);
      expect(bare.every, full.every);
      expect(bare.microphone, full.microphone);
      expect(bare.keen, full.keen);
      expect(bare.meters, full.meters);
    });
  });
}
