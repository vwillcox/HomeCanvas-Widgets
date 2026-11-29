import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:home_canvas/addons/addon_host.dart';
import 'package:home_canvas/dashboard/widget_registry.dart';
import 'package:home_canvas/l10n/l10n.dart';
import 'package:home_canvas/services/config_service.dart';
import 'package:home_canvas/services/device_channel.dart';
import 'package:home_canvas/services/panel_link.dart';
import 'package:home_canvas/services/sealed_share.dart';
import 'package:home_canvas/services/share_inbox_service.dart';

import 'phone_receiver.dart';
import 'phone_settings.dart';

/// Phone sharing: what the HomeCanvas Share app (`companion_app/` in
/// HomeCanvas) sends to the panel is taken in here, and comes up as a card.
/// With it, "Send to…" offers the phones too. Nothing here needs PC control.
///
/// No tile: it is all in the cards and Settings.
final widgetTypes = <DashboardWidgetType>[];

/// Where the panel's key is kept: null is the panel's own place for it. A test
/// says somewhere else, so as not to write to whoever runs it.
@visibleForTesting
String? keyFolder;

void start(AddonHost host) {
  final channel = host.find<DeviceChannel>();
  final link = host.find<PanelLink>();
  final cards = host.find<ShareInboxService>();
  final config = host.find<ConfigService>();
  if (channel == null || link == null || cards == null || config == null) {
    return;
  }
  final receiver = PhoneReceiver(
    config,
    cards,
    keys: ShareKeys(directory: keyFolder),
  );
  receiver.register(link);
  unawaited(
    receiver.load().catchError(
      (Object e) => debugPrint('Phone sharing: no key to seal to: $e'),
    ),
  );
  channel.use(host.id);
  host.addSettings(
    AddonSettings(
      tab: SettingsTab.sharing,
      title: () => tr('settings.shareInbox', 'Share Inbox'),
      build: (context) => PhoneSettings(config: config),
    ),
  );
}
