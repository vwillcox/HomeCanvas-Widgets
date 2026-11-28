import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:home_canvas/dashboard/dashboard_theme.dart';
import 'package:home_canvas/dashboard/widget_registry.dart';
import 'package:home_canvas/dashboard/widgets/fit_canvas.dart';
import 'package:home_canvas/dashboard/widgets/tile_bits.dart';
import 'package:home_canvas/l10n/l10n.dart';
import 'package:home_canvas/services/computer_power.dart';
import 'package:home_canvas/services/device_channel.dart';
import 'package:home_canvas/widgets/pause_when_hidden.dart';
import 'package:home_canvas/widgets/shown_timers.dart';

import 'pc_control.dart' show pcPower;
import 'pc_off_choice.dart';

/// The computers: each on or off, with what can be done about it. Switching
/// one off needs no "are you sure" here — the computer itself waits half a
/// minute, with a button to keep it on.
class PcTile extends StatefulWidget {
  const PcTile({super.key, required this.w, this.power});

  final DashboardWidgetContext w;

  /// For a test; otherwise what the add-on was started with.
  final ComputerPower? power;

  /// How long "asked to switch off" is said, if it goes on asking.
  static const askedFor = Duration(minutes: 2);

  @override
  State<PcTile> createState() => _PcTileState();
}

class _PcTileState extends State<PcTile> with PauseWhenHidden, ShownTimers {
  Timer? _timer;

  /// Being woken, by key id.
  final _waking = <String>{};

  /// Asked to switch off, and when.
  final _asked = <String, DateTime>{};

  /// What went wrong last: what to say, whether it was on then, and when.
  final _wrong = <String, (String, bool, DateTime)>{};

  ComputerPower? get _power => widget.power ?? pcPower;

