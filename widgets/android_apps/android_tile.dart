import 'dart:async';

import 'package:flutter/material.dart';

import 'package:home_canvas/dashboard/dashboard_theme.dart';
import 'package:home_canvas/dashboard/widget_registry.dart';
import 'package:home_canvas/dashboard/widgets/tile_bits.dart';
import 'package:home_canvas/l10n/l10n.dart';
import 'package:home_canvas/widgets/pause_when_hidden.dart';
import 'package:home_canvas/widgets/shown_timers.dart';

import 'android_library.dart';
import 'android_pages.dart';
import 'android_session.dart';

/// The chosen apps, how Android is, and a way to stop it.
class AndroidTile extends StatefulWidget {
  const AndroidTile({super.key, required this.w, this.session, this.library});

  final DashboardWidgetContext w;

  /// The panel's own unless given.
  final AndroidSession? session;
  final AndroidLibrary? library;

  @override
  State<AndroidTile> createState() => _AndroidTileState();
}

class _AndroidTileState extends State<AndroidTile>
    with PauseWhenHidden, ShownTimers {
  AndroidSession get _session => widget.session ?? AndroidSession.instance;
  AndroidLibrary get _library => widget.library ?? AndroidLibrary.instance;

  /// Touched once: the next touch stops Android.
  bool _sure = false;
  Timer? _sureTimer;

  @override
  void initState() {
    super.initState();
    unawaited(_session.refresh());
    everyWhileShown(const Duration(minutes: 1), _session.refresh);
    // Often, so what was just got from F-Droid is there on the way back.
    unawaited(_library.refresh());
    everyWhileShown(const Duration(seconds: 10), _library.refresh);
  }

  @override
  void dispose() {
    _sureTimer?.cancel();
    super.dispose();
  }

  void _stopTapped() {
    _sureTimer?.cancel();
    if (_sure) {
      setState(() => _sure = false);
      unawaited(_session.stop());
      return;
    }
    setState(() => _sure = true);
    _sureTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _sure = false);
    });
  }

  void _open(AndroidApp app) {
    final minutes = int.tryParse(widget.w.option('closeAfter', '60'));
    unawaited(
      _session.open(
        app,
        closeAfter: minutes == 0 ? null : Duration(minutes: minutes ?? 60),
      ),
    );
  }

  /// The chosen ones first, then the rest of what is installed.
  List<AndroidApp> _apps() {
    final chosen = <AndroidApp>[];
    for (final row in widget.w.rows('apps')) {
      final package = '${row['package'] ?? ''}'.trim();
      final app = AndroidApp.fromRow(row, icon: _library.find(package)?.icon);
      if (app != null) chosen.add(app);
    }
    if (widget.w.option('show', 'all') == 'chosen') return chosen;
    final named = {for (final a in chosen) a.package};
    return [
      ...chosen,
      for (final a in _library.apps)
        if (!named.contains(a.package))
          AndroidApp(name: a.name, package: a.package, icon: a.icon),
    ];
  }

  static String _nothingYet() {
    final page = AndroidPages.address();
    return page == null
        ? tr(
            'widget.android_apps.noApps',
            'No Android apps yet. Get some in Settings → System → Android apps.',
          )
        : tr(
            'widget.android_apps.noAppsPage',
            'No Android apps yet. Get some in Settings → System → Android '
                'apps, or at {address}',
            {'address': page},
          );
  }

  static String? _problemText(AndroidProblem? p) => switch (p) {
    null => null,
    AndroidProblem.badPackage => tr(
      'widget.android_apps.badPackage',
      'That isn’t a package name. It should look like app.organicmaps.',
    ),
    AndroidProblem.notInstalled => tr(
      'widget.android_apps.notInstalled',
      'That app isn’t installed in Android.',
    ),
    AndroidProblem.didNotStart => tr(
      'widget.android_apps.didNotStart',
      'Android didn’t start.',
    ),
    AndroidProblem.didNotOpen => tr(
      'widget.android_apps.didNotOpen',
      'The app didn’t open. Touch it to try again.',
    ),
    AndroidProblem.didNotStop => tr(
      'widget.android_apps.didNotStop',
      'Android didn’t stop.',
    ),
  };

  @override
  Widget build(BuildContext context) {
    final t = widget.w.theme;
    return ListenableBuilder(
      listenable: Listenable.merge([_session, _library]),
      builder: (context, _) {
        final apps = _apps();
        final state = _session.state;
        if (state == AndroidState.missing) {
          return TileMessage(
            tr(
              'widget.android_apps.missing',
              'Waydroid isn’t installed on this panel. Android apps need it.',
            ),
            theme: t,
          );
        }
        if (state == AndroidState.notSetUp) {
          return TileMessage(
            tr(
              'widget.android_apps.notSetUp',
              'Waydroid is installed but not set up. Run “sudo waydroid init” on the panel.',
            ),
            theme: t,
          );
        }
        if (apps.isEmpty) {
          return TileMessage(_nothingYet(), theme: t);
        }
        return LayoutBuilder(
          builder: (context, c) => _content(context, c, apps, state, t),
        );
      },
    );
  }

  Widget _content(
    BuildContext context,
    BoxConstraints c,
    List<AndroidApp> apps,
    AndroidState state,
    DashboardTheme t,
  ) {
    final labelH = (c.maxHeight * 0.14).clamp(18.0, 40.0);
    final problem = _problemText(_session.problem);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: labelH,
          child: TileLabel(
            icon: Icons.android,
            text: tr('widget.android_apps.android', 'Android'),
            theme: t,
            size: labelH * 0.5,
            trailing: _chip(state, labelH * 0.46, StatusColours.of(t)),
          ),
        ),
        if (problem != null)
          SizedBox(
            height: labelH * 0.8,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                problem,
                style: TextStyle(
                  color: StatusColours.of(t).warn,
                  fontSize: labelH * 0.46,
                ),
              ),
            ),
          ),
        SizedBox(height: labelH * 0.2),
        Expanded(child: _grid(apps, state, t)),
      ],
    );
  }

  Widget? _chip(AndroidState state, double size, StatusColours status) {
    final (text, colour) = switch (state) {
      AndroidState.running when _sure => (
        tr('widget.android_apps.touchAgain', 'Touch again to stop'),
        status.bad,
      ),
      AndroidState.running => (
        tr('widget.android_apps.stop', 'Running · Stop'),
        status.good,
      ),
      AndroidState.starting => (
        tr('widget.android_apps.starting', 'Starting…'),
        status.warn,
      ),
      AndroidState.stopping => (
        tr('widget.android_apps.stopping', 'Stopping…'),
        status.warn,
      ),
      AndroidState.stopped => (
        tr('widget.android_apps.stopped', 'Stopped'),
        widget.w.theme.textSecondary,
      ),
      _ => (null, status.warn),
    };
    if (text == null) return null;
    final chip = StatusChip(text: text, colour: colour, size: size);
    if (state != AndroidState.running) return chip;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _stopTapped,
      child: chip,
    );
  }

  Widget _grid(List<AndroidApp> apps, AndroidState state, DashboardTheme t) {
    return LayoutBuilder(
      builder: (context, c) {
        // As many across as makes the biggest squares; past a size a finger
        // can hit, the rest scroll.
        var across = 1;
        var side = 0.0;
        for (var n = 1; n <= apps.length; n++) {
          final rows = (apps.length / n).ceil();
          final s = (c.maxWidth / n) < (c.maxHeight / rows)
              ? c.maxWidth / n
              : c.maxHeight / rows;
          if (s > side) {
            side = s;
            across = n;
          }
        }
        if (side < 76) {
          across = (c.maxWidth / 76).floor().clamp(1, apps.length);
        }
        final rows = (apps.length / across).ceil();
        final h = (c.maxHeight / rows).clamp(
          c.maxHeight < 76 ? c.maxHeight : 76.0,
          190.0,
        );
        final usable = state != AndroidState.stopping;
        return GridView.builder(
          padding: EdgeInsets.zero,
          physics: h * rows > c.maxHeight + 0.5
              ? const ClampingScrollPhysics()
              : const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: across,
            mainAxisExtent: h,
          ),
          itemCount: apps.length,
          itemBuilder: (context, i) => _AppButton(
            app: apps[i],
            theme: t,
            opening: _session.opening == apps[i].package,
            onTap: usable && state != AndroidState.starting
                ? () => _open(apps[i])
                : null,
          ),
        );
      },
    );
  }
}

