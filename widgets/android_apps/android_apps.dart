import 'package:home_canvas/addons/addon_host.dart';
import 'package:home_canvas/dashboard/widget_registry.dart';

import 'android_session.dart';
import 'android_tile.dart';
import 'android_voice.dart';

/// Android apps on the panel, through Waydroid: a tile of the ones chosen,
/// each opened full screen with a touch.
///
/// The panel's owner sets Waydroid up and installs the apps; nothing here
/// installs anything, and it runs no program but `waydroid`.
final widgetTypes = <DashboardWidgetType>[androidAppsWidgetType];

final androidAppsWidgetType = DashboardWidgetType(
  type: 'android_apps',
  name: 'Android apps',
  description:
      'Android apps, opened full screen with a touch. Needs Waydroid set up '
      'on the panel, with the apps installed in it.',
  glyph: '🤖',
  category: WidgetCategory.photosAndMedia,
  defaultWidth: 3,
  defaultHeight: 2,
  fitsItself: true,
  options: const [
    WidgetOption(
      key: 'apps',
      label: 'Apps',
      kind: OptionKind.list,
      addLabel: 'Add an app',
      help:
          'The package is the app’s own name for itself, such as '
          'app.organicmaps. With Android running, “waydroid app list” on the '
          'panel shows them.',
      fields: [
        WidgetOption(key: 'name', label: 'Name', defaultValue: ''),
        WidgetOption(key: 'package', label: 'Package', defaultValue: ''),
        WidgetOption(key: 'glyph', label: 'Icon (an emoji)', defaultValue: ''),
      ],
    ),
    WidgetOption(
      key: 'closeAfter',
      label: 'Stop Android after',
      kind: OptionKind.choice,
      defaultValue: '60',
      choices: {
        '15': '15 minutes',
        '30': '30 minutes',
        '60': 'An hour',
        '120': '2 hours',
        '0': 'Never',
      },
      help:
          'Counted from the last app opened here, to free the memory. What is '
          'open is closed. The Dashboard button at the right of the screen '
          'goes back and leaves Android running.',
    ),
  ],
  preview: const [
    PreviewLine('Android', scale: 0.09, muted: true),
    PreviewLine('🗺️  Maps', scale: 0.15),
    PreviewLine('🎧  Podcasts', scale: 0.15),
    PreviewLine('♟️  Chess', scale: 0.15),
  ],
  build: (context, w) => AndroidTile(w: w),
);

void start(AddonHost host) {
  host.addSwitchable(AndroidVoice(AndroidSession.instance));
}
