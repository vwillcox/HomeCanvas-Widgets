import 'dart:async';

import 'package:flutter/material.dart';

import 'package:home_canvas/dashboard/widget_registry.dart';
import 'package:home_canvas/dashboard/widgets/tile_bits.dart';
import 'package:home_canvas/l10n/l10n.dart';
import 'package:home_canvas/widgets/pause_when_hidden.dart';
import 'package:home_canvas/widgets/shown_timers.dart';

import 'full_screen.dart';
import 'microphones.dart';
import 'sound_view.dart';
import 'styles.dart';

/// The sound in the room, drawn.
class SoundVisualiserTile extends StatefulWidget {
  const SoundVisualiserTile({super.key, required this.w, this.room});

  final DashboardWidgetContext w;

  /// The panel's own microphones unless given.
  final RoomSound? room;

  @override
  State<SoundVisualiserTile> createState() => _SoundVisualiserTileState();
}

class _SoundVisualiserTileState extends State<SoundVisualiserTile>
    with PauseWhenHidden, ShownTimers {
  VisualiserSetup get _setup => VisualiserSetup(widget.w);

  RoomSound get _room =>
      widget.room ?? RoomSound.of(_setup.microphone, keen: _setup.keen);

  late String _style = _setup.style;
  Timer? _change;

  @override
  void initState() {
    super.initState();
    _again();
  }

  @override
  void didUpdateWidget(SoundVisualiserTile old) {
    super.didUpdateWidget(old);
    final before = VisualiserSetup(old.w), now = _setup;
    if (before.style != now.style) _style = now.style;
    if (before.every != now.every) _again();
  }

  void _again() {
    _change?.cancel();
    final every = _setup.every;
    if (every == 0) return;
    _change = everyWhileShown(
      Duration(seconds: every),
      () => setState(() => _style = styleAfter(_style, 1)),
    );
  }

  Future<void> _open() async {
    final setup = _setup;
    final left = await Navigator.of(context).push(
      FullScreenSound(
        room: _room,
        style: _style,
        colours: setup.colours,
        meters: setup.meters,
        theme: widget.w.theme,
        every: setup.every,
      ).route(),
    );
    // The tile stays on what was chosen there, until the panel restarts.
    if (mounted && left != null) setState(() => _style = left);
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.w.theme;
    final setup = _setup, room = _room;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _open,
      child: Stack(
        fit: StackFit.expand,
        children: [
          SoundView(
            room: room,
            style: _style,
            inks: inksFor(setup.colours, t),
            meters: setup.meters,
          ),
          ListenableBuilder(
            listenable: room,
            builder: (context, _) => switch (room.problem) {
              MicrophoneProblem.none => const SizedBox.shrink(),
              MicrophoneProblem.noTools => TileMessage(
                tr(
                  'widget.sound_visualiser.noTools',
                  'The microphones can’t be heard: PipeWire’s tools aren’t installed on this panel.',
                ),
                theme: t,
              ),
              MicrophoneProblem.notFound => TileMessage(
                tr(
                  'widget.sound_visualiser.noMicrophone',
                  'No microphone found. Plug one in, or look at the widget’s settings.',
                ),
                theme: t,
              ),
            },
          ),
        ],
      ),
    );
  }
}

final soundVisualiserWidgetType = DashboardWidgetType(
  type: 'sound_visualiser',
  name: 'Sound visualiser',
  description:
      'The sound in the room, drawn live from the panel’s microphones. '
      'Touch it for the whole screen.',
  glyph: '🎙️',
  category: WidgetCategory.photosAndMedia,
  defaultWidth: 4,
  defaultHeight: 2,
  fitsItself: true,
  options: const [
    WidgetOption(
      key: 'style',
      label: 'Style',
      kind: OptionKind.choice,
      defaultValue: 'bars',
      choices: styleNames,
      help: 'On the whole screen, swipe to go through them.',
    ),
    WidgetOption(
      key: 'every',
      label: 'Change style every (seconds)',
      kind: OptionKind.number,
      defaultValue: 0,
      help: '0 stays on the one chosen. Otherwise 5 or more.',
    ),
    WidgetOption(
      key: 'colours',
      label: 'Colours',
      kind: OptionKind.choice,
      defaultValue: 'rainbow',
      choices: colourNames,
      help: 'The Talktech logo is always in its own.',
    ),
    WidgetOption(
      key: 'dials',
      label: 'VU meters: dials',
      kind: OptionKind.choice,
      defaultValue: '2',
      choices: {
        '1': 'One: the whole room',
        '2': 'Two: left and right',
        '3': 'Three: bass, middle and treble',
        '4': 'Four, from bass to treble',
        '5': 'Five, from bass to treble',
        '6': 'Six, from bass to treble',
        '7': 'Seven, from bass to treble',
        '8': 'Eight, from bass to treble',
      },
      help:
          'Left and right need a stereo microphone, or two that both hear the '
          'room. With less, both dials show the same.',
    ),
    WidgetOption(
      key: 'face',
      label: 'VU meters: face',
      kind: OptionKind.choice,
      defaultValue: 'cream',
      choices: {
        'cream': 'Cream, lit from below',
        'black': 'Black',
        'blue': 'Blue glass',
        'theme': 'The theme’s',
      },
    ),
    WidgetOption(
      key: 'peakNeedle',
      label: 'VU meters: peak needle',
      kind: OptionKind.boolean,
      defaultValue: true,
      help: 'A second, thin needle that waits at the loudest moment.',
    ),
    WidgetOption(
      key: 'peakLamp',
      label: 'VU meters: peak lamp',
      kind: OptionKind.boolean,
      defaultValue: true,
      help: 'A red light when it goes past 0 VU.',
    ),
    WidgetOption(
      key: 'peakHold',
      label: 'VU meters: hold peaks for (seconds)',
      kind: OptionKind.number,
      defaultValue: 1.5,
    ),
    WidgetOption(
      key: 'needle',
      label: 'VU meters: needle',
      kind: OptionKind.choice,
      defaultValue: 'classic',
      choices: {
        'classic': 'Classic: a third of a second',
        'quick': 'Quick: every drum',
      },
    ),
    WidgetOption(
      key: 'microphone',
      label: 'Listen with',
      kind: OptionKind.choice,
      defaultValue: 'all',
      choices: {
        'all': 'Every microphone',
        'default': 'The panel’s default one',
        'named': 'One I name',
      },
      help:
          'Every one leaves out Bluetooth’s, as opening those spoils the '
          'music playing over them.',
    ),
    WidgetOption(
      key: 'microphoneName',
      label: 'Microphone’s name',
      defaultValue: '',
      help: 'For “One I name”: part of its name is enough, such as “Acer”.',
    ),
    WidgetOption(
      key: 'sensitivity',
      label: 'Sensitivity',
      kind: OptionKind.choice,
      defaultValue: 'normal',
      choices: {
        'low': 'Low: a loud room',
        'normal': 'Normal',
        'high': 'High: a quiet room',
      },
      help: 'It learns the room’s own noise by itself and leaves that out.',
    ),
  ],
  preview: const [
    PreviewLine('▂▅▇▆▃▅▇█▆▄▂▃▅▃▂', scale: 0.3, accent: true, centre: true),
  ],
  build: (context, w) => SoundVisualiserTile(w: w),
);

final widgetTypes = <DashboardWidgetType>[soundVisualiserWidgetType];
