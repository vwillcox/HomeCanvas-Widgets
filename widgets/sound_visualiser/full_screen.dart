import 'dart:async';

import 'package:flutter/material.dart';

import 'package:home_canvas/dashboard/dashboard_theme.dart';
import 'package:home_canvas/l10n/l10n.dart';

import 'microphones.dart';
import 'scene.dart';
import 'sound_view.dart';
import 'styles.dart';

/// The picture over the whole screen. Swipe for the next one; touch for its
/// name, the arrows and the way out. Closing it hands back the style it was
/// left on.
class FullScreenSound extends StatefulWidget {
  const FullScreenSound({
    super.key,
    required this.room,
    required this.style,
    required this.colours,
    required this.meters,
    required this.theme,
    this.every = 0,
  });

  final RoomSound room;
  final String style;
  final String colours;
  final MeterSetup meters;
  final DashboardTheme theme;
  final int every;

  Route<String> route() => PageRouteBuilder<String>(
    transitionDuration: const Duration(milliseconds: 250),
    reverseTransitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (_, _, _) => this,
    transitionsBuilder: (_, a, _, child) =>
        FadeTransition(opacity: a, child: child),
  );

  @override
  State<FullScreenSound> createState() => _FullScreenSoundState();
}

class _FullScreenSoundState extends State<FullScreenSound> {
  late String _style = widget.style;
  late int _dials = widget.meters.dials;
  bool _controls = true;
  Timer? _hide, _change;

  @override
  void initState() {
    super.initState();
    _show();
    _again();
  }

  /// Changes by itself, if the tile does, counted from the last change.
  void _again() {
    _change?.cancel();
    if (widget.every == 0) return;
    _change = Timer.periodic(
      Duration(seconds: widget.every),
      (_) => setState(() => _style = styleAfter(_style, 1)),
    );
  }

  void _show() {
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _controls = false);
    });
    _controls = true;
  }

  void _go(int by) {
    _again();
    setState(() {
      _style = styleAfter(_style, by);
      _show();
    });
  }

  void _dialsBy(int by) => setState(() {
    _dials = (_dials + by).clamp(1, MeterSetup.most);
    _show();
  });

  void _close() => Navigator.of(context).pop(_style);

  @override
  void dispose() {
    _hide?.cancel();
    _change?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.meters;
    return PopScope<String>(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _close();
      },
      child: Material(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() {
                if (_controls) {
                  _hide?.cancel();
                  _controls = false;
                } else {
                  _show();
                }
              }),
              onHorizontalDragEnd: (d) {
                final v = d.primaryVelocity ?? 0;
                if (v.abs() > 150) _go(v < 0 ? 1 : -1);
              },
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: SoundView(
                  room: widget.room,
                  style: _style,
                  inks: inksFor(widget.colours, widget.theme, dark: true),
                  meters: MeterSetup(
                    dials: _dials,
                    face: m.face,
                    peakNeedle: m.peakNeedle,
                    peakLamp: m.peakLamp,
                    hold: m.hold,
                    quick: m.quick,
                  ),
                  every: null,
                ),
              ),
            ),
            IgnorePointer(
              ignoring: !_controls,
              child: AnimatedOpacity(
                opacity: _controls ? 1 : 0,
                duration: const Duration(milliseconds: 250),
                child: _bar(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bar() => Stack(
    children: [
      Positioned(
        top: 16,
        right: 16,
        child: _Round(
          icon: Icons.close,
          tip: tr('widget.sound_visualiser.close', 'Close'),
          onTap: _close,
        ),
      ),
      Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _Round(
                  icon: Icons.chevron_left,
                  tip: tr('widget.sound_visualiser.previous', 'Previous'),
                  onTap: () => _go(-1),
                ),
                Container(
                  constraints: const BoxConstraints(minWidth: 260),
                  margin: const EdgeInsets.symmetric(horizontal: 12),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 14,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xCC1A1C20),
                    borderRadius: BorderRadius.circular(28),
                  ),
                  child: Text(
                    styleName(_style),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      fontFamily: widget.theme.fontFamily,
                    ),
                  ),
                ),
                _Round(
                  icon: Icons.chevron_right,
                  tip: tr('widget.sound_visualiser.next', 'Next'),
                  onTap: () => _go(1),
                ),
                if (_style == 'meters') ...[
                  const SizedBox(width: 32),
                  _Round(
                    icon: Icons.remove,
                    tip: tr('widget.sound_visualiser.fewer', 'Fewer dials'),
                    onTap: _dials > 1 ? () => _dialsBy(-1) : null,
                  ),
                  const SizedBox(width: 12),
                  _Round(
                    icon: Icons.add,
                    tip: tr('widget.sound_visualiser.more', 'More dials'),
                    onTap: _dials < MeterSetup.most ? () => _dialsBy(1) : null,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    ],
  );
}

class _Round extends StatelessWidget {
  const _Round({required this.icon, required this.tip, this.onTap});

  final IconData icon;
  final String tip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: tip,
    child: Material(
      color: const Color(0xCC1A1C20),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Icon(
            icon,
            size: 30,
            color: onTap == null ? Colors.white30 : Colors.white,
          ),
        ),
      ),
    ),
  );
}
