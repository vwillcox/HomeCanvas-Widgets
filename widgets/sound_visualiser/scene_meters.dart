import 'dart:math' as math;

import 'package:flutter/painting.dart';

import 'scene.dart';
import 'sound_analyser.dart';

/// A needle with a weight to it.
class Needle {
  double at = 0, _speed = 0;

  /// The loudest there has been, where the peak needle waits.
  double peak = 0;
  double _held = 0;

  /// How long the lamp has left to be lit.
  double lamp = 0;

  /// Moves towards [to] for [dt] seconds. A VU meter's needle takes 300 ms
  /// to get there, and goes a hair past it.
  void step(double to, double dt, {required double hold, bool quick = false}) {
    final stiff = quick ? 38.0 : 16.0;
    // In small steps, so that a late frame does not fling it off the dial.
    for (var left = dt; left > 0; left -= 0.005) {
      final t = math.min(left, 0.005);
      _speed += ((to - at) * stiff * stiff - _speed * 2 * 0.82 * stiff) * t;
      at += _speed * t;
    }
    at = at.clamp(0.0, 1.04);
    if (at >= peak) {
      peak = at;
      _held = hold;
    } else if (_held > 0) {
      _held -= dt;
    } else {
      peak = math.max(at, peak - dt * 0.45);
    }
    lamp = at > MetersScene.zero
        ? math.max(0.15, hold)
        : math.max(0, lamp - dt);
  }

  bool get moving =>
      at > 0.002 || _speed.abs() > 0.002 || peak > 0.002 || lamp > 0;
}

/// VU meters: one dial for the room, two for left and right, or up to eight
/// that share the sound out from bass to treble.
class MetersScene extends Scene {
  MetersScene(this.setup)
    : needles = [
        for (var i = 0; i < setup.dials.clamp(1, MeterSetup.most); i++)
          Needle(),
      ];

  final MeterSetup setup;
  final List<Needle> needles;

  /// The marks on the dial, in VU. It is the voltage that moves the needle,
  /// so they crowd together at the quiet end.
  static const marks = [-20, -10, -7, -5, -3, -2, -1, 0, 1, 2, 3];

  /// How far round the dial [vu] is, 0–1.
  static double place(double vu) {
    double volts(double v) => math.pow(10, v / 20).toDouble();
    return (volts(vu) - volts(-20)) / (volts(3) - volts(-20));
  }

  /// Where the red begins.
  static final double zero = place(0);

  /// How far round the dial a loudness of [v], 0–1, is: nothing is at −20 VU
  /// and the top of it at +3.
  static double deflection(double v) => place(-20 + 23 * v);

  @override
  bool get busy => needles.any((n) => n.moving);

  /// What dial [i] of [count] shows, 0–1.
  static double reading(Sound s, int i, int count) {
    if (count == 1) return s.loud;
    if (count == 2) return i == 0 ? s.left : s.right;
    final from = Sound.bandCount * i ~/ count;
    final to = Sound.bandCount * (i + 1) ~/ count;
    // The mean of the louder half: one note is enough to move a needle,
    // and one stray band is not enough to pin it.
    final part = s.now.sublist(from, to)..sort();
    final top = part.sublist(part.length ~/ 2);
    return top.reduce((a, b) => a + b) / top.length;
  }

  /// What is lettered under dial [i] of [count].
  static String label(int i, int count) => switch (count) {
    1 => 'VU',
    2 => i == 0 ? 'L' : 'R',
    _ => () {
      // The pitch at the middle of its share.
      final at = (i + 0.5) / count;
      final hz = 45 * math.pow(SoundAnalyser.sampleRate * 0.45 / 45, at);
      return hz >= 1000
          ? '${(hz / 1000).toStringAsFixed(hz < 9950 ? 1 : 0)}k'
          : '${(hz / 10).round() * 10}';
    }(),
  };

  @override
  void step(double dt, Sound s) {
    for (var i = 0; i < needles.length; i++) {
      needles[i].step(
        deflection(reading(s, i, needles.length)),
        dt,
        hold: setup.hold,
        quick: setup.quick,
      );
    }
  }

  /// How the dials are laid out in [size]: the columns that let each be
  /// biggest.
  static int columns(int count, Size size) {
    var best = 1, widest = 0.0;
    for (var c = 1; c <= count; c++) {
      final rows = (count / c).ceil();
      final w = math.min(size.width / c, size.height / rows * _shape);
      if (w > widest + 0.5) {
        widest = w;
        best = c;
      }
    }
    return best;
  }

  /// A dial's width to its height.
  static const double _shape = 1.55;

  @override
  void paint(Canvas canvas, Size size, Sound s, Inks inks) {
    final n = needles.length;
    final cols = columns(n, size), rows = (n / cols).ceil();
    final cellW = size.width / cols, cellH = size.height / rows;
    final w = math.min(cellW, cellH * _shape) * 0.96, h = w / _shape;
    for (var i = 0; i < n; i++) {
      final row = i ~/ cols;
      // A last row that isn't full sits in the middle.
      final inRow = math.min(cols, n - row * cols);
      final x = (size.width - inRow * cellW) / 2 + (i % cols + 0.5) * cellW;
      final y = (row + 0.5) * cellH;
      canvas.save();
      canvas.translate(x - w / 2, y - h / 2);
      _dial(canvas, Size(w, h), needles[i], label(i, n), inks);
      canvas.restore();
    }
  }

