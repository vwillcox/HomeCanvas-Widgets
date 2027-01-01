import 'dart:async';

import 'package:flutter/material.dart';

import 'package:home_canvas/l10n/l10n.dart';

import 'android_installer.dart';
import 'android_library.dart';
import 'android_pages.dart';

/// The add-on's section of Settings: F-Droid with a touch, and where to
/// send an APK from another device.
class AndroidSettings extends StatefulWidget {
  const AndroidSettings({super.key, required this.installer});

  final AndroidInstaller installer;

  @override
  State<AndroidSettings> createState() => _AndroidSettingsState();
}

class _AndroidSettingsState extends State<AndroidSettings> {
  AndroidInstaller get _installer => widget.installer;
  AndroidLibrary get _library => _installer.library;

  @override
  void initState() {
    super.initState();
    unawaited(_library.refresh());
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_installer, _library]),
    builder: (context, _) {
      final have = _library.has(FDroid.package);
      final said = _installer.doing ?? _installer.problem ?? _installer.done;
      final page = AndroidPages.address();
      return Column(
        children: [
          ListTile(
            leading: const Icon(Icons.storefront_outlined),
            title: Text(
              have
                  ? 'F-Droid'
                  : tr('widget.android_apps.getFDroid', 'Get F-Droid'),
            ),
            subtitle: Text(
              said ??
                  (have
                      ? tr(
                          'widget.android_apps.settingsHave',
                          'On the panel. Touch it on the Android apps tile to '
                              'look for apps.',
                        )
                      : tr(
                          'widget.android_apps.settingsShop',
                          'A shop of free and open-source apps, with no '
                              'account.',
                        )),
            ),
            trailing: _installer.busy
                ? const SizedBox.square(
                    dimension: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  )
                : have
                ? const Icon(Icons.check)
                : const Icon(Icons.download_rounded),
            onTap: have || _installer.busy
                ? null
                : () => unawaited(_installer.getFDroid()),
          ),
          ListTile(
            leading: const Icon(Icons.upload_file_outlined),
            title: Text(tr('widget.android_apps.settingsSend', 'Send an APK')),
            subtitle: Text(
              page == null
                  ? tr(
                      'widget.android_apps.settingsNoPage',
                      'Switch the dashboard editor on to send one from a '
                          'phone or computer.',
                    )
                  : tr(
                      'widget.android_apps.settingsPage',
                      'From a phone or computer at home, open {address}',
                      {'address': page},
                    ),
            ),
          ),
        ],
      );
    },
  );
}
