import 'dart:math' as math;
import 'dart:ui';

import 'sound_analyser.dart';

/// The colours a picture is drawn in.
class Inks {
  const Inks({
    required this.sweep,
    required this.text,
    required this.back,
    this.font,
  });

  /// The colours across the sound, bass first.
  final List<Color> sweep;

  /// What reads on [back].
  final Color text;

  /// What is behind the picture.
  final Color back;
  final String? font;

  /// The colour [at] a place along the sweep, 0–1.
  Color at(double at) {
    if (sweep.length == 1) return sweep.first;
    final x = at.clamp(0.0, 1.0) * (sweep.length - 1);
    final i = math.min(x.floor(), sweep.length - 2);
    return Color.lerp(sweep[i], sweep[i + 1], x - i)!;
  }
}

/// How the meters are set up.
class MeterSetup {
  const MeterSetup({
    this.dials = 2,
    this.face = 'cream',
    this.peakNeedle = true,
    this.peakLamp = true,
    this.hold = 1.5,
    this.quick = false,
  });

  /// 1 to [most].
  final int dials;
  static const int most = 8;

  /// `cream`, `black`, `blue` or `theme`.
  final String face;

  /// A second, thin needle left at the loudest there has been.
  final bool peakNeedle;
  final bool peakLamp;

  /// How long that needle and the lamp stay, in seconds.
  final double hold;

  /// A needle that keeps up with every drum, rather than a real one's third
  /// of a second.
  final bool quick;

  @override
  bool operator ==(Object other) =>
      other is MeterSetup &&
      other.dials == dials &&
      other.face == face &&
      other.peakNeedle == peakNeedle &&
      other.peakLamp == peakLamp &&
      other.hold == hold &&
      other.quick == quick;

  @override
  int get hashCode =>
      Object.hash(dials, face, peakNeedle, peakLamp, hold, quick);
}

/// One way of drawing the sound. Each picture on screen has its own, as most
/// remember something: where the sparks are, what was heard a second ago.
abstract class Scene {
  /// Moves on by [dt] seconds. Everything that moves by itself goes slower
  /// as it gets quieter, so a picture comes to rest and can stop being drawn.
  void step(double dt, Sound s) {}

  void paint(Canvas canvas, Size size, Sound s, Inks inks);

  /// Whether something is still moving though the room is quiet.
  bool get busy => false;
}

/// A line that glows: itself over wider, fainter ones. A blur would look
/// better and cost a Pi a good part of every frame.
void glow(Canvas canvas, Path path, Color colour, double width) {
  final p = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  for (final (wide, alpha) in const [(5.0, 0.10), (2.6, 0.2), (1.0, 1.0)]) {
    canvas.drawPath(
      path,
      p
        ..strokeWidth = width * wide
        ..color = colour.withValues(alpha: alpha * colour.a),
    );
  }
}

/// [points] joined by a smooth curve, and back to the start if [closed].
Path smooth(List<Offset> points, {bool closed = false}) {
  final path = Path();
  final n = points.length;
  if (n < 3) return path;
  Offset mid(int i) => (points[i % n] + points[(i + 1) % n]) / 2;
  if (closed) {
    path.moveTo(mid(n - 1).dx, mid(n - 1).dy);
    for (var i = 0; i < n; i++) {
      path.quadraticBezierTo(points[i].dx, points[i].dy, mid(i).dx, mid(i).dy);
    }
    return path..close();
  }
  path.moveTo(points.first.dx, points.first.dy);
  for (var i = 1; i < n - 1; i++) {
    path.quadraticBezierTo(points[i].dx, points[i].dy, mid(i).dx, mid(i).dy);
  }
  return path..lineTo(points.last.dx, points.last.dy);
}
