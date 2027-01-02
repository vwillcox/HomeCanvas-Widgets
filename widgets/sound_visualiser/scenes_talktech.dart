import 'dart:math' as math;
import 'dart:ui';

import 'scene.dart';
import 'sound_analyser.dart';
import 'talktech_logo.dart';

const _white = Color(0xFFFFFFFF);

/// Puts [bounds] in the middle of [size], filling [share] of it, and returns
/// how many pixels one of its units is.
double _fit(Canvas canvas, Size size, Rect bounds, double share) {
  final k =
      math.min(size.width / bounds.width, size.height / bounds.height) * share;
  canvas
    ..translate(size.width / 2, size.height / 2)
    ..scale(k)
    ..translate(-bounds.center.dx, -bounds.center.dy);
  return k;
}

/// [path] from [from] to [to] of its length, 0–1.
Path _part(Path path, double from, double to) {
  final m = path.computeMetrics().first;
  return m.extractPath(
    m.length * from.clamp(0.0, 1.0),
    m.length * to.clamp(0.0, 1.0),
  );
}

/// The logo, dancing: each letter to a part of the sound of its own, the
/// slash swinging with the treble, the panel and the box breathing with the
/// bass, and a current sent down the slash and round the box on each beat.
class LogoScene extends Scene {
  /// How high each of the thirteen is, and how fast it is going.
  final _high = List<double>.filled(13, 0), _speed = List<double>.filled(13, 0);
  double _swell = 0, _swing = 0, _time = 0;
  int _beats = -1;

  /// Where the current has got to: 0–1 down the slash, 1–2 round the box.
  double _current = 9;

  @override
  bool get busy =>
      _current < 2.4 ||
      _swell > 0.002 ||
      _speed.any((v) => v.abs() > 0.01) ||
      _high.any((v) => v.abs() > 0.002);

  @override
  void step(double dt, Sound s) {
    _time += dt;
    for (var i = 0; i < 13; i++) {
      // On springs, so they bounce and settle.
      final to = s.sample(i / 12);
      for (var left = dt; left > 0; left -= 0.008) {
        final t = math.min(left, 0.008);
        _speed[i] += ((to - _high[i]) * 320 - _speed[i] * 17) * t;
        _high[i] += _speed[i] * t;
      }
    }
    _swell += (math.max(s.bass, s.beat * 0.8) - _swell) * math.min(1, dt * 12);
    _swing = s.treble * math.sin(_time * 9);
    if (_beats >= 0 && s.beats != _beats && _current > 1) _current = 0;
    _beats = s.beats;
    if (_current < 3) _current += dt * 3.4;
  }

  @override
  void paint(Canvas canvas, Size size, Sound s, Inks inks) {
    const b = TalktechLogo.bounds;
    canvas.save();
    _fit(canvas, size, b, 0.86 + 0.08 * _swell);

    // Echoes of the outline going out behind, one for each part.
    final echo = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    for (var i = 3; i >= 1; i--) {
      final v = [s.bass, s.mid, s.treble][i - 1];
      if (v < 0.02) continue;
      final out = i * 4.0 + v * 6;
      echo.color = Color.lerp(
        TalktechLogo.blue,
        TalktechLogo.crimson,
        (i - 1) / 2,
      )!.withValues(alpha: (v * 0.7).clamp(0.0, 1.0));
      canvas.drawRect(Rect.fromLTRB(-out, -out, 397 + out, 80 + out), echo);
    }

    final fill = Paint();
    canvas.drawPath(
      TalktechLogo.panel,
      fill..color = Color.lerp(TalktechLogo.blue, _white, 0.22 * s.beat)!,
    );
    canvas.drawPath(
      TalktechLogo.inside,
      fill..color = TalktechLogo.crimson.withValues(alpha: 0.05 + 0.3 * _swell),
    );
    canvas.drawPath(TalktechLogo.box, fill..color = TalktechLogo.crimson);

    void letter(Path path, int i, Color colour) {
      final h = _high[i];
      final box = path.getBounds();
      canvas.save();
      // From its foot: up, and a little taller.
      canvas.translate(box.center.dx, 54 - h * 9);
      canvas.scale(1 + 0.05 * h, 1 + 0.42 * h);
      canvas.translate(-box.center.dx, -54);
      canvas.drawPath(path, fill..color = colour);
      canvas.restore();
    }

    for (var i = 0; i < 8; i++) {
      letter(TalktechLogo.talktech[i], i, _white);
    }
    for (var i = 0; i < 5; i++) {
      letter(
        TalktechLogo.info[i],
        8 + i,
        Color.lerp(
          TalktechLogo.crimson,
          _white,
          0.5 * _high[8 + i].clamp(0, 1),
        )!,
      );
    }

    final middle = TalktechLogo.slash.getBounds().center;
    canvas.save();
    canvas.translate(middle.dx, middle.dy);
    canvas.rotate(_swing * 0.05);
    canvas.scale(1 + 0.5 * s.beat, 1 + 0.16 * _swell);
    canvas.translate(-middle.dx, -middle.dy);
    canvas.drawPath(TalktechLogo.slash, fill..color = TalktechLogo.crimson);
    canvas.restore();

    for (final (line, at) in [
      (TalktechLogo.slashLine, _current),
      (TalktechLogo.boxLine, _current - 1),
    ]) {
      if (at <= 0 || at >= 1.4) continue;
      glow(canvas, _part(line, at - 0.4, at), const Color(0xFFFFD9E6), 2.2);
    }
    canvas.restore();
  }
}

