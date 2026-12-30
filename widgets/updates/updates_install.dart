import 'dart:async';

import 'package:flutter/material.dart';

import 'package:home_canvas/l10n/l10n.dart';
import 'package:home_canvas/services/home_assistant_service.dart';

/// One thing with an update waiting.
@immutable
class PendingUpdate {
  const PendingUpdate(
    this.source,
    this.name, {
    this.from,
    this.to,
    this.entity,
  });

  /// "Immich", "Home Assistant", "UniFi".
  final String source;
  final String name;
  final String? from;
  final String? to;

  /// Home Assistant's own entity for it. Null for anything else, which the
  /// panel has no way to install.
  final HaEntity? entity;

  String get id => entity?.id ?? '';

  /// What Home Assistant says the entity can do: 1 is install, 8 is make a
  /// backup first.
  int get _can => switch (entity?.attributes['supported_features']) {
    final num n => n.toInt(),
    _ => 0,
  };
  bool get installable => _can & 1 != 0;
  bool get backup => installable && _can & 8 != 0;

  String get versions => [?from, ?to].join(' → ');

  /// Whether the first number changes, 1.9 to 2.0: where things may break.
  /// Not known for anything that isn't numbered, a commit say.
  bool get major {
    int? first(String? v) =>
        int.tryParse(RegExp(r'^[vV]?(\d+)\.\d').firstMatch(v ?? '')?[1] ?? '');
    final a = first(from), b = first(to);
    return a != null && b != null && a != b;
  }

  /// Home Assistant and its system restart as they update, so they go last.
  bool get restartsAll =>
      RegExp(r'^Home Assistant (Core|Operating System|Supervisor)$')
          .hasMatch(name);
}

/// Whether Home Assistant says [e] is being installed now, by whoever.
bool installing(HaEntity? e) {
  // A number is how far it has got, from before 2024.12.
  final p = e?.attributes['in_progress'];
  return p == true || p is num;
}

/// How far, 0 to 1. Null where it does not say.
double? installProgress(HaEntity? e) {
  final p = e?.attributes['update_percentage'] ?? e?.attributes['in_progress'];
  return p is num ? (p / 100).clamp(0.0, 1.0) : null;
}

/// The updates being installed, one at a time, whichever tile asked. Kept
/// apart from the tiles so that turning the page loses nothing.
///
/// Home Assistant answers the call only once the install is over, and
/// carries on with it if the panel stops waiting, as it does after ten
/// seconds. So the answer is only a hint: how it went is read from the
/// entity itself.
class Installs extends ChangeNotifier {
  Installs._();
  static Installs instance = Installs._();

  @visibleForTesting
  static void debugReset() => instance = Installs._();

  /// A little over what [HomeAssistantService.refresh] keeps its answer for.
  static const poll = Duration(seconds: 6);

  /// In polls: how long to wait for Home Assistant to come back (it may be
  /// restarting), for an install it has not mentioned, and for the version
  /// to change once it is over.
  static const _away = 150, _silent = 100, _settle = 10;

  PendingUpdate? _now;
  final List<PendingUpdate> _queue = [];

  /// Why each that failed did, and when each that went in did, by entity.
  final Map<String, String> failed = {};
  final Map<String, (PendingUpdate, DateTime)> done = {};

  bool get busy => _now != null;
  bool get more => _queue.isNotEmpty;
  bool isNow(String id) => _now?.id == id;
  bool isQueued(String id) => _queue.any((u) => u.id == id);

  /// Leaves the rest of the queue. What is being installed cannot be stopped.
  void stop() {
    _queue.clear();
    notifyListeners();
  }

  /// Drops those that went in a while ago.
  void forget() => done.removeWhere(
    (_, d) => DateTime.now().difference(d.$2) > const Duration(minutes: 5),
  );

  /// Installs [items] in turn, stopping at the first that fails.
  Future<void> install(
    List<PendingUpdate> items,
    HomeAssistantService ha,
  ) async {
    if (busy || items.isEmpty) return;
    _queue.addAll(items);
    failed.clear();
    try {
      for (var first = true; _queue.isNotEmpty; first = false) {
        final u = _now = _queue.removeAt(0);
        notifyListeners();
        final why = await _one(u, ha, patient: !first);
        if (why == null) {
          done[u.id] = (u, DateTime.now());
        } else {
          failed[u.id] = why;
          _queue.clear();
        }
      }
    } finally {
      _now = null;
      _queue.clear();
      notifyListeners();
    }
  }

  static bool _there(HomeAssistantService ha, String id) =>
      ha.error == null && !(ha.entity(id)?.unavailable ?? true);

  static bool _isIn(HaEntity e, PendingUpdate u) =>
      e.attributes['installed_version'] == u.to ||
      (e.state == 'off' && e.attributes['skipped_version'] == null);

