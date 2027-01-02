import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'scene.dart';
import 'sound_analyser.dart';

/// How many bars suit a picture this wide.
int barsFor(double width) => (width / 15).floor().clamp(10, Sound.bandCount);

double _bar(Sound s, int i, int count) =>
    s.sample(count == 1 ? 0 : i / (count - 1));

/// Bars from the bottom, each with a cap that hangs and then drops.
class BarsScene extends Scene {
  final _caps = Float64List(Sound.bandCount);
  final _fall = Float64List(Sound.bandCount);

  @override
  bool get busy => _caps.any((c) => c > 0.001);

  @override
  void step(double dt, Sound s) {
    for (var i = 0; i < Sound.bandCount; i++) {
      if (s.bands[i] >= _caps[i]) {
        _caps[i] = s.bands[i];
        _fall[i] = -0.35;
      } else {
        _fall[i] += dt * 1.6;
        if (_fall[i] > 0) {
          _caps[i] = math.max(s.bands[i], _caps[i] - _fall[i] * dt);
        }
      }
    }
  }

  @override
  void paint(Canvas canvas, Size size, Sound s, Inks inks) {
    final n = barsFor(size.width);
    final slot = size.width / n, w = slot * 0.72;
    final cap = math.max(2.0, size.height * 0.012);
    final p = Paint();
    for (var i = 0; i < n; i++) {
      final v = _bar(s, i, n), x = slot * i + (slot - w) / 2;
      final h = math.max(cap, v * (size.height - cap * 3));
      final c = inks.at(i / (n - 1));
      final box = Rect.fromLTWH(x, size.height - h, w, h);
      p.shader = Gradient.linear(box.topCenter, box.bottomCenter, [
        c,
        c.withValues(alpha: 0.35),
      ]);
      canvas.drawRRect(RRect.fromRectAndRadius(box, Radius.circular(w / 5)), p);
      final at = _caps[(i / (n - 1) * (Sound.bandCount - 1)).round()];
      final y = size.height - math.max(v, at) * (size.height - cap * 3);
      p
        ..shader = null
        ..color = inks.text.withValues(alpha: 0.85);
      canvas.drawRect(Rect.fromLTWH(x, y - cap * 2.5, w, cap), p);
    }
  }
}

/// Bars growing both ways from the middle, bass in the centre.
class MirrorScene extends Scene {
  @override
  void paint(Canvas canvas, Size size, Sound s, Inks inks) {
    final half = (barsFor(size.width) / 2).ceil() + 4;
    final slot = size.width / (half * 2), w = slot * 0.6;
    final p = Paint();
    for (var i = 0; i < half; i++) {
      final at = i / (half - 1);
      final h = math.max(w, s.sample(at) * size.height * 0.96);
      p.color = inks.at(at);
      for (final x in [
        size.width / 2 + slot * (i + 0.5),
        size.width / 2 - slot * (i + 0.5),
      ]) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: Offset(x, size.height / 2),
              width: w,
              height: h,
            ),
            Radius.circular(w / 2),
          ),
          p,
        );
      }
    }
  }
}

/// A hi-fi's wall of little lamps: green, amber, then red.
class LampsScene extends BarsScene {
  @override
  void paint(Canvas canvas, Size size, Sound s, Inks inks) {
    final n = (barsFor(size.width) * 0.7).round();
    final slot = size.width / n;
    final rows = (size.height / math.max(7, slot * 0.42)).floor().clamp(6, 28);
    final tall = size.height / rows;
    final p = Paint();
    for (var i = 0; i < n; i++) {
      final at = n == 1 ? 0.0 : i / (n - 1);
      final lit = (_bar(s, i, n) * rows).round();
      final cap = (_caps[(at * (Sound.bandCount - 1)).round()] * rows).round();
      for (var r = 0; r < rows; r++) {
        final on = r < lit || (r == cap - 1 && cap > 0);
        final c = inks.at(r / (rows - 1));
        p.color = on ? c : c.withValues(alpha: 0.10);
        canvas.drawRect(
          Rect.fromLTWH(
            slot * i + slot * 0.1,
            size.height - tall * (r + 1) + tall * 0.14,
            slot * 0.8,
            tall * 0.72,
          ),
          p,
        );
      }
    }
  }
}

/// Bars round a circle that swells with the bass and turns with the sound.
class RingScene extends Scene {
  double _turn = 0, _swell = 0;

  @override
  void step(double dt, Sound s) {
    _turn += dt * s.level * 1.2;
    _swell += (s.bass - _swell) * math.min(1, dt * 14);
  }

