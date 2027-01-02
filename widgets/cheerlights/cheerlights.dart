import 'dart:async';

import 'package:home_canvas/addons/addon_host.dart';
import 'package:home_canvas/dashboard/dashboard_model.dart';
import 'package:home_canvas/dashboard/widget_registry.dart';
import 'package:home_canvas/services/bluesky_api.dart' show BlueskyAccount;
import 'package:home_canvas/services/config_service.dart';
import 'package:home_canvas/services/home_assistant_service.dart';

import 'cheerlights_follow.dart';
import 'cheerlights_tile.dart';
import 'cheerlights_voice.dart';

/// CheerLights: one colour, shown by lights all over the world, which anyone
/// can change. The tile shows it live and sends a new one; so does "hey
/// canvas, make CheerLights purple".
///
/// The colour is read from the CheerLights broker and ThingSpeak, with no
/// account. Setting it has no API: it is a post on Bluesky, as a person
/// makes it, from the account the tile is given — so each colour sent is a
/// post on that account, and CheerLights takes one every 30 seconds from it.
final widgetTypes = <DashboardWidgetType>[cheerlightsWidgetType];

final cheerlightsWidgetType = DashboardWidgetType(
  type: 'cheerlights',
  category: WidgetCategory.house,
  name: 'CheerLights',
  description:
      'The colour lights all over the world are showing right now, live, and '
      'the ones before it. Send out a new one with a touch (on a big tile '
      'the colours are right there) or say "hey canvas, make CheerLights '
      'purple". A colour is sent as a post on Bluesky, from the account you '
      'give it.',
  glyph: '💡',
  defaultWidth: 3,
  defaultHeight: 2,
  minWidth: 2,
  minHeight: 1,
  fitsItself: true,
  options: const [
    WidgetOption(
      key: 'handle',
      label: 'Bluesky handle',
      defaultValue: '',
      help:
          'To send colours: yours, as on your profile — you.bsky.social. '
          'Leave it empty to only show the colour.',
    ),
    WidgetOption(
      key: 'appPassword',
      label: 'App password',
      kind: OptionKind.secret,
      defaultValue: '',
      help:
          'Made in Bluesky under Settings → Privacy and security → App '
          'passwords. Not your own password. Sent only to Bluesky. Each '
          'colour sent is a post on your account: that is how CheerLights '
          'is set.',
    ),
    WidgetOption(
      key: 'follow',
      label: 'Switch for the lights at home',
      kind: OptionKind.choice,
      choicesFrom: 'haEntities',
      defaultValue: '',
      help:
          'If Home Assistant has your own lights follow CheerLights: the '
          'helper (input_boolean) or switch that turns it on and off. It is '
          'then on this tile, or in its window, and "hey canvas, set the '
          'lights to normal" works too.',
    ),
  ],
  preview: const [
    PreviewLine('💡 CheerLights', scale: 0.11, muted: true),
    PreviewLine('🟣 Purple', scale: 0.24, accent: true),
    PreviewLine('Since 14:32', scale: 0.1, muted: true),
  ],
  build: (context, w) => CheerTile(w: w),
);

/// Listens for CheerLights by voice.
void start(AddonHost host) {
  final config = host.find<ConfigService>();
  final ha = host.find<HomeAssistantService>();
  host.hear(
    CheerVoice(
      account: () => cheerAccountOnPanel(config),
      following: () {
        final now = ha?.entity(cheerFollowOnPanel(config) ?? '');
        return now == null || now.unavailable ? null : now.on;
      },
      follow: (on) {
        final entity = cheerFollowOnPanel(config);
        if (entity == null || ha == null || !ha.configured) return false;
        unawaited(setCheerFollow(ha, entity, on));
        return true;
      },
    ).hear,
  );
}

/// The switch voice turns: the first CheerLights tile's that has one.
String? cheerFollowOnPanel(ConfigService? config) {
  for (final w
      in config?.config.dashboard.widgets ?? const <DashboardWidgetConfig>[]) {
    if (w.type != cheerlightsWidgetType.type) continue;
    final entity = cheerFollowOf(w.options);
    if (entity != null) return entity;
  }
  return null;
}

/// The account to send from by voice: the first CheerLights tile's that has
/// a handle and an app password.
BlueskyAccount? cheerAccountOnPanel(ConfigService? config) {
  for (final w
      in config?.config.dashboard.widgets ?? const <DashboardWidgetConfig>[]) {
    if (w.type != cheerlightsWidgetType.type) continue;
    final account = cheerAccountOf(w.options);
    if (account != null) return account;
  }
  return null;
}
