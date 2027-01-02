import 'package:flutter/material.dart';

import 'package:home_canvas/dashboard/dashboard_theme.dart';
import 'package:home_canvas/dashboard/widget_registry.dart';
import 'package:home_canvas/l10n/l10n.dart';

import 'scene.dart';
import 'scene_meters.dart';
import 'scenes_motion.dart';
import 'scenes_spectrum.dart';
import 'scenes_talktech.dart';

/// The pictures there are, by the name a dashboard saves them as, in the
/// order they are gone through.
const Map<String, String> styleNames = {
  'bars': 'Spectrum bars',
  'mirror': 'Mirrored bars',
  'lamps': 'Hi-fi lamps',
  'meters': 'VU meters',
  'scope': 'Oscilloscope',
  'ring': 'Ring',
  'waterfall': 'Waterfall',
  'ridges': 'Ridges',
  'aurora': 'Aurora',
  'liquid': 'Liquid',
  'fireworks': 'Fireworks',
  'warp': 'Star warp',
  'tunnel': 'Tunnel',
  'kaleidoscope': 'Kaleidoscope',
  'logo': 'Talktech logo, dancing',
  'logo_bars': 'Talktech logo, equaliser',
  'logo_pulse': 'Talktech mark, pulsing',
};

Scene sceneFor(String style, MeterSetup meters) => switch (style) {
  'mirror' => MirrorScene(),
  'lamps' => LampsScene(),
  'meters' => MetersScene(meters),
  'scope' => ScopeScene(),
  'ring' => RingScene(),
  'waterfall' => WaterfallScene(),
  'ridges' => RidgesScene(),
  'aurora' => AuroraScene(),
  'liquid' => LiquidScene(),
  'fireworks' => FireworksScene(),
  'warp' => WarpScene(),
  'tunnel' => TunnelScene(),
  'kaleidoscope' => KaleidoscopeScene(),
  'logo' => LogoScene(),
  'logo_bars' => LogoBarsScene(),
  'logo_pulse' => LogoPulseScene(),
  _ => BarsScene(),
};

/// The style [by] places on from [style], round and round.
String styleAfter(String style, int by) {
  final all = styleNames.keys.toList();
  return all[(all.indexOf(style) + by) % all.length];
}

/// Its name in the panel's language: the editor's own list has it.
String styleName(String style) =>
    L10n.instance.lookup(
      'widget.sound_visualiser.option.style.choice.$style',
    ) ??
    styleNames[style] ??
    style;

const Map<String, String> colourNames = {
  'rainbow': 'Violet to pink',
  'theme': 'The theme’s',
  'talktech': 'Talktech blue and crimson',
  'hifi': 'Green to red',
  'fire': 'Fire',
  'ocean': 'Ocean',
  'plain': 'Plain',
};

/// The colours for [colours], on a tile of [theme] or, if [dark], on the
/// black of the whole screen.
Inks inksFor(String colours, DashboardTheme theme, {bool dark = false}) {
  final text = dark ? Colors.white : theme.textPrimary;
  final List<Color> sweep = switch (colours) {
    'theme' => _themes(theme),
    'talktech' => const [
      Color(0xFF1483C9),
      Color(0xFF5B6FC4),
      Color(0xFFD91B5C),
    ],
    'hifi' => const [
      Color(0xFF2FD36B),
      Color(0xFF7BDB4A),
      Color(0xFFFFC73A),
      Color(0xFFFF4B3A),
    ],
    'fire' => const [
      Color(0xFFE0301E),
      Color(0xFFFF7A1A),
      Color(0xFFFFC233),
      Color(0xFFFFE9A0),
    ],
    'ocean' => const [
      Color(0xFF2456C9),
      Color(0xFF1C9CD8),
      Color(0xFF25D0C0),
      Color(0xFFA5F2DC),
    ],
    'plain' => [text],
    _ => const [
      Color(0xFF7C4DFF),
      Color(0xFF448AFF),
      Color(0xFF18E0E8),
      Color(0xFF4CE07A),
      Color(0xFFFFC24B),
      Color(0xFFFF5E8A),
    ],
  };
  return Inks(
    sweep: sweep,
    text: text,
    back: dark ? Colors.black : theme.solidSurface,
    font: theme.fontFamily,
  );
}

/// A console's own blocks of colour, or the accent and its neighbours.
List<Color> _themes(DashboardTheme t) {
  if (t.palette.length > 1) return t.palette;
  final hsl = HSLColor.fromColor(t.accent);
  return [
    hsl.withHue((hsl.hue - 35) % 360).toColor(),
    t.accent,
    hsl.withHue((hsl.hue + 35) % 360).toColor(),
  ];
}

/// A tile's settings, read.
class VisualiserSetup {
  VisualiserSetup(this.w);

  final DashboardWidgetContext w;

  String get style {
    final s = w.option('style', 'bars');
    return styleNames.containsKey(s) ? s : 'bars';
  }

  String get colours => w.option('colours', 'rainbow');

  /// Seconds before it changes by itself; 0 for never.
  int get every {
    final s = w.option('every', 0);
    return s <= 0 ? 0 : s.clamp(5, 3600);
  }

  /// As [RoomSound.choice] has it.
  String get microphone => switch (w.option('microphone', 'all')) {
    'default' => '',
    'named' => w.option('microphoneName', '').trim(),
    _ => '*',
  };

  double get keen => switch (w.option('sensitivity', 'normal')) {
    'low' => -1,
    'high' => 1,
    _ => 0,
  };

  MeterSetup get meters => MeterSetup(
    dials: (int.tryParse(w.option('dials', '2')) ?? 2).clamp(
      1,
      MeterSetup.most,
    ),
    face: w.option('face', 'cream'),
    peakNeedle: w.option('peakNeedle', true),
    peakLamp: w.option('peakLamp', true),
    hold: w.option('peakHold', 1.5).clamp(0.0, 10.0),
    quick: w.option('needle', 'classic') == 'quick',
  );
}
