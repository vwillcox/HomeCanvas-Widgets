import 'package:flutter/material.dart';

import 'package:home_canvas/l10n/l10n.dart';
import 'package:home_canvas/look.dart';
import 'package:home_canvas/services/config_service.dart';

/// Where the phone app is downloaded from.
const appDownloads = 'github.com/vwillcox/HomeCanvas/releases';

/// Phone sharing's section of Settings: what the panel does with what is
/// shared to it. Who may share is set in Paired devices.
class PhoneSettings extends StatelessWidget {
  const PhoneSettings({super.key, required this.config});

  final ConfigService config;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.ios_share),
          title: Text(tr('settings.shareInbox', 'Share Inbox')),
          subtitle: Text(
            tr(
              'settings.shareInboxSubtitle',
              'Photos, links and notes from paired phones',
            ),
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => showDialog<void>(
            context: context,
            builder: (_) => _Dialog(config: config),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.download_rounded),
          title: Text(tr('phone.getApp', 'The phone app')),
          subtitle: Text(
            tr(
              'phone.getAppHelp',
              'HomeCanvas Share for Android. Pair the phone under Paired '
                  'devices, then give the app the panel’s address and the '
                  'token. Get it from {where}',
              {'where': appDownloads},
            ),
          ),
        ),
      ],
    );
  }
}

class _Dialog extends StatefulWidget {
  const _Dialog({required this.config});

  final ConfigService config;

  @override
  State<_Dialog> createState() => _DialogState();
}

class _DialogState extends State<_Dialog> {
  late bool _speak = widget.config.config.shareInbox.speakNotes;
  late bool _speakSender = widget.config.config.shareInbox.speakSender;

  Future<void> _save() async {
    final s = widget.config.config.shareInbox;
    s.speakNotes = _speak;
    s.speakSender = _speakSender;
    final navigator = Navigator.of(context);
    await widget.config.save();
    if (mounted) navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final primary = TextStyle(color: context.look.textPrimary);
    final secondary = TextStyle(
      color: context.look.textSecondary,
      fontSize: 13,
    );
    return AlertDialog(
      title: Text(tr('settings.shareInbox', 'Share Inbox')),
      content: SizedBox(
        width: 640,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr(
                  'settings.shareInboxHelp',
                  'People with the companion app can share a photo, GIF, video, link or note to this kiosk, once their phone is paired under Paired devices.',
                ),
                style: secondary.copyWith(fontSize: 14),
              ),
              const SizedBox(height: 14),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  tr('settings.readNotesAloud', 'Read notes aloud'),
                  style: primary,
                ),
                subtitle: Text(
                  tr(
                    'settings.textNotesOnlyPhotosHave',
                    'Text notes only. Photos have nothing to read, and a link read out is a stream of letters nobody can follow.',
                  ),
                  style: secondary,
                ),
                value: _speak,
                onChanged: (v) => setState(() => _speak = v),
              ),
              if (_speak)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    tr('settings.sayWhoItIsFrom', 'Say who it is from first'),
                    style: primary,
                  ),
                  value: _speakSender,
                  onChanged: (v) => setState(() => _speakSender = v),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('settings.cancel', 'Cancel')),
        ),
        FilledButton(
          onPressed: _save,
          child: Text(tr('settings.save', 'Save')),
        ),
      ],
    );
  }
}