/// The logo as an equaliser: bars rise inside the panel and the box, and the
/// name stands in front of them.
class LogoBarsScene extends Scene {
  @override
  void paint(Canvas canvas, Size size, Sound s, Inks inks) {
    canvas.save();
    _fit(canvas, size, TalktechLogo.bounds, 0.94);
    final fill = Paint();

    void bars(
      Path within,
      Rect area,
      int count,
      double from,
      double to,
      Color low,
      Color high,
    ) {
      canvas.save();
      canvas.clipPath(within);
      final slot = area.width / count;
      for (var i = 0; i < count; i++) {
        final v = s.sample(from + (to - from) * i / (count - 1));
        final h = math.max(2.0, v * area.height);
        canvas.drawRect(
          Rect.fromLTWH(
            area.left + slot * i + slot * 0.1,
            area.bottom - h,
            slot * 0.8,
            h,
          ),
          fill..color = Color.lerp(low, high, v)!,
        );
      }
      canvas.restore();
    }

    canvas.drawPath(
      TalktechLogo.panel,
      fill..color = TalktechLogo.blue.withValues(alpha: 0.35),
    );
    bars(
      TalktechLogo.panel,
      const Rect.fromLTRB(0, 0, 266, 80),
      26,
      0,
      0.66,
      TalktechLogo.blue,
      const Color(0xFF5CC4FF),
    );
    bars(
      TalktechLogo.inside,
      const Rect.fromLTRB(257, 3, 394, 77),
      14,
      0.66,
      1,
      TalktechLogo.crimson.withValues(alpha: 0.55),
      const Color(0xFFFF6B9B),
    );
    canvas.drawPath(TalktechLogo.box, fill..color = TalktechLogo.crimson);
    for (final p in TalktechLogo.talktech) {
      canvas.drawPath(p, fill..color = _white);
    }
    // Crimson on crimson bars would be lost: white as they rise behind it.
    final info = Color.lerp(
      TalktechLogo.crimson,
      _white,
      (s.treble * 3).clamp(0.0, 1.0),
    )!;
    for (final p in TalktechLogo.info) {
      canvas.drawPath(p, fill..color = info);
    }
    canvas.drawPath(
      TalktechLogo.slash,
      fill..color = Color.lerp(TalktechLogo.crimson, _white, 0.7 * s.beat)!,
    );
    canvas.restore();
  }
}

/// The mark in the middle of a ring of sound, throwing its own outline out
/// on every beat and coming apart along the slash when it is loud.
class LogoPulseScene extends Scene {
  final List<double> _echoes = [];
  double _swell = 0, _apart = 0, _turn = 0;
  int _beats = -1;

  @override
  bool get busy => _echoes.isNotEmpty || _swell > 0.002;

  @override
  void step(double dt, Sound s) {
    if (_beats >= 0 && s.beats != _beats) _echoes.add(0);
    _beats = s.beats;
    for (var i = 0; i < _echoes.length; i++) {
      _echoes[i] += dt * 1.1;
    }
    _echoes.removeWhere((e) => e >= 1);
    _swell += (math.max(s.bass, s.beat) - _swell) * math.min(1, dt * 14);
    _apart += (s.level - _apart) * math.min(1, dt * 8);
    _turn += dt * s.level * 0.5;
  }

  @override
  void paint(Canvas canvas, Size size, Sound s, Inks inks) {
    final short = size.shortestSide;
    final c = size.center(Offset.zero);
    final pen = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = math.max(1.5, short * 0.011);
    const n = 80;
    for (var i = 0; i < n; i++) {
      final at = 1 - (i / n * 2 - 1).abs();
      final v = s.sample(at);
      final a = _turn + i / n * math.pi * 2 + math.pi / 2;
      final d = Offset(math.cos(a), math.sin(a));
      final r = short * (0.335 + 0.02 * _swell);
      pen.color = Color.lerp(TalktechLogo.blue, TalktechLogo.crimson, at)!;
      canvas.drawLine(c + d * r, c + d * (r + short * (0.004 + 0.13 * v)), pen);
    }

    const b = TalktechLogo.markBounds;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;
    for (final e in _echoes) {
      canvas.save();
      _fit(canvas, size, b, 0.4 + 0.75 * e);
      final fade = (1 - e) * 0.7;
      canvas.drawPath(
        TalktechLogo.markPanel,
        line..color = TalktechLogo.blue.withValues(alpha: fade),
      );
      canvas.drawPath(
        TalktechLogo.markBox,
        line..color = TalktechLogo.crimson.withValues(alpha: fade),
      );
      canvas.restore();
    }

    canvas.save();
    _fit(canvas, size, b, 0.4 + 0.06 * _swell);
    final fill = Paint();
    final gap = _apart * 5;
    canvas.save();
    canvas.translate(-gap, 0);
    canvas.drawPath(
      TalktechLogo.markPanel,
      fill..color = Color.lerp(TalktechLogo.blue, _white, 0.25 * s.beat)!,
    );
    canvas.drawPath(TalktechLogo.markT, fill..color = _white);
    canvas.restore();
    canvas.save();
    canvas.translate(gap, 0);
    canvas.drawPath(
      TalktechLogo.markInside,
      fill..color = TalktechLogo.crimson.withValues(alpha: 0.35 * _swell),
    );
    canvas.drawPath(TalktechLogo.markBox, fill..color = TalktechLogo.crimson);
    canvas.drawPath(
      TalktechLogo.markDot,
      fill..color = Color.lerp(TalktechLogo.crimson, _white, s.treble)!,
    );
    canvas.restore();
    canvas.drawPath(TalktechLogo.markSlash, fill..color = TalktechLogo.crimson);
    canvas.restore();
  }
}