  @override
  void initState() {
    super.initState();
    // Whether one is on is how lately it asked, which changes by itself.
    _timer = everyWhileShown(const Duration(seconds: 5), () {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _press(ComputerPower power, OutboxDevice pc, bool on) async {
    setState(() {
      _wrong.remove(pc.kid);
      if (on) _waking.add(pc.kid);
    });
    final result = await power.switchComputer(pc, on);
    if (!mounted) return;
    setState(() {
      _waking.remove(pc.kid);
      if (!on && result == PcSwitch.done) _asked[pc.kid] = power.outbox.now;
      final wrong = switch (result) {
        PcSwitch.notWoken => tr('pc.didNotWake', 'It didn’t wake up'),
        PcSwitch.cannotWake => tr('pc.cannotWake', 'Can’t be woken yet'),
        PcSwitch.cannotSleep => tr(
          'pc.helperTooOld',
          'Its helper is too old for sleep',
        ),
        _ => null,
      };
      if (wrong != null) {
        _wrong[pc.kid] = (wrong, power.outbox.isHere(pc), power.outbox.now);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.w.theme;
    final power = _power;
    if (power == null) {
      return TileMessage(
        tr('pc.notStarted', 'PC control starts once the panel restarts.'),
        theme: t,
      );
    }
    return ListenableBuilder(
      listenable: power.outbox,
      builder: (context, _) {
        final only = widget.w.option('computer', '').trim();
        final computers = only.isEmpty ? power.computers : [?power.find(only)];
        if (computers.isEmpty) {
          return TileMessage(
            only.isEmpty
                ? tr(
                    'pc.none',
                    'No computers yet. Run the HomeCanvas helper on one, '
                        'paired under Settings → Sharing → Paired devices.',
                  )
                : tr(
                    'pc.notFound',
                    'No computer called {name} has connected yet.',
                    {'name': only},
                  ),
            theme: t,
          );
        }
        return LayoutBuilder(
          builder: (context, c) {
            final grid = bestGrid(computers.length, c.biggest, cellAspect: 1.6);
            final gap = math.min(c.maxWidth, c.maxHeight) * 0.04;
            final width =
                (c.maxWidth - gap * (grid.columns - 1)) / grid.columns;
            final height = (c.maxHeight - gap * (grid.rows - 1)) / grid.rows;
            return Stack(
              children: [
                for (var i = 0; i < computers.length; i++)
                  Positioned(
                    left: (i % grid.columns) * (width + gap),
                    top: (i ~/ grid.columns) * (height + gap),
                    width: width,
                    height: height,
                    child: _card(context, power, computers[i]),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _card(BuildContext context, ComputerPower power, OutboxDevice pc) {
    final t = widget.w.theme;
    final here = power.outbox.isHere(pc);
    final asked = _asked[pc.kid];
    if (asked != null &&
        (!here || power.outbox.now.difference(asked) > PcTile.askedFor)) {
      _asked.remove(pc.kid);
    }
    // Old news once it has come or gone since, or after a while.
    final wrong = _wrong[pc.kid];
    if (wrong != null &&
        (wrong.$2 != here ||
            power.outbox.now.difference(wrong.$3) > PcTile.askedFor)) {
      _wrong.remove(pc.kid);
    }
    final sleeps = pc.settings['off'] == 'sleep';
    final waking = _waking.contains(pc.kid);
    final canWake =
        (pc.settings['wake'] ?? pc.wakeMac) != null && pc.address != null;

    final status =
        _wrong[pc.kid]?.$1 ??
        (waking
            ? tr('pc.waking', 'Waking…')
            : _asked.containsKey(pc.kid)
            ? sleeps
                  ? tr('pc.askedToSleep', 'Asked to sleep')
                  : tr('pc.askedToShutDown', 'Asked to switch off')
            : here
            ? tr('pc.on', 'On')
            : tr('pc.off', 'Off or asleep'));

    final (IconData, String, VoidCallback?)? button = waking
        ? (Icons.power_settings_new_rounded, tr('pc.wake', 'Wake'), null)
        : _asked.containsKey(pc.kid)
        ? null
        : !here
        ? canWake
              ? (
                  Icons.power_settings_new_rounded,
                  tr('pc.wake', 'Wake'),
                  () => _press(power, pc, true),
                )
              : null
        : pc.settings['off'] == null
        ? (
            Icons.tune_rounded,
            tr('pc.setUp', 'Set up'),
            () => chooseOff(context, power.outbox, pc),
          )
        : (
            sleeps ? Icons.bedtime_rounded : Icons.power_settings_new_rounded,
            sleeps ? tr('pc.sleep', 'Sleep') : tr('pc.switchOff', 'Switch off'),
            () => _press(power, pc, false),
          );

    return Container(
      decoration: t.isLcars
          ? lcarsCard(t, lit: here, glow: t.accent)
          : BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              color: here
                  ? t.accent.withValues(alpha: 0.12)
                  : t.textSecondary.withValues(alpha: 0.07),
            ),
      padding: const EdgeInsets.all(10),
      child: FitCanvas(
        designHeight: 100,
        maxScale: 3,
        builder: (context, size) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Icon(
                  Icons.computer_rounded,
                  size: 18,
                  color: here ? t.accent : t.textSecondary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    tileCased(t, pc.label),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: t.textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            Text(
              tileCased(t, status),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: t.textSecondary, fontSize: 12),
            ),
            if (button case (final icon, final label, final onPressed))
              _Button(theme: t, icon: icon, label: label, onTap: onPressed)
            else
              const SizedBox(height: 30),
          ],
        ),
      ),
    );
  }
}

class _Button extends StatelessWidget {
  const _Button({
    required this.theme,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final DashboardTheme theme;
  final IconData icon;
  final String label;

  /// Null while it is already being done.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colour = onTap == null ? theme.textSecondary : theme.textPrimary;
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(15),
            border: Border.all(color: colour.withValues(alpha: 0.35)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 15, color: colour),
                const SizedBox(width: 5),
                Text(
                  tileCased(theme, label),
                  style: TextStyle(
                    color: colour,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
