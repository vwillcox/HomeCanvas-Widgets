import 'dart:math' as math;
import 'dart:ui';

import 'scene.dart';
import 'sound_analyser.dart';

/// The shape of the sound itself, as an oscilloscope has it.
class ScopeScene extends Scene {
  @override
  void paint(Canvas canvas, Size size, Sound s, Inks inks) {
    final grid = Paint()
      ..color = inks.text.withValues(alpha: 0.08)
      ..strokeWidth = 1;
    for (var i = 1; i < 8; i++) {
      final x = size.width * i / 8;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    for (var i = 1; i < 4; i++) {
      final y = size.height * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    const n = Sound.wavePoints;
    final path = Path();
    for (var i = 0; i < n; i++) {
      final x = size.width * i / (n - 1);
      final y = size.height * (0.5 - 0.44 * s.wave[i]);
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    glow(
      canvas,
      path,
      inks.at(0.25 + 0.6 * s.treble),
      math.max(1.5, size.shortestSide * 0.011),
    );
  }
}

/// Curtains of light, one for each part of the sound, slowly waving.
class AuroraScene extends Scene {
  double _time = 0;
  final _tall = [0.0, 0.0, 0.0, 0.0];

  @override
  void step(double dt, Sound s) {
    _time += dt * (s.level * 2.4);
    final now = [s.bass, s.mid, s.treble, s.level];
    for (var i = 0; i < 4; i++) {
      _tall[i] += (now[i] - _tall[i]) * math.min(1, dt * 9);
    }
  }

  @override
  void paint(Canvas canvas, Size size, Sound s, Inks inks) {
    for (var k = 0; k < 4; k++) {
      final tall = 0.05 + _tall[k] * 0.9;
      final at = k / 3;
      final points = [
        for (var i = 0; i <= 18; i++)
          () {
            final x = i / 18;
            final wave =
                math.sin(x * (5 + k * 1.7) + _time * (1 + k * 0.35) + k * 2) *
                    0.5 +
                math.sin(x * (9 - k) - _time * 0.8 + k) * 0.3;
            final up = tall * (0.62 + 0.38 * wave) + s.sample(x) * 0.12;
            return Offset(size.width * x, size.height * (0.98 - up * 0.92));
          }(),
      ];
      final top = smooth(points);
      final c = inks.at(at);
      canvas.drawPath(
        Path.from(top)
          ..lineTo(size.width, size.height)
          ..lineTo(0, size.height)
          ..close(),
        Paint()
          ..shader = Gradient.linear(
            Offset(0, size.height * (1 - tall).clamp(0.0, 0.9)),
            Offset(0, size.height),
            [c.withValues(alpha: 0.5), c.withValues(alpha: 0.02)],
          ),
      );
      canvas.drawPath(
        top,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.2, size.shortestSide * 0.006)
          ..color = c.withValues(alpha: 0.9),
      );
    }
  }
}

/// A drop of something that the sound pushes out of shape.
class LiquidScene extends Scene {
  double _time = 0;

  @override
  void step(double dt, Sound s) => _time += dt * (s.level * 2 + s.beat * 0.6);

  @override
  void paint(Canvas canvas, Size size, Sound s, Inks inks) {
    final c = size.center(Offset.zero);
    final short = size.shortestSide;
    for (var layer = 2; layer >= 0; layer--) {
      const n = 30;
      final points = [
        for (var i = 0; i < n; i++)
          () {
            final a = i / n * math.pi * 2;
            final at = 1 - (i / n * 2 - 1).abs();
            final ripple =
                math.sin(a * 3 + _time + layer) * 0.5 +
                math.sin(a * 5 - _time * 1.4 + layer * 2) * 0.35;
            final r =
                short *
                (0.17 +
                    layer * 0.055 +
                    s.bass * 0.06 +
                    s.sample(at) * 0.11 +
                    ripple * (0.008 + 0.07 * s.level));
            return c + Offset(math.cos(a), math.sin(a)) * r;
          }(),
      ];
      final colour = inks.at(layer / 2);
      canvas.drawPath(
        smooth(points, closed: true),
        Paint()
          ..shader = Gradient.radial(c, short * 0.45, [
            colour.withValues(alpha: layer == 0 ? 0.95 : 0.4),
            colour.withValues(alpha: layer == 0 ? 0.55 : 0.12),
          ]),
      );
    }
  }
}

class _Spark {
  double x = 0, y = 0, vx = 0, vy = 0, life = 0, hue = 0;
}

/// A firework on every beat, and sparks from whatever is loud between.
class FireworksScene extends Scene {
  FireworksScene([int? seed]) : _random = math.Random(seed);

  final math.Random _random;
  final List<_Spark> _sparks = [for (var i = 0; i < 420; i++) _Spark()];
  int _next = 0, _beats = -1;
  double _due = 0;

  @override
  bool get busy => _sparks.any((s) => s.life > 0);

  void _burst(double x, double y, int count, double speed, double hue) {
    for (var i = 0; i < count; i++) {
      final s = _sparks[_next = (_next + 1) % _sparks.length];
      final a = _random.nextDouble() * math.pi * 2;
      final v = speed * (0.35 + 0.65 * _random.nextDouble());
      s
        ..x = x
        ..y = y
        ..vx = math.cos(a) * v
        ..vy = math.sin(a) * v
        ..life = 0.7 + 0.5 * _random.nextDouble()
        ..hue = hue + (_random.nextDouble() - 0.5) * 0.2;
    }
  }

  @override
  void step(double dt, Sound s) {
    if (_beats >= 0 && s.beats != _beats) {
      _burst(
        0.15 + 0.7 * _random.nextDouble(),
        0.15 + 0.4 * _random.nextDouble(),
        50 + (s.bass * 50).round(),
        0.35 + 0.35 * s.level,
        _random.nextDouble(),
      );
    }
    _beats = s.beats;
    _due += dt * s.level * 60;
    while (_due >= 1) {
      _due -= 1;
      // Where the sound is: bass on the left.
      final at = _random.nextDouble();
      if (_random.nextDouble() < s.sample(at)) {
        _burst(at, 0.98, 1, 0.1, at);
        _sparks[_next].vy = -0.35 - 0.6 * s.sample(at);
      }
    }
    for (final p in _sparks) {
      if (p.life <= 0) continue;
      p
        ..life -= dt
        ..vy += 0.45 * dt
        ..vx *= 1 - 0.9 * dt
        ..x += p.vx * dt
        ..y += p.vy * dt;
    }
  }

  @override
  void paint(Canvas canvas, Size size, Sound s, Inks inks) {
    final pen = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = math.max(1.6, size.shortestSide * 0.01);
    final long = size.shortestSide;
    for (final p in _sparks) {
      if (p.life <= 0) continue;
      final at = Offset(size.width * p.x, size.height * p.y);
      pen.color = inks.at(p.hue).withValues(alpha: p.life.clamp(0.0, 1.0));
      canvas.drawLine(at, at - Offset(p.vx, p.vy) * long * 0.05, pen);
    }
    if (!busy) {
      // The ground, so that a quiet room is not an empty tile.
      canvas.drawLine(
        Offset(size.width * 0.3, size.height * 0.97),
        Offset(size.width * 0.7, size.height * 0.97),
        pen..color = inks.at(0.5).withValues(alpha: 0.35),
      );
    }
  }
}

/// Stars coming past, as fast as it is loud.
class WarpScene extends Scene {
  WarpScene([int? seed]) {
    final random = math.Random(seed);
    for (var i = 0; i < 240; i++) {
      _stars.add([
        random.nextDouble() * 2 - 1,
        random.nextDouble() * 2 - 1,
        random.nextDouble(),
      ]);
    }
  }

  final List<List<double>> _stars = [];
  double _speed = 0;

  @override
  void step(double dt, Sound s) {
    final to = s.level * 0.9 + s.beat * 0.8;
    _speed += (to - _speed) * math.min(1, dt * 7);
    for (final star in _stars) {
      star[2] -= dt * _speed;
      if (star[2] <= 0.03) star[2] += 0.97;
    }
  }

  @override
  void paint(Canvas canvas, Size size, Sound s, Inks inks) {
    final c = size.center(Offset.zero);
    final far = size.longestSide * 0.35;
    final pen = Paint()..strokeCap = StrokeCap.round;
    for (var i = 0; i < _stars.length; i++) {
      final [x, y, z] = _stars[i];
      final at = Offset(x, y) * (far / (z + 0.08));
      final tail = Offset(x, y) * (far / (z + 0.1 + _speed * 0.09));
      final near = 1 - z;
      pen
        ..strokeWidth = math.max(1, size.shortestSide * 0.011 * near)
        ..color = Color.lerp(
          inks.text,
          inks.at(i / _stars.length),
          0.7,
        )!.withValues(alpha: 0.15 + 0.85 * near * near);
      canvas.drawLine(c + tail, c + at, pen);
    }
  }
}

/// Down a tunnel whose walls the sound pushes at.
class TunnelScene extends Scene {
  double _far = 0, _twist = 0;

  @override
  void step(double dt, Sound s) {
    _far += dt * (s.level * 1.3 + s.beat * 0.7);
    _twist += dt * s.mid * 0.9;
  }

  @override
  void paint(Canvas canvas, Size size, Sound s, Inks inks) {
    final c = size.center(Offset.zero);
    const rings = 14, sides = 6;
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    for (var i = 0; i < rings; i++) {
      final z = (i + 1 - _far % 1) / rings;
      final number = i + _far.floor();
      final r = size.longestSide * 0.09 / (z + 0.06);
      final v = s.sample(z);
      final path = Path();
      for (var k = 0; k < sides; k++) {
        final a = k / sides * math.pi * 2 + _twist + z * 1.6;
        final p = c + Offset(math.cos(a), math.sin(a)) * r * (1 + 0.28 * v);
        k == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
      }
      pen
        ..strokeWidth = math.max(1.2, size.shortestSide * 0.012 * (1.1 - z))
        ..color = inks
            .at((number % 7) / 6)
            .withValues(alpha: ((1 - z) * (0.35 + 0.65 * v)).clamp(0.08, 1.0));
      canvas.drawPath(path..close(), pen);
    }
  }
}

/// The sound folded over and over, as a kaleidoscope does it.
class KaleidoscopeScene extends Scene {
  double _turn = 0, _time = 0;

  @override
  void step(double dt, Sound s) {
    _turn += dt * s.level * 0.5;
    _time += dt * (s.level * 1.6);
  }

  @override
  void paint(Canvas canvas, Size size, Sound s, Inks inks) {
    const folds = 8;
    final reach = size.shortestSide * 0.49;
    // One slice, drawn sixteen times over.
    final petals = <(Path, Color)>[];
    for (var k = 0; k < 7; k++) {
      final at = k / 6, v = s.sample(at);
      final from = reach * (0.06 + 0.12 * k), long = reach * (0.06 + 0.42 * v);
      final lean = 0.2 * math.sin(_time + k * 1.3) + 0.18;
      final tip = Offset(
        math.cos(lean) * math.min(reach, from + long),
        math.sin(lean) * math.min(reach, from + long),
      );
      final root = Offset(from, 0);
      final side = Offset(-(tip - root).dy, (tip - root).dx) * 0.3;
      final mid = (root + tip) / 2;
      petals.add((
        Path()
          ..moveTo(root.dx, root.dy)
          ..quadraticBezierTo((mid + side).dx, (mid + side).dy, tip.dx, tip.dy)
          ..quadraticBezierTo(
            (mid - side).dx,
            (mid - side).dy,
            root.dx,
            root.dy,
          ),
        inks.at(at).withValues(alpha: 0.35 + 0.45 * v),
      ));
    }
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.rotate(_turn);
    final p = Paint();
    for (var f = 0; f < folds; f++) {
      for (final flip in const [1.0, -1.0]) {
        canvas.save();
        canvas.scale(1, flip);
        for (final (path, colour) in petals) {
          canvas.drawPath(path, p..color = colour);
        }
        canvas.restore();
      }
      canvas.rotate(math.pi * 2 / folds);
    }
    canvas.restore();
  }
}