class _AppButton extends StatelessWidget {
  const _AppButton({
    required this.app,
    required this.theme,
    required this.opening,
    required this.onTap,
  });

  final AndroidApp app;
  final DashboardTheme theme;
  final bool opening;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: app.name,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Opacity(
          opacity: onTap == null && !opening ? 0.45 : 1,
          child: LayoutBuilder(
            builder: (context, c) {
              final side = c.maxHeight < c.maxWidth ? c.maxHeight : c.maxWidth;
              final icon = side * 0.56;
              return Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: icon,
                    height: icon,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: theme.accent.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(icon * 0.28),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: app.glyph.isEmpty && app.icon != null
                        ? Image.file(
                            app.icon!,
                            width: icon,
                            height: icon,
                            fit: BoxFit.cover,
                            cacheWidth: 256,
                            errorBuilder: (_, _, _) => _letter(icon),
                          )
                        : _letter(icon),
                  ),
                  SizedBox(height: side * 0.05),
                  SizedBox(
                    height: side * 0.2,
                    child: Text(
                      opening
                          ? tr('widget.android_apps.opening', 'Opening…')
                          : app.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textScaler: TextScaler.noScaling,
                      style: TextStyle(
                        color: opening
                            ? theme.textSecondary
                            : theme.textPrimary,
                        fontSize: side * 0.13,
                        height: 1.2,
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _letter(double icon) => Text(
    app.glyph.isEmpty
        ? app.name.characters.first.toUpperCase()
        : app.glyph.characters.first,
    textScaler: TextScaler.noScaling,
    style: TextStyle(
      color: theme.accent,
      fontSize: icon * 0.52,
      height: 1.1,
      fontWeight: FontWeight.w700,
    ),
  );
}
