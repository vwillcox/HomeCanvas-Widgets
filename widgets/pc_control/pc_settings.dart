import 'dart:async';

import 'package:flutter/material.dart';

import 'package:home_canvas/l10n/l10n.dart';
import 'package:home_canvas/look.dart';
import 'package:home_canvas/services/device_channel.dart';

/// Where the helper is downloaded from.
const helperDownloads = 'github.com/vwillcox/HomeCanvas/releases';

/// PC control's section of Settings: each computer, what it is called, how
/// "off" goes and what it wakes on.
class PcSettings extends StatelessWidget {
  const PcSettings({super.key, required this.channel});

  final DeviceChannel channel;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: channel,
      builder: (context, _) {
        final computers = [
          for (final d in channel.devices)
            if (d.kind == 'computer') d,
        ];
        return Column(
          children: [
            for (final pc in computers)
              ListTile(
                leading: const Icon(Icons.computer_rounded),
                title: Text(pc.label),
                subtitle: Text(describe(pc)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (_) => _ComputerDialog(channel: channel, pc: pc),
                ),
              ),
            ListTile(
              leading: const Icon(Icons.download_rounded),
              title: Text(
                computers.isEmpty
                    ? tr('pc.noComputers', 'No computers yet')
                    : tr('pc.anotherComputer', 'Another computer'),
              ),
              subtitle: Text(
                tr(
                  'pc.getHelper',
                  'Pair it under Paired devices, then run the HomeCanvas '
                      'helper on it with the token. Get the helper from {where}',
                  {'where': helperDownloads},
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// How it switches off, and what it wakes on.
  static String describe(OutboxDevice pc) {
    final off = switch (pc.settings['off']) {
      'sleep' => tr('pc.offSleeps', 'Off: sleeps'),
      'shutdown' => tr('pc.offShutsDown', 'Off: shuts down'),
      _ => tr('pc.offNotChosen', 'Off: not chosen yet'),
    };
    final mac = pc.settings['wake'] ?? pc.wakeMac;
    final wake = mac == null
        ? tr('pc.wakeUnknown', 'can’t be woken yet')
        : tr('pc.wakesOn', 'wakes on {address}', {'address': mac});
    return '$off · $wake';
  }
}

class _ComputerDialog extends StatefulWidget {
  const _ComputerDialog({required this.channel, required this.pc});

  final DeviceChannel channel;
  final OutboxDevice pc;

  @override
  State<_ComputerDialog> createState() => _ComputerDialogState();
}

class _ComputerDialogState extends State<_ComputerDialog> {
  late final _name = TextEditingController(text: widget.pc.settings['name']);
  late final _wake = TextEditingController(text: widget.pc.settings['wake']);
  late String? _off = widget.pc.settings['off'];
  String? _wakeWrong;

  static final _address = RegExp(r'^([0-9a-f]{2}:){5}[0-9a-f]{2}$');

  @override
  void dispose() {
    _name.dispose();
    _wake.dispose();
    super.dispose();
  }

  void _save() {
    final wake = _wake.text.trim().toLowerCase().replaceAll('-', ':');
    if (wake.isNotEmpty && !_address.hasMatch(wake)) {
      setState(
        () => _wakeWrong = tr(
          'pc.notAnAddress',
          'Six pairs, as 00:00:5e:00:53:01',
        ),
      );
      return;
    }
    // Each is on the panel at once; the writing of it follows.
    final pc = widget.pc, channel = widget.channel;
    unawaited(channel.configure(pc, 'name', _name.text));
    unawaited(channel.configure(pc, 'off', _off));
    unawaited(channel.configure(pc, 'wake', wake));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final pc = widget.pc;
    final muted = TextStyle(color: context.look.textSecondary, fontSize: 13);
    return AlertDialog(
      title: Text(pc.label),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _name,
                decoration: InputDecoration(
                  labelText: tr('pc.name', 'Name on the panel'),
                  hintText: pc.name,
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                tr('pc.whenSwitchedOff', 'When the panel switches it off'),
                style: TextStyle(color: context.look.textPrimary),
              ),
              const SizedBox(height: 8),
              SegmentedButton<String>(
                emptySelectionAllowed: true,
                segments: [
                  ButtonSegment(
                    value: 'shutdown',
                    label: Text(tr('pc.shutDown', 'Shut down')),
                  ),
                  ButtonSegment(
                    value: 'sleep',
                    label: Text(tr('pc.sleep', 'Sleep')),
                    enabled: pc.canSleep,
                  ),
                ],
                selected: {?_off},
                onSelectionChanged: (s) => setState(() => _off = s.firstOrNull),
              ),
              if (!pc.canSleep)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    tr(
                      'pc.offOldHelper',
                      'It can shut down. To put it to sleep, it needs the '
                          'newer helper.',
                    ),
                    style: muted,
                  ),
                ),
              const SizedBox(height: 18),
              TextField(
                controller: _wake,
                onChanged: (_) => setState(() => _wakeWrong = null),
                decoration: InputDecoration(
                  labelText: tr('pc.wakeAddress', 'Wake-on-LAN address'),
                  hintText: pc.wakeMac ?? '00:00:5e:00:53:01',
                  errorText: _wakeWrong,
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                tr(
                  'pc.wakeAddressHelp',
                  'Leave empty to use what the computer says. Wake-on-LAN '
                      'also needs switching on in its firmware.',
                ),
                style: muted,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('pc.cancel', 'Cancel')),
        ),
        FilledButton(onPressed: _save, child: Text(tr('pc.save', 'Save'))),
      ],
    );
  }
}
