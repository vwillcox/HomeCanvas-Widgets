import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:home_canvas/l10n/l10n.dart';
import 'package:home_canvas/look.dart';
import 'package:home_canvas/services/home_assistant_service.dart';
import 'package:home_canvas/widgets/pause_when_hidden.dart';
import 'package:home_canvas/widgets/shown_timers.dart';

/// The Home Assistant switch a tile's settings name, which has the lights at
/// home follow CheerLights while it is on; null without one. Only something
/// that is simply on or off counts.
String? cheerFollowOf(Map<String, dynamic> options) {
  final id = '${options['follow'] ?? ''}'.trim();
  return const {'input_boolean', 'switch'}.contains(id.split('.').first) &&
          id.contains('.')
      ? id
      : null;
}

/// Switches [entity] in Home Assistant; false when it did not take it.
Future<bool> setCheerFollow(HomeAssistantService ha, String entity, bool on) =>
    ha.service(entity.split('.').first, on ? 'turn_on' : 'turn_off', {
      'entity_id': entity,
    });

/// The lights at home: following CheerLights, or normal. Shows which as Home
/// Assistant has it, so a change made there or by voice is seen here.
class CheerFollowSwitch extends StatefulWidget {
  const CheerFollowSwitch({super.key, required this.entity});

  static const height = 48.0;

  final String entity;

  @override
  State<CheerFollowSwitch> createState() => _CheerFollowSwitchState();
}

class _CheerFollowSwitchState extends State<CheerFollowSwitch>
    with PauseWhenHidden, ShownTimers {
  /// What was just touched, until Home Assistant has answered.
  bool? _asked;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
    everyWhileShown(const Duration(seconds: 15), _refresh);
  }

  void _refresh() {
    if (mounted) unawaited(context.read<HomeAssistantService>().refresh());
  }

  Future<void> _set(bool on) async {
    final ha = context.read<HomeAssistantService>();
    setState(() {
      _asked = on;
      _failed = false;
    });
    final took = await setCheerFollow(ha, widget.entity, on);
    if (took) await ha.refresh();
    if (!mounted) return;
    setState(() {
      _asked = null;
      _failed = !took;
    });
  }

  @override
  Widget build(BuildContext context) {
    final look = context.look;
    final now = context.watch<HomeAssistantService>().entity(widget.entity);
    final known = now != null && !now.unavailable;
    final following = _asked ?? (known ? now.on : null);
    final enabled = known && _asked == null;

    Widget choice(bool on, String label) {
      final chosen = following == on;
      return Flexible(
        child: Semantics(
          button: true,
          selected: chosen,
          enabled: enabled,
          child: Material(
            color: chosen ? look.accent : Colors.transparent,
            shape: const StadiumBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              // Touching the one it is on already does no harm, and puts
              // right a picture that has fallen behind.
              onTap: enabled ? () => unawaited(_set(on)) : null,
              child: Container(
                height: CheerFollowSwitch.height - 4,
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      color: chosen ? look.onAccent : look.textPrimary,
                      fontSize: 15,
                      fontWeight: chosen ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return SizedBox(
      height: CheerFollowSwitch.height,
      child: Row(
        children: [
          Expanded(
            child: Text(
              _failed || !known
                  ? tr(
                      'widget.cheerlights.follow.unreachable',
                      'Home Assistant is not answering',
                    )
                  : tr('widget.cheerlights.follow.label', 'Lights at home'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: _failed
                    ? Theme.of(context).colorScheme.error
                    : look.textSecondary,
                fontSize: 14,
                height: 1.2,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            flex: 3,
            child: Align(
              alignment: Alignment.centerRight,
              child: Opacity(
                opacity: known ? 1 : 0.45,
                child: Container(
                  padding: const EdgeInsets.all(2),
                  decoration: ShapeDecoration(
                    shape: StadiumBorder(
                      side: BorderSide(
                        color: look.textSecondary.withValues(alpha: 0.35),
                      ),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      choice(
                        true,
                        tr(
                          'widget.cheerlights.follow.on',
                          'Follow CheerLights',
                        ),
                      ),
                      choice(
                        false,
                        tr('widget.cheerlights.follow.off', 'Normal'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