  @override
  void paint(Canvas canvas, Size size, Sound s, Inks inks) {
    final short = size.shortestSide;
    final c = size.center(Offset.zero);
    final r = short * (0.2 + 0.05 * _swell);
    const n = 72;
    final p = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = math.max(1.5, short * 0.014);
    for (var i = 0; i < n; i++) {
      // Up one side and down the other, so the ends meet.
      final at = 1 - (i / n * 2 - 1).abs();
      final v = s.sample(at);
      final a = _turn + i / n * math.pi * 2 - math.pi / 2;
      final d = Offset(math.cos(a), math.sin(a));
      p.color = inks.at(at);
      canvas.drawLine(c + d * r, c + d * (r + short * (0.01 + 0.24 * v)), p);
    }
    canvas.drawCircle(
      c,
      r * 0.86,
      Paint()..color = inks.at(0.1).withValues(alpha: 0.12 + 0.4 * s.beat),
    );
  }
}

/// What has been heard, running away to the left: pitch up, time along.
class WaterfallScene extends Scene {
  static const int _past = 96;
  final _kept = Float64List(_past * Sound.bandCount);
  int _next = 0;
  double _due = 0;
  int _still = _past;

  @override
  bool get busy => _still < _past;

  @override
  void step(double dt, Sound s) {
    _due += dt;
    while (_due > 0.045) {
      _due = math.min(_due - 0.045, 0.1);
      _kept.setAll(_next * Sound.bandCount, s.bands);
      _next = (_next + 1) % _past;
      _still = s.quiet ? math.min(_still + 1, _past) : 0;
    }
  }

  @override
  void paint(Canvas canvas, Size size, Sound s, Inks inks) {
    const n = Sound.bandCount;
    final shades = [
      for (var i = 0; i < 64; i++)
        inks.at(i / 63).withValues(alpha: math.min(1, i / 26)).toARGB32(),
    ];
    final at = Float32List(_past * n * 2), ink = Int32List(_past * n);
    final corners = Uint16List((_past - 1) * (n - 1) * 6);
    var c = 0;
    for (var x = 0; x < _past; x++) {
      final row = (_next + x) % _past * n;
      for (var y = 0; y < n; y++) {
        final i = x * n + y;
        at[i * 2] = size.width * x / (_past - 1);
        at[i * 2 + 1] = size.height * (1 - y / (n - 1));
        ink[i] = shades[(_kept[row + y] * 63).round()];
        if (x == _past - 1 || y == n - 1) continue;
        corners[c++] = i;
        corners[c++] = i + 1;
        corners[c++] = i + n;
        corners[c++] = i + 1;
        corners[c++] = i + n + 1;
        corners[c++] = i + n;
      }
    }
    final mesh = Vertices.raw(
      VertexMode.triangles,
      at,
      colors: ink,
      indices: corners,
    );
    canvas.drawVertices(mesh, BlendMode.dst, Paint());
    mesh.dispose();
  }
}

/// Ridge behind ridge, each a moment of the sound, the newest in front.
class RidgesScene extends Scene {
  static const int _rows = 22;
  final List<Float64List> _past = [
    for (var i = 0; i < _rows; i++) Float64List(Sound.bandCount),
  ];
  double _due = 0;
  int _still = _rows;

  @override
  bool get busy => _still < _rows;

  @override
  void step(double dt, Sound s) {
    _due += dt;
    if (_due < 0.07) return;
    _due = 0;
    _past.insert(0, _past.removeLast()..setAll(0, s.bands));
    _still = s.quiet ? math.min(_still + 1, _rows) : 0;
  }

  @override
  void paint(Canvas canvas, Size size, Sound s, Inks inks) {
    final line = math.max(1.2, size.shortestSide * 0.005);
    final fill = Paint()..color = inks.back.withValues(alpha: 1);
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = line;
    const points = 56;
    for (var r = _rows - 1; r >= 0; r--) {
      final near = 1 - r / _rows;
      final y = size.height * (0.24 + 0.72 * near);
      final wide = size.width * (0.62 + 0.34 * near);
      final left = (size.width - wide) / 2;
      final row = [
        for (var i = 0; i < points; i++)
          () {
            final x = i / (points - 1), off = (x * 2 - 1).abs();
            // The bass in the middle, and flat at the ends.
            final b = off * (Sound.bandCount - 1), k = b.floor();
            final v = k + 1 < Sound.bandCount
                ? _past[r][k] + (_past[r][k + 1] - _past[r][k]) * (b - k)
                : _past[r][k];
            final hump = math.pow(math.cos(off * math.pi / 2), 0.8);
            return Offset(left + wide * x, y - v * hump * size.height * 0.22);
          }(),
      ];
      final ridge = smooth(row);
      canvas.drawPath(
        Path.from(ridge)
          ..lineTo(left + wide, y + line)
          ..lineTo(left, y + line)
          ..close(),
        fill,
      );
      pen.color = inks.at(1 - near).withValues(alpha: 0.25 + 0.75 * near);
      canvas.drawPath(ridge, pen);
    }
  }
}
