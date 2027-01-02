import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'package:home_canvas/widgets/pause_when_hidden.dart';

import 'microphones.dart';
import 'scene.dart';
import 'sound_analyser.dart';
import 'styles.dart';

/// One picture, moving while there is something to hear.
///
/// It holds the microphones only while it can be seen, and asks for frames
/// only until the room is quiet and what it drew has come to rest.
class SoundView extends StatefulWidget {
  const SoundView({
    super.key,
    required this.room,
    required this.style,
    required this.inks,
    required this.meters,
    this.every = const Duration(milliseconds: 33),
  });

  final RoomSound room;
  final String style;
  final Inks inks;
  final MeterSetup meters;

  /// How often it is drawn: thirty times a second is plenty on a tile. Null
  /// for as often as the screen can, for when it has the screen to itself.
  final Duration? every;

  @override
  State<SoundView> createState() => _SoundViewState();
}

class _SoundViewState extends State<SoundView>
    with SingleTickerProviderStateMixin, PauseWhenHidden {
  late final Ticker _ticker = createTicker((_) => _step());
  late Scene _scene = sceneFor(widget.style, widget.meters);
  final _Redraw _redraw = _Redraw();

  /// Between pictures on a tile. A ticker that skipped every other turn
  /// would still have the whole panel drawn again at each, which on a Pi is
  /// most of the work.
  Timer? _timer;
  final Stopwatch _since = Stopwatch();
  bool _holding = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void onShownChanged(bool shown) => _sync();

  void _sync() {
    if (shown == _holding) return;
    _holding = shown;
    if (shown) {
      widget.room
        ..addListener(_stir)
        ..attach();
      _stir();
    } else {
      _rest();
      _letGo(widget.room);
    }
  }

  void _letGo(RoomSound room) => room
    ..removeListener(_stir)
    ..detach();

  bool get _moving => _ticker.isActive || _timer != null;

  /// Something to hear, or something to say: the picture moves again.
  void _stir() {
    if (!mounted || !_holding || _moving) return;
    _since
      ..reset()
      ..start();
    final every = widget.every;
    if (every == null) {
      unawaited(_ticker.start());
    } else {
      _timer = Timer.periodic(every, (_) => _step());
      _step();
    }
  }

  void _rest() {
    _ticker.stop();
    _timer?.cancel();
    _timer = null;
  }

  void _step() {
    final gone = _since.elapsedMicroseconds / 1e6;
    _since.reset();
    final sound = widget.room.read();
    // A frame that came very late is not to send everything flying.
    _scene.step(gone.clamp(0.0, 0.1), sound);
    _redraw.now();
    if (sound.quiet && !_scene.busy) _rest();
  }

  @override
  void didUpdateWidget(SoundView old) {
    super.didUpdateWidget(old);
    if (old.style != widget.style || old.meters != widget.meters) {
      _scene = sceneFor(widget.style, widget.meters);
    }
    if (old.room != widget.room && _holding) {
      _letGo(old.room);
      widget.room
        ..addListener(_stir)
        ..attach();
    }
  }

  @override
  void dispose() {
    _rest();
    if (_holding) _letGo(widget.room);
    _ticker.dispose();
    _redraw.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: ClipRect(
      child: CustomPaint(
        size: Size.infinite,
        painter: ScenePainter(
          _scene,
          widget.room.read,
          widget.inks,
          repaint: _redraw,
        ),
      ),
    ),
  );
}

class _Redraw extends ChangeNotifier {
  void now() => notifyListeners();
}

class ScenePainter extends CustomPainter {
  ScenePainter(this.scene, this.sound, this.inks, {super.repaint});

  final Scene scene;
  final Sound Function() sound;
  final Inks inks;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.shortestSide < 4) return;
    scene.paint(canvas, size, sound(), inks);
  }

  @override
  bool shouldRepaint(ScenePainter old) => true;
}