  ({List<Color> face, Color ink, Color red, Color needle, Color rim}) _look(
    Inks inks,
  ) => switch (setup.face) {
    'black' => (
      face: const [Color(0xFF26282C), Color(0xFF0C0D0F)],
      ink: const Color(0xFFE9E6DC),
      red: const Color(0xFFFF4D3D),
      needle: const Color(0xFFFFB347),
      rim: const Color(0xFF5B5F66),
    ),
    'blue' => (
      face: const [Color(0xFF1FA7E0), Color(0xFF05385F)],
      ink: const Color(0xFFE6FAFF),
      red: const Color(0xFFFFB0A6),
      needle: const Color(0xFFFFFFFF),
      rim: const Color(0xFF0A1A26),
    ),
    'theme' => (
      face: [
        Color.lerp(inks.back, inks.text, 0.14)!.withValues(alpha: 1),
        Color.lerp(inks.back, inks.text, 0.05)!.withValues(alpha: 1),
      ],
      ink: inks.text,
      red: inks.at(1),
      needle: inks.at(0),
      rim: inks.at(0).withValues(alpha: 0.5),
    ),
    _ => (
      face: const [Color(0xFFFFF4D2), Color(0xFFE9CD8B)],
      ink: const Color(0xFF2B2418),
      red: const Color(0xFFC6261B),
      needle: const Color(0xFF1A1611),
      rim: const Color(0xFF3A332A),
    ),
  };

  void _dial(Canvas canvas, Size size, Needle n, String name, Inks inks) {
    final w = size.width, h = size.height;
    final look = _look(inks);
    final box = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(h * 0.09),
    );
    canvas.drawRRect(
      box,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0, 0.5),
          radius: 0.95,
          colors: look.face,
        ).createShader(Offset.zero & size),
    );
    canvas.save();
    canvas.clipRRect(box);

    final pivot = Offset(w / 2, h * 1.06);
    final r = h * 0.76;
    const sweep = 0.86;
    Offset at(double place, double radius) {
      final a = -math.pi / 2 + (place * 2 - 1) * sweep;
      return pivot + Offset(math.cos(a), math.sin(a)) * radius;
    }

    Paint pen(Color c, double width) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.8, h * width)
      ..color = c;
    void arc(double from, double to, Paint p) => canvas.drawArc(
      Rect.fromCircle(center: pivot, radius: r),
      -math.pi / 2 + (from * 2 - 1) * sweep,
      (to - from) * 2 * sweep,
      false,
      p,
    );
    arc(0, zero, pen(look.ink, 0.012));
    arc(zero, 1, pen(look.red, 0.04));
    // A small dial has room for only some of the numbers.
    final few = h < 90;
    for (final m in marks) {
      final place = MetersScene.place(m.toDouble());
      final c = m >= 0 ? look.red : look.ink;
      canvas.drawLine(at(place, r), at(place, r + h * 0.055), pen(c, 0.012));
      if (few && !const [-20, -5, 0, 3].contains(m)) continue;
      if (h < 44) continue;
      _text(
        canvas,
        m > 0 && !few ? '+$m' : '${m.abs()}',
        at(place, r + h * 0.115),
        h * (few ? 0.1 : 0.068),
        c,
        inks.font,
      );
    }
    _text(
      canvas,
      name,
      Offset(w / 2, h * (name == 'VU' ? 0.62 : 0.64)),
      h * 0.15,
      look.ink.withValues(alpha: 0.85),
      inks.font,
      bold: true,
    );

    if (setup.peakLamp) {
      final on = (n.lamp / 0.15).clamp(0.0, 1.0);
      final spot = Offset(w * 0.91, h * 0.84);
      const red = Color(0xFFFF2A1A);
      if (on > 0) {
        canvas.drawCircle(
          spot,
          h * 0.1,
          Paint()..color = red.withValues(alpha: 0.28 * on),
        );
      }
      canvas.drawCircle(
        spot,
        h * 0.045,
        Paint()..color = Color.lerp(const Color(0xFF5A1410), red, on)!,
      );
    }
    if (setup.peakNeedle) {
      canvas.drawLine(
        at(n.peak, h * 0.3),
        at(n.peak, r + h * 0.03),
        pen(look.red, 0.009),
      );
    }
    // Its shadow on the card, then the needle.
    final shade = Offset(h * 0.012, h * 0.016);
    canvas.drawLine(
      pivot + shade,
      at(n.at, r + h * 0.05) + shade,
      pen(const Color(0x33000000), 0.016),
    );
    canvas.drawLine(pivot, at(n.at, r + h * 0.05), pen(look.needle, 0.015));
    canvas.drawCircle(pivot, h * 0.17, Paint()..color = look.rim);
    canvas.restore();
    canvas.drawRRect(box.deflate(h * 0.012), pen(look.rim, 0.024));
  }

  /// Laid out once and kept, as the lettering never changes: making it again
  /// for every frame is most of the cost of a dial.
  final Map<(String, double, Color), TextPainter> _lettering = {};

  void _text(
    Canvas canvas,
    String text,
    Offset middle,
    double size,
    Color colour,
    String? font, {
    bool bold = false,
  }) {
    if (_lettering.length > 120) _lettering.clear();
    final p = _lettering.putIfAbsent(
      (text, size, colour),
      () => TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            color: colour,
            fontSize: size,
            height: 1,
            fontFamily: font,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(),
    );
    p.paint(canvas, middle - Offset(p.width / 2, p.height / 2));
  }
}
