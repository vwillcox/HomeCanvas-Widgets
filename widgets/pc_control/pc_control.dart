import 'package:home_canvas/addons/addon_host.dart';
import 'package:home_canvas/dashboard/widget_registry.dart';
import 'package:home_canvas/l10n/l10n.dart';
import 'package:home_canvas/services/computer_power.dart';
import 'package:home_canvas/services/device_channel.dart';

import 'pc_settings.dart';
import 'pc_tile.dart';
import 'pc_voice.dart';

/// PC control: the computers paired with the panel, switched off or to sleep
/// and woken — from a tile, by voice ("hey canvas, turn the PC off"), and
/// set up in Settings.
///
/// Each computer runs the HomeCanvas helper (`companion_pc/` in HomeCanvas),
/// which collects from the panel what is sealed to it. Nothing here needs
/// the phone app.
final widgetTypes = <DashboardWidgetType>[pcControlWidgetType];

final pcControlWidgetType = DashboardWidgetType(
  type: 'pc_control',
  name: 'PC control',
  description:
      'Your computers: see which are on, switch them off or to sleep, and '
      'wake them.',
  glyph: '🖥️',
  category: WidgetCategory.homeLab,
  defaultWidth: 3,
  defaultHeight: 2,
  fitsItself: true,
  options: const [
    WidgetOption(
      key: 'computer',
      label: 'Only this computer',
      help: 'Its name as the panel lists it. Empty shows every computer.',
    ),
  ],
  preview: const [
    PreviewLine('🖥️  Study PC', scale: 0.15, accent: true, centre: true),
    PreviewLine('On', scale: 0.1, muted: true, centre: true),
    PreviewLine('⏻  Switch off', scale: 0.13, centre: true),
  ],
  build: (context, w) => PcTile(w: w),
);

/// The panel's computers, once the app has started this add-on.
ComputerPower? pcPower;

void start(AddonHost host) {
  final channel = host.find<DeviceChannel>();
  if (channel == null) return;
  channel.use(host.id);
  final power = ComputerPower(channel);
  pcPower = power;
  host.provide<ComputerPower>(power);
  host.addSwitchable(PcVoice(power));
  host.addSettings(
    AddonSettings(
      tab: SettingsTab.sharing,
      title: () => tr('pc.title', 'PC control'),
      build: (context) => PcSettings(channel: channel),
    ),
  );
}
