import 'package:flutter/material.dart';

import 'package:home_canvas/l10n/l10n.dart';
import 'package:home_canvas/services/device_channel.dart';

/// Asks how "off" is to go for [pc], and keeps the answer. Never chosen by
/// what it runs: some people want a Mac shut down and a desktop asleep.
Future<void> chooseOff(
  BuildContext context,
  DeviceChannel channel,
  OutboxDevice pc,
) async {
  final sleeps = pc.canSleep;
  final chosen = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(
        tr('pc.offTitle', 'Switching {name} off', {'name': pc.label}),
      ),
      content: sleeps
          ? Text(
              tr(
                'pc.offQuestion',
                'Should it shut down, or go to sleep? It shows a notice for '
                    '30 seconds first, with a button to keep it on.',
              ),
            )
          : Text(
              tr(
                'pc.offOldHelper',
                'It can shut down. To put it to sleep, it needs the newer '
                    'helper.',
              ),
            ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('pc.cancel', 'Cancel')),
        ),
        if (sleeps)
          FilledButton.tonal(
            onPressed: () => Navigator.of(context).pop('sleep'),
            child: Text(tr('pc.sleep', 'Sleep')),
          ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop('shutdown'),
          child: Text(tr('pc.shutDown', 'Shut down')),
        ),
      ],
    ),
  );
  if (chosen != null) await channel.configure(pc, 'off', chosen);
}
