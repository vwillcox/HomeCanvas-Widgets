import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:home_canvas/services/home_assistant_service.dart';
import 'package:home_canvas/services/immich_service.dart';
import 'package:home_canvas/services/unifi_service.dart';
import 'package:home_canvas/widgets/pause_when_hidden.dart';
import 'package:home_canvas/widgets/shown_timers.dart';
import 'package:home_canvas/dashboard/dashboard_theme.dart';
import 'package:home_canvas/dashboard/widget_registry.dart';
import 'package:home_canvas/dashboard/widgets/tile_bits.dart';
import 'package:home_canvas/l10n/l10n.dart';
import 'package:home_canvas/services/http_client.dart';

import 'updates_install.dart';

export 'updates_install.dart' show PendingUpdate;

/// Whether [latest] is a newer version than [current]: "v3.3.0" against
/// "3.2.2". Only the numbers are compared, so a "v" or a suffix does not
/// matter.
bool isNewer(String latest, String current) {
  List<int> parts(String v) =>
      RegExp(r'\d+')
          .allMatches(v.split('-').first)
          .map((m) => int.parse(m[0]!))
          .toList();
  final a = parts(latest), b = parts(current);
  for (var i = 0; i < 3; i++) {
    final x = i < a.length ? a[i] : 0, y = i < b.length ? b[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}

/// The updates waiting across the house's systems: Immich against its
/// latest release, Home Assistant's own update entities, and UniFi firmware.
/// Home Assistant's can be installed from here, once asked about.
class UpdatesWidget extends StatefulWidget {
  const UpdatesWidget({super.key, required this.w});

  final DashboardWidgetContext w;

  /// Immich's latest release, when tests should not ask GitHub.
  @visibleForTesting
  static String? debugLatestImmich;

  /// The running Immich version, when tests should not ask the server.
  @visibleForTesting
  static String? debugRunningImmich;

  @override
  State<UpdatesWidget> createState() => _UpdatesWidgetState();
}

class _UpdatesWidgetState extends State<UpdatesWidget>
    with PauseWhenHidden, ShownTimers {
  /// GitHub allows sixty unauthenticated requests an hour; the answer is
  /// kept for six, and shared by every tile.
  static (String, DateTime)? _latestImmich;
  static String? _runningImmich;
  static final Dio _github = httpClient(
    headers: {'Accept': 'application/vnd.github+json'},
  );

  Timer? _timer;
  final Installs _installs = Installs.instance;

  bool _on(String key) => widget.w.option(key, true);

  late final ImmichService _immich = context.read<ImmichService>();

  /// Immich is looked at only on a panel that has one. Without, neither it
  /// nor GitHub is asked, and it has no row: the dashboard needs no Immich.
  bool get _immichOn => _on('immich') && _immich.config.isConfigured;
  bool _wasConnected = false;

  @override
  void initState() {
    super.initState();
    // Connected later, from Settings: looked at then, without a restart.
    _immich.config.addListener(_connectionChanged);
    _wasConnected = _immich.config.isConfigured;
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
    _timer = everyWhileShown(const Duration(minutes: 30), () => _refresh());
    _installs.addListener(_installsChanged);
    // One started elsewhere is followed too, while there is one.
    everyWhileShown(const Duration(seconds: 10), () {
      if (_installs.busy || !_on('homeAssistant')) return;
      final ha = context.read<HomeAssistantService>();
      if (ha.all.any((e) => e.domain == 'update' && installing(e))) {
        unawaited(ha.refresh());
      }
    });
  }

  @override
  void dispose() {
    _immich.config.removeListener(_connectionChanged);
    _installs.removeListener(_installsChanged);
    _timer?.cancel();
    super.dispose();
  }

  void _installsChanged() {
    if (mounted) setState(() {});
  }

  /// Asks about [items], then has Home Assistant install them.
  Future<void> _install(List<PendingUpdate> items) async {
    final ha = context.read<HomeAssistantService>();
    final failed = items.length == 1 ? _installs.failed[items.first.id] : null;
    if (await confirmInstall(context, items, failed: failed)) {
      await _installs.install(items, ha);
    }
  }

  void _connectionChanged() {
    final connected = _immich.config.isConfigured;
    if (!mounted || connected == _wasConnected) return;
    _wasConnected = connected;
    // Another server may run another version.
    _runningImmich = null;
    unawaited(() async {
      if (_immichOn) await _checkImmich();
      if (mounted) setState(() {});
    }());
  }

  Future<void> _refresh() async {
    if (!mounted) return;
    _installs.forget();
    if (_on('homeAssistant')) {
      unawaited(context.read<HomeAssistantService>().refresh());
    }
    if (_immichOn) await _checkImmich();
    if (mounted) setState(() {});
  }

  Future<void> _checkImmich() async {
    if (UpdatesWidget.debugLatestImmich != null) {
      _latestImmich = (UpdatesWidget.debugLatestImmich!, DateTime.now());
      _runningImmich = UpdatesWidget.debugRunningImmich;
      return;
    }
    try {
      _runningImmich = await _immich.serverVersion();
    } catch (_) {}
    final cached = _latestImmich;
    if (cached != null &&
        DateTime.now().difference(cached.$2) < const Duration(hours: 6)) {
      return;
    }
    try {
      final r = await _github.get(
        'https://api.github.com/repos/immich-app/immich/releases/latest',
      );
      final tag = '${(r.data as Map)['tag_name'] ?? ''}';
      if (tag.isNotEmpty) _latestImmich = (tag, DateTime.now());
    } catch (_) {
      // GitHub unreachable or rate-limited: try again next time.
    }
  }

  List<PendingUpdate> _pending(BuildContext context) {
    final out = <PendingUpdate>[];
    final latest = _latestImmich?.$1, running = _runningImmich;
    if (_immichOn &&
        latest != null &&
        running != null &&
        isNewer(latest, running)) {
      out.add(
        PendingUpdate(
          'Immich',
          tr('widget.updates.immichServer', 'Immich server'),
          from: running,
          to: latest.replaceFirst('v', ''),
        ),
      );
    }
    if (_on('homeAssistant')) {
      for (final e in context.watch<HomeAssistantService>().all) {
        if (e.domain != 'update') continue;
        // One being installed keeps its row while Home Assistant restarts.
        if (e.state != 'on' && !_installs.isNow(e.id)) continue;
        final a = e.attributes;
        out.add(
          PendingUpdate(
            'Home Assistant',
            '${a['title'] ?? a['friendly_name'] ?? e.id}'.replaceFirst(
              RegExp(r'\s*update$', caseSensitive: false),
              '',
            ),
            from: a['installed_version'] as String?,
            to: a['latest_version'] as String?,
            entity: e,
          ),
        );
      }
    }
    if (_on('unifi')) {
      for (final d in context.watch<UnifiService>().updatableDevices) {
        out.add(
          PendingUpdate(
            'UniFi',
            d.name,
            from: d.firmwareVersion.isEmpty ? null : d.firmwareVersion,
          ),
        );
      }
    }
    return out;
  }

  _RowState _stateOf(PendingUpdate u, {required bool done}) {
    if (done) {
      // What HACS says of an integration, until the restart.
      final now = context.read<HomeAssistantService>().entity(u.id);
      return '${now?.attributes['release_summary']}'.contains(
            'Restart of Home Assistant required',
          )
          ? _RowState.restart
          : _RowState.done;
    }
    if (u.entity == null) return _RowState.waiting;
    if (_installs.isNow(u.id) || installing(u.entity)) {
      return _RowState.installing;
    }
    if (_installs.isQueued(u.id)) return _RowState.queued;
    return _on('install') && _installs.failed.containsKey(u.id)
        ? _RowState.failed
        : _RowState.waiting;
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.w.theme;
    final pending = _pending(context);
    // What went in stays a while, ticked, unless there is newer still.
    final done = [
      if (_on('homeAssistant'))
        for (final (u, _) in _installs.done.values)
          if (!pending.any((p) => p.id == u.id)) u,
    ];
    final canInstall = _on('install');
    final ready = [
      if (canInstall && !_installs.busy)
        for (final u in pending)
          if (u.installable && !installing(u.entity)) u,
    ]..sort((a, b) => (a.restartsAll ? 1 : 0) - (b.restartsAll ? 1 : 0));
    final status = StatusColours.of(t);

    return LayoutBuilder(
      builder: (context, c) {
        final labelH = (c.maxHeight * 0.1).clamp(18.0, 34.0);
        final narrow = c.maxWidth < 480;
        // Everything at once needs a tile with room for a button up there.
        final all = c.maxHeight < 150
            ? null
            : _installs.more
            ? (tr('widget.updates.stop', 'Stop after this'), _installs.stop)
            : ready.length > 1
            ? (
                tr('widget.updates.installAll', 'Install all'),
                () => unawaited(_install(ready)),
              )
            : null;
        final chip = StatusChip(
          text: pending.isEmpty
              ? tr('widget.updates.upToDate', 'Up to date')
              : tr('widget.updates.waiting', '{n} waiting', {
                  'n': pending.length,
                }),
          colour: pending.isEmpty ? status.good : status.warn,
          size: labelH * 0.5,
        );
        final everything = all == null
            ? null
            : _Button(text: all.$1, theme: t, height: 38, onTap: all.$2);
        final headH = all == null ? labelH : 40.0;
        final label = SizedBox(
          height: headH,
          child: TileLabel(
            icon: Icons.system_update_alt_rounded,
            text: tr('widget.updates.updates', 'Updates'),
            theme: t,
            size: labelH * 0.6,
            trailing: narrow
                // No room for both, and a console's bar gives less still.
                ? ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: c.maxWidth * 0.3),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: everything ?? chip,
                    ),
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 8,
                    children: [chip, ?everything],
                  ),
          ),
        );
        if (pending.isEmpty && done.isEmpty) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              label,
              Expanded(
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.check_circle_rounded,
                          color: status.good,
                          size: labelH * 1.2,
                        ),
                        SizedBox(width: labelH * 0.4),
                        Text(
                          tr(
                            'widget.updates.everythingIsUpToDate',
                            'Everything is up to date',
                          ),
                          style: TextStyle(
                            color: t.textSecondary,
                            fontSize: labelH * 0.7,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        }
        final rows = [...pending, ...done];
        final listH = c.maxHeight - headH - labelH * 0.5;
        // Tall enough for a finger where there is something to press.
        final touch = canInstall && pending.any((u) => u.installable);
        final rowH = (listH / rows.length).clamp(touch ? 46.0 : 30.0, 62.0);
        final font = rowH * (narrow && touch ? 0.3 : 0.38);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            label,
            SizedBox(height: labelH * 0.5),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                physics: rowH * rows.length > listH
                    ? const ClampingScrollPhysics()
                    : const NeverScrollableScrollPhysics(),
                children: [
                  for (final u in rows)
                    SizedBox(
                      height: rowH,
                      child: _Row(
                        key: ValueKey('${u.source} ${u.id} ${u.name}'),
                        u: u,
                        font: font,
                        theme: t,
                        stacked: narrow && rowH >= 40,
                        state: _stateOf(u, done: done.contains(u)),
                        onInstall: ready.contains(u)
                            ? () => unawaited(_install([u]))
                            : null,
                        canInstall: canInstall,
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

enum _RowState { waiting, queued, installing, failed, done, restart }

class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.u,
    required this.font,
    required this.theme,
    required this.stacked,
    required this.state,
    required this.onInstall,
    required this.canInstall,
  });

  final PendingUpdate u;
  final double font;
  final DashboardTheme theme;

  /// The versions under the name rather than beside it.
  final bool stacked;
  final _RowState state;

  /// Null where it cannot be, or not just now.
  final VoidCallback? onInstall;
  final bool canInstall;

  bool get _in => state == _RowState.done || state == _RowState.restart;

  IconData get _icon => switch (u.source) {
    'Immich' => Icons.photo_library_outlined,
    'Home Assistant' => Icons.home_outlined,
    _ => Icons.router_outlined,
  };

  /// The versions, or how the install is going.
  Widget? _detail() {
    final status = StatusColours.of(theme);
    final (text, colour) = switch (state) {
      _RowState.waiting => (u.versions, theme.textSecondary),
      _RowState.queued => (
        tr('widget.updates.queued', 'Queued'),
        theme.textSecondary,
      ),
      _RowState.failed => (
        tr('widget.updates.failed', 'Not installed: tap for why'),
        status.bad,
      ),
      _RowState.done => (
        tr('widget.updates.installed', '{version} installed', {
          'version': u.to ?? '',
        }).trim(),
        status.good,
      ),
      _RowState.restart => (
        tr('widget.updates.restart', 'Restart Home Assistant to finish'),
        status.warn,
      ),
      _RowState.installing => (
        switch (installProgress(u.entity)) {
          final double p => '${(p * 100).round()}%',
          _ => tr('widget.updates.installing', 'Installing…'),
        },
        theme.textSecondary,
      ),
    };
    if (text.isEmpty) return null;
    final words = shrinkInRow(
      Text(
        text,
        style: TextStyle(
          color: colour,
          fontSize: font * 0.8,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      right: !stacked,
    );
    if (state != _RowState.installing) return words;
    return Row(
      children: [
        Expanded(
          child: TileProgress(
            theme: theme,
            value: installProgress(u.entity),
            height: font * 0.3,
          ),
        ),
        SizedBox(width: font * 0.5),
        words,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail();
    final name = Text(
      u.name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(color: theme.textPrimary, fontSize: font),
    );
    final row = Row(
      children: [
        Icon(
          _in ? Icons.check_circle_rounded : _icon,
          size: font * 1.2,
          color: _in ? StatusColours.of(theme).good : theme.textSecondary,
        ),
        SizedBox(width: font * 0.6),
        Expanded(
          child: stacked && detail != null
              ? Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [name, detail],
                )
              : name,
        ),
        if (!stacked && detail != null) ...[
          SizedBox(width: font * 0.5),
          Expanded(child: detail),
        ],
        if (onInstall != null) ...[
          SizedBox(width: font * 0.6),
          _Button(
            text: state == _RowState.failed
                ? tr('widget.updates.again', 'Try again')
                : tr('widget.updates.install', 'Install'),
            theme: theme,
            height: 40,
            onTap: onInstall!,
          ),
        ],
      ],
    );
    // One waiting its turn, or for another to finish, has nothing to say.
    final canLater = canInstall && u.installable;
    final tap =
        onInstall ??
        (state == _RowState.waiting && !canLater
            ? () => unawaited(showWhere(context, u))
            : null);
    if (tap == null) return row;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: tap,
      child: row,
    );
  }
}

/// A button in the theme's accent, or a console's block.
class _Button extends StatelessWidget {
  const _Button({
    required this.text,
    required this.theme,
    required this.height,
    required this.onTap,
  });

  final String text;
  final DashboardTheme theme;
  final double height;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final label = Text(
      tileCased(theme, text),
      maxLines: 1,
      style: TextStyle(
        color: theme.isLcars ? null : theme.accent,
        fontSize: 15,
        fontWeight: FontWeight.w700,
      ),
    );
    if (theme.isLcars) {
      return TileBlock(
        colour: theme.accent,
        height: height,
        onTap: onTap,
        child: label,
      );
    }
    return Material(
      color: theme.accent.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(height / 2),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: height,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: label,
        ),
      ),
    );
  }
}

final updatesWidgetType = DashboardWidgetType(
  type: 'updates',
  category: WidgetCategory.homeLab,
  name: 'Updates',
  description:
      'Updates waiting across the house: Immich against its latest '
      'release, Home Assistant’s own updates, and UniFi firmware — in one '
      'list, or a tick when there are none. Home Assistant’s can be '
      'installed from the panel, after it asks.',
  glyph: '⬆️',
  defaultWidth: 4,
  defaultHeight: 2,
  minWidth: 2,
  minHeight: 1,
  fitsItself: true,
  options: const [
    WidgetOption(
      key: 'immich',
      label: 'Immich',
      kind: OptionKind.boolean,
      defaultValue: true,
    ),
    WidgetOption(
      key: 'homeAssistant',
      label: 'Home Assistant',
      kind: OptionKind.boolean,
      defaultValue: true,
      help: 'Uses the Home Assistant connection in Settings.',
    ),
    WidgetOption(
      key: 'unifi',
      label: 'UniFi firmware',
      kind: OptionKind.boolean,
      defaultValue: true,
    ),
    WidgetOption(
      key: 'install',
      label: 'Install from the panel',
      kind: OptionKind.boolean,
      defaultValue: true,
      help:
          'A button on each of Home Assistant’s updates, which asks before it '
          'installs anything. The token in Settings must be an '
          'administrator’s. Off, updates are only listed.',
    ),
  ],
  preview: const [
    PreviewLine('Updates · 2 waiting', scale: 0.11, muted: true),
    PreviewLine('Home Assistant Core   2026.9.1 → 2026.9.2', scale: 0.12),
    PreviewLine('USW Flex 2.5G 5   2.1.8', scale: 0.12),
  ],
  build: (context, w) => UpdatesWidget(w: w),
);

/// What this add-on brings: the panel registers each of these.
final widgetTypes = <DashboardWidgetType>[updatesWidgetType];