  /// Installs [u], and says why not if it did not go in. A [patient] one
  /// follows another, which may have Home Assistant restarting.
  Future<String?> _one(
    PendingUpdate u,
    HomeAssistantService ha, {
    required bool patient,
  }) async {
    final unreachable = tr(
      'widget.updates.unreachable',
      'Could not reach Home Assistant',
    );
    for (var n = 0; ; n++) {
      await ha.refresh();
      if (_there(ha, u.id)) break;
      if (n >= (patient ? _away : 1)) return ha.error ?? unreachable;
      await Future<void>.delayed(poll);
    }
    final before = ha.entity(u.id)!;
    if (_isIn(before, u)) return null;
    // Only what was agreed to.
    if (before.attributes['latest_version'] != u.to) {
      return tr(
        'widget.updates.changed',
        'A different version is waiting now. Look at it and try again.',
      );
    }

    // Null until it answers. False only where it said no: past eight
    // seconds, a no is the panel having stopped waiting.
    bool? took;
    var waited = false;
    if (installing(before)) {
      waited = true;
    } else {
      final patience = Timer(const Duration(seconds: 8), () => waited = true);
      unawaited(
        ha
            .service('update', 'install', {
              'entity_id': u.id,
              if (u.backup) 'backup': true,
            })
            .then((ok) {
              patience.cancel();
              if (ok || !waited) took = ok;
            }),
      );
    }

    var seen = waited && installing(before), idle = 0, away = 0;
    while (true) {
      await Future<void>.delayed(poll);
      await ha.refresh();
      if (!_there(ha, u.id)) {
        if (took == false) return ha.error ?? unreachable;
        if (++away > _away) return ha.error ?? unreachable;
        continue;
      }
      away = 0;
      final e = ha.entity(u.id)!;
      if (_isIn(e, u)) return null;
      if (installing(e)) {
        seen = true;
        idle = 0;
        // Already going when it was asked: it said no to a second.
        took = null;
        waited = true;
        continue;
      }
      if (took == false) {
        return tr(
          'widget.updates.refused2',
          'Home Assistant refused to install it, and its log says why. If '
              'its Marketplace has a warning you have not accepted, sign in '
              'as the user whose token the panel has, open the Marketplace '
              'and accept it, then try again.',
        );
      }
      if (++idle < (took == true || seen ? _settle : _silent)) continue;
      return took == true
          ? tr(
              'widget.updates.stillWaiting',
              'Home Assistant finished, but still lists it as waiting. It may '
                  'need a restart.',
            )
          : seen
          ? tr(
              'widget.updates.stopped',
              'The install stopped without finishing. Home Assistant’s log '
                  'says why.',
            )
          : tr(
              'widget.updates.noWord',
              'Home Assistant has not said how it went. Look there before '
                  'trying again.',
            );
    }
  }
}

/// Asks before installing [items], naming each. True to go ahead.
Future<bool> confirmInstall(
  BuildContext context,
  List<PendingUpdate> items, {
  String? failed,
}) async {
  final one = items.length == 1 ? items.first : null;
  final warn = Theme.of(context).colorScheme.error;
  const words = TextStyle(fontSize: 18);
  final yes = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(
        one != null
            ? tr('widget.updates.installOne', 'Install {name}?', {
                'name': one.name,
              })
            : tr('widget.updates.installMany', 'Install {n} updates?', {
                'n': items.length,
              }),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              if (failed != null)
                Text(
                  tr('widget.updates.lastTime', 'Last time: {why}', {
                    'why': failed,
                  }),
                  style: words.copyWith(color: warn),
                ),
              for (final u in items)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (one == null) Text(u.name, style: words),
                    if (u.versions.isNotEmpty)
                      Text(
                        u.versions,
                        style: words.copyWith(
                          fontWeight: one == null ? null : FontWeight.w700,
                          fontSize: one == null ? 16 : 22,
                        ),
                      ),
                    if (u.major)
                      Text(
                        tr(
                          'widget.updates.major',
                          'A new major version: it may break something. Read '
                              'its release notes first.',
                        ),
                        style: words.copyWith(color: warn),
                      ),
                  ],
                ),
              Text(
                [
                  if (one == null)
                    tr(
                      'widget.updates.inTurn',
                      'They go in one at a time, and stop if one fails.',
                    ),
                  if (one != null && one.backup)
                    tr(
                      'widget.updates.backup',
                      'Home Assistant is asked to make a backup first.',
                    ),
                  if (one == null && items.any((u) => u.backup))
                    tr(
                      'widget.updates.backupSome',
                      'Home Assistant is asked for a backup first where it '
                          'can make one.',
                    ),
                  tr(
                    'widget.updates.mayRestart',
                    'Home Assistant may need a restart afterwards.',
                  ),
                ].join(' '),
                style: words,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(tr('widget.updates.cancel', 'Cancel'), style: words),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(
            one != null
                ? tr('widget.updates.install', 'Install')
                : tr('widget.updates.installAll', 'Install all'),
            style: words,
          ),
        ),
      ],
    ),
  );
  return yes ?? false;
}

/// Says where to update [u], which the panel cannot.
Future<void> showWhere(BuildContext context, PendingUpdate u) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(u.name),
        content: Text(switch (u.source) {
          'Immich' => tr(
            'widget.updates.whereImmich',
            'The panel cannot update Immich. Update it on the server it '
                'runs on.',
          ),
          'UniFi' => tr(
            'widget.updates.whereUnifi',
            'The panel cannot update UniFi devices. Update it from the UniFi '
                'console.',
          ),
          _ => tr(
            'widget.updates.whereHomeAssistant',
            'This one is not installed from the panel. Look under Settings '
                'in Home Assistant.',
          ),
        }, style: const TextStyle(fontSize: 18)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(
              tr('widget.updates.close', 'Close'),
              style: const TextStyle(fontSize: 18),
            ),
          ),
        ],
      ),
    );
