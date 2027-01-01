import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:home_canvas/dashboard/dashboard_theme.dart';
import 'package:home_canvas/dashboard/widget_registry.dart';
import 'package:home_canvas/dashboard/widgets/tile_bits.dart';
import 'package:home_canvas/l10n/l10n.dart';
import 'package:home_canvas/widgets/pause_when_hidden.dart';
import 'package:home_canvas/widgets/shown_timers.dart';

import 'ttp_feed.dart';

/// Certificates with fewer days than this are pointed out. ttp renews them
/// well before, so one this close has probably failed to renew.
const _certWarning = 14;

/// Slower than this is marked amber.
const _slowMs = 1500;

/// How the sites behind ttp, a reverse proxy, are doing.
class TtpSitesWidget extends StatefulWidget {
  const TtpSitesWidget({super.key, required this.w});

  final DashboardWidgetContext w;

  /// Reads the feed in place of the network, for tests.
  @visibleForTesting
  static Future<TtpStatus> Function(TtpCode code)? debugFetch;

  @override
  State<TtpSitesWidget> createState() => _TtpSitesWidgetState();
}

class _TtpSitesWidgetState extends State<TtpSitesWidget>
    with PauseWhenHidden, ShownTimers {
  TtpClient? _client;
  TtpCode? _code;
  TtpStatus? _status;
  DateTime? _readAt;
  Object? _error;
  String? _open;
  Timer? _timer;
  int _interval = 0;
  bool _busy = false;

  String get _rawCode => '${widget.w.config.options['code'] ?? ''}'.trim();
  bool _on(String key, bool otherwise) =>
      (widget.w.config.options[key] ?? otherwise) == true;

  int get _everySeconds =>
      (int.tryParse('${widget.w.config.options['everySeconds'] ?? 30}') ?? 30)
          .clamp(10, 3600);

  @override
  void initState() {
    super.initState();
    _settings();
  }

  @override
  void didUpdateWidget(covariant TtpSitesWidget old) {
    super.didUpdateWidget(old);
    _settings();
  }

  @override
  void dispose() {
    _client?.close();
    super.dispose();
  }

  void _settings() {
    if (_interval != _everySeconds) {
      _timer?.cancel();
      _interval = _everySeconds;
      _timer = everyWhileShown(Duration(seconds: _interval), _read);
    }
    final code = TtpCode.parse(_rawCode);
    if (code == _code) return;
    _client?.close();
    _client = null;
    _code = code;
    _status = null;
    _readAt = null;
    _error = null;
    _busy = false;
    unawaited(_read());
  }

  Future<void> _read() async {
    final code = _code;
    if (code == null || _busy) return;
    _busy = true;
    TtpStatus? status;
    Object? error;
    try {
      final fake = TtpSitesWidget.debugFetch;
      status = fake != null
          ? await fake(code)
          : await (_client ??= TtpClient(code)).fetch();
    } catch (e) {
      error = e;
    }
    // An answer for a code that has since been changed is nobody's.
    if (!mounted || code != _code) return;
    setState(() {
      _busy = false;
      _error = error;
      if (status != null) {
        _status = status;
        _readAt = DateTime.now();
      }
    });
  }

  String _errorText(Object e) => switch (e) {
    TtpTokenException() => tr(
      'widget.ttp_sites.newCode',
      'ttp no longer accepts this code. Run “ttp status code” and paste the new one in the widget settings.',
    ),
    TtpIdentityException() => tr(
      'widget.ttp_sites.otherMachine',
      'What answers at that address isn’t the ttp this code came from.',
    ),
    TtpVersionException() => tr(
      'widget.ttp_sites.newer',
      'This ttp is newer than the widget: update the add-on.',
    ),
    FormatException() => tr(
      'widget.ttp_sites.notTtp',
      'ttp’s answer couldn’t be read.',
    ),
    _ => tr('widget.ttp_sites.noAnswer', 'ttp isn’t answering.'),
  };

  @override
  Widget build(BuildContext context) {
    final t = widget.w.theme;
    if (_code == null) {
      return TileMessage(
        _rawCode.isEmpty
            ? tr(
                'widget.ttp_sites.addCode',
                'Run “ttp status code” on the machine ttp runs on, and paste what it prints in the widget settings.',
              )
            : tr(
                'widget.ttp_sites.badCode',
                'That isn’t a connection code. Paste all of what “ttp status code” prints.',
              ),
        theme: t,
      );
    }
    final status = _status;
    if (status == null) {
      return TileMessage(
        _error == null
            ? tr('widget.ttp_sites.asking', 'Asking ttp…')
            : _errorText(_error!),
        theme: t,
      );
    }
    return TtpBoard(
      status: status,
      theme: t,
      now: DateTime.now(),
      problem: _error == null ? null : _errorText(_error!),
      readAt: _readAt,
      summary: _on('summary', true),
      onlyProblems: _on('onlyProblems', false),
      hosts: widget.w.config.options['names'] == 'host',
      open: _open,
      onTap: (site) =>
          setState(() => _open = _open == site.name ? null : site.name),
    );
  }
}

String _ago(DateTime then, DateTime now) {
  final d = now.difference(then);
  if (d.inMinutes < 1) return tr('widget.ttp_sites.justNow', 'just now');
  if (d.inHours < 1) {
    return tr('widget.ttp_sites.minutesAgo', '{n} min ago', {'n': d.inMinutes});
  }
  if (d.inDays < 1) {
    return tr('widget.ttp_sites.hoursAgo', '{n} h ago', {'n': d.inHours});
  }
  return tr('widget.ttp_sites.daysAgo', '{n} d ago', {'n': d.inDays});
}

String _count(int n) => n < 10000
    ? '$n'
    : n < 1000000
    ? '${(n / 1000).toStringAsFixed(n < 100000 ? 1 : 0)}k'
    : '${(n / 1000000).toStringAsFixed(1)}M';

/// The tile itself, from a status already read.
class TtpBoard extends StatelessWidget {
  const TtpBoard({
    super.key,
    required this.status,
    required this.theme,
    required this.now,
    required this.onTap,
    this.problem,
    this.readAt,
    this.summary = true,
    this.onlyProblems = false,
    this.hosts = false,
    this.open,
  });

  final TtpStatus status;
  final DashboardTheme theme;
  final DateTime now;
  final ValueChanged<TtpSite> onTap;

  /// Why the last reading failed, if it did: what is shown is then old.
  final String? problem;
  final DateTime? readAt;
  final bool summary;
  final bool onlyProblems;
  final bool hosts;
  final String? open;

  static bool _certBad(TtpSite s) =>
      s.state != SiteState.off &&
      s.certState != null &&
      (s.certState != 'valid' || (s.certDays ?? 0) < _certWarning);

  static int _rank(TtpSite s) => switch (s.state) {
    SiteState.down => 0,
    _ when _certBad(s) => 1,
    SiteState.off => 3,
    _ => 2,
  };

  @override
  Widget build(BuildContext context) {
    final colours = StatusColours.of(theme);
    // Trouble first; otherwise in ttp's own order.
    final sites = [
      for (var rank = 0; rank < 4; rank++)
        if (!onlyProblems || rank < 2)
          ...status.sites.where((s) => _rank(s) == rank),
    ];
    final stale = problem != null;
    final up = status.sites.where((s) => s.state == SiteState.up).length;
    final (String text, Color colour) chip = stale
        ? (tr('widget.ttp_sites.noAnswerShort', 'No answer'), colours.warn)
        : status.down > 0
        ? (
            tr('widget.ttp_sites.down', '{n} down', {'n': status.down}),
            colours.bad,
          )
        : up < status.watched.length
        // Not “all”: ttp can't tell about some of them.
        ? (tr('widget.ttp_sites.up', '{n} up', {'n': up}), colours.good)
        : (tr('widget.ttp_sites.allUp', 'All up'), colours.good);

    return LayoutBuilder(
      builder: (context, c) {
        final labelH = (c.maxHeight * 0.1).clamp(16.0, 32.0);
        final label = SizedBox(
          height: labelH,
          child: TileLabel(
            icon: Icons.dns_outlined,
            text: tr('widget.ttp_sites.sites', 'Sites'),
            theme: theme,
            size: math.min(labelH * 0.6, c.maxWidth * 0.07),
            // LCARS has no room for both on a narrow tile; the list says it.
            trailing: theme.isLcars && c.maxWidth < 190
                ? null
                : StatusChip(
                    text: chip.$1,
                    colour: chip.$2,
                    size: math.min(labelH * 0.5, c.maxWidth * 0.06),
                  ),
          ),
        );
        final left = c.maxHeight - labelH * 1.35;
        final figuresH = summary && left > 150 && c.maxWidth > 190
            ? (left * 0.24).clamp(44.0, 96.0)
            : 0.0;
        final listH = left - figuresH * 1.15;
        // As few columns as show every site at a size to read across a room.
        final most = (c.maxWidth / 330).floor().clamp(1, 4);
        var columns = 1;
        while (columns < most && (sites.length / columns).ceil() * 44 > listH) {
          columns++;
        }
        final perColumn = math.max(1, (sites.length / columns).ceil());
        final columnW = c.maxWidth / columns;
        final rowH = (listH / perColumn).clamp(32.0, 54.0);
        List<Widget> column(int i) => [
          for (final s in sites.skip(i * perColumn).take(perColumn)) ...[
            _Row(
              site: s,
              name: hosts && s.host.isNotEmpty ? s.host : s.name,
              height: rowH,
              wide: columnW > 300,
              theme: theme,
              colours: colours,
              certBad: _certBad(s),
              onTap: () => onTap(s),
            ),
            if (open == s.name)
              _Line(
                text: _details(s),
                theme: theme,
                size: rowH * 0.34,
                indent: rowH * 0.5,
              ),
          ],
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            label,
            SizedBox(height: labelH * 0.35),
            if (figuresH > 0) ...[
              SizedBox(
                height: figuresH,
                child: _Figures(
                  status: status,
                  theme: theme,
                  colours: colours,
                  height: figuresH,
                  bars: c.maxWidth > 330,
                ),
              ),
              SizedBox(height: figuresH * 0.15),
            ],
            Expanded(
              child: sites.isEmpty
                  ? TileMessage(
                      status.sites.isEmpty
                          ? tr(
                              'widget.ttp_sites.noSites',
                              'ttp has no sites yet.',
                            )
                          : tr(
                              'widget.ttp_sites.nothingWrong',
                              '{n} sites, nothing wrong.',
                              {'n': status.watched.length},
                            ),
                      theme: theme,
                    )
                  : Opacity(
                      opacity: stale ? 0.55 : 1,
                      child: ListView(
                        padding: EdgeInsets.zero,
                        physics: const ClampingScrollPhysics(),
                        children: [
                          if (stale)
                            _Line(
                              text: readAt == null
                                  ? problem!
                                  : '$problem ${tr('widget.ttp_sites.lastRead', 'Last read {when}.', {'when': _ago(readAt!, now)})}',
                              theme: theme,
                              size: rowH * 0.34,
                            ),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (var i = 0; i < columns; i++) ...[
                                if (i > 0) const SizedBox(width: 28),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: column(i),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }

  /// All there is to know about one site, for when it is touched.
  String _details(TtpSite s) => [
    if (s.host.isNotEmpty) s.host,
    if (s.connector.isNotEmpty && s.connector != 'hub')
      tr('widget.ttp_sites.via', 'on {machine}', {'machine': s.connector}),
    if (s.access) tr('widget.ttp_sites.login', 'behind a login'),
    if (s.state == SiteState.unknown)
      tr(
        'widget.ttp_sites.unknownWhy',
        'ttp can’t check this one from where it is',
      ),
    if (s.state == SiteState.down && s.since != null)
      tr('widget.ttp_sites.since', 'went down {when}', {
        'when': _ago(s.since!, now),
      }),
    if (s.certDays != null)
      tr('widget.ttp_sites.certDays', 'certificate: {n} days left', {
        'n': s.certDays,
      }),
    if (s.traffic case final v?) ...[
      tr(
        'widget.ttp_sites.hourDay',
        '{hour} requests in the last hour, {day} in a day',
        {'hour': _count(v.hour), 'day': _count(v.day)},
      ),
      if (v.errorsDay > 0)
        tr('widget.ttp_sites.errorsDay', '{n} errors in a day', {
          'n': _count(v.errorsDay),
        }),
      if (v.last != null)
        tr('widget.ttp_sites.lastVisit', 'last visit {when}', {
          'when': _ago(v.last!, now),
        }),
    ],
  ].join(' · ');
}

/// The totals over the list: requests with a bar for each hour, errors, the
/// tunnel and the certificate that runs out first.
class _Figures extends StatelessWidget {
  const _Figures({
    required this.status,
    required this.theme,
    required this.colours,
    required this.height,
    required this.bars,
  });

  final TtpStatus status;
  final DashboardTheme theme;
  final StatusColours colours;
  final double height;
  final bool bars;

  @override
  Widget build(BuildContext context) {
    final cert = status.soonestCert;
    final errors = status.errors;
    return Row(
      children: [
        _figure(
          _count(status.requests),
          tr('widget.ttp_sites.requestsToday', 'requests in a day'),
        ),
        if (bars && status.hourly.length > 1)
          Expanded(
            flex: 3,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: CustomPaint(
                size: Size.infinite,
                painter: _Bars(
                  status.hourly,
                  theme.accent,
                  square: theme.isLcars,
                ),
              ),
            ),
          ),
        _figure(
          _count(errors),
          tr('widget.ttp_sites.errors', 'errors'),
          colour: errors > 0 ? colours.warn : null,
        ),
        if (status.tunnel != 'none')
          _figure(
            '${status.connections}',
            tr('widget.ttp_sites.tunnel', 'tunnel links'),
            colour: status.tunnel == 'ok' ? null : colours.bad,
          ),
        if (cert != null)
          _figure(
            '$cert',
            tr('widget.ttp_sites.certLeft', 'days, next cert'),
            colour: cert < _certWarning ? colours.warn : null,
          ),
      ],
    );
  }

  Widget _figure(String value, String name, {Color? colour}) => Expanded(
    flex: 2,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Column(
        children: [
          Expanded(
            flex: 3,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                maxLines: 1,
                style: TextStyle(
                  color: colour ?? theme.textPrimary,
                  fontSize: height * 0.42,
                  fontWeight: FontWeight.w700,
                  height: 1.1,
                ),
              ),
            ),
          ),
          Expanded(
            flex: 2,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                tileCased(theme, name),
                maxLines: 1,
                style: TextStyle(
                  color: theme.textSecondary,
                  fontSize: math.max(10, height * 0.17),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _Bars extends CustomPainter {
  _Bars(this.values, this.colour, {required this.square});

  final List<int> values;
  final Color colour;
  final bool square;

  @override
  void paint(Canvas canvas, Size size) {
    final most = values.fold(1, math.max);
    final step = size.width / values.length;
    for (var i = 0; i < values.length; i++) {
      final h = math.max(2.0, size.height * values[i] / most);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(i * step, size.height - h, step * 0.7, h),
          Radius.circular(square ? 0 : step * 0.2),
        ),
        // The hour not over yet stands out from the ones that are.
        Paint()
          ..color = colour.withValues(alpha: i == values.length - 1 ? 1 : 0.5),
      );
    }
  }

  @override
  bool shouldRepaint(_Bars old) =>
      old.values != values || old.colour != colour || old.square != square;
}

class _Line extends StatelessWidget {
  const _Line({
    required this.text,
    required this.theme,
    required this.size,
    this.indent = 0,
  });

  final String text;
  final DashboardTheme theme;
  final double size;
  final double indent;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(left: indent, bottom: size * 0.5),
    child: Text(
      text,
      style: TextStyle(
        color: theme.textSecondary,
        fontSize: math.max(11, size),
        height: 1.35,
      ),
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row({
    required this.site,
    required this.name,
    required this.height,
    required this.wide,
    required this.theme,
    required this.colours,
    required this.certBad,
    required this.onTap,
  });

  final TtpSite site;
  final String name;
  final double height;
  final bool wide;
  final DashboardTheme theme;
  final StatusColours colours;
  final bool certBad;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = site;
    final font = height * 0.42;
    final slow = (s.ms ?? 0) > _slowMs;
    final colour = switch (s.state) {
      SiteState.down => colours.bad,
      SiteState.off ||
      SiteState.checking ||
      SiteState.unknown => theme.textSecondary,
      SiteState.up => certBad || slow ? colours.warn : colours.good,
    };
    final String right = switch (s.state) {
      SiteState.off => tr('widget.ttp_sites.off', 'off'),
      SiteState.checking => tr('widget.ttp_sites.checking', 'checking…'),
      SiteState.unknown => tr('widget.ttp_sites.unknown', 'not checked'),
      SiteState.down => switch (s.problem) {
        SiteProblem.tunnel => tr('widget.ttp_sites.tunnelDown', 'tunnel down'),
        SiteProblem.certificate => tr(
          'widget.ttp_sites.badCert',
          'bad certificate',
        ),
        SiteProblem.error when s.http != null => tr(
          'widget.ttp_sites.errorCode',
          'error {code}',
          {'code': s.http},
        ),
        _ => tr('widget.ttp_sites.noReply', 'no reply'),
      },
      SiteState.up when certBad => tr(
        'widget.ttp_sites.certSoon',
        'cert: {n} days',
        {'n': s.certDays ?? 0},
      ),
      SiteState.up when s.redirect => tr(
        'widget.ttp_sites.redirects',
        'redirects',
      ),
      SiteState.up => s.ms == null ? '' : '${s.ms} ms',
    };
    final trouble = s.state == SiteState.down || certBad || slow;
    final visits = s.traffic?.day;
    TextStyle style(Color c, double size) => TextStyle(
      color: c,
      fontSize: size,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        height: height,
        child: Row(
          children: [
            Container(
              width: font * 0.55,
              height: font * 0.55,
              decoration: BoxDecoration(
                color: colour,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: colour.withValues(alpha: 0.6),
                    blurRadius: font * 0.5,
                  ),
                ],
              ),
            ),
            SizedBox(width: font * 0.6),
            Expanded(
              flex: 5,
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style(
                  s.state == SiteState.off
                      ? theme.textSecondary
                      : theme.textPrimary,
                  font,
                ),
              ),
            ),
            if (wide)
              Expanded(
                flex: 2,
                child: shrinkInRow(
                  Text(
                    visits == null
                        ? ''
                        : tr('widget.ttp_sites.perDay', '{n}/day', {
                            'n': _count(visits),
                          }),
                    style: style(theme.textSecondary, font * 0.82),
                  ),
                  right: true,
                ),
              ),
            Expanded(
              flex: 4,
              child: Padding(
                padding: EdgeInsets.only(left: font * 0.5),
                child: shrinkInRow(
                  Text(
                    right,
                    style: style(
                      trouble ? colour : theme.textSecondary,
                      font * 0.82,
                    ),
                  ),
                  right: true,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

final ttpSitesWidgetType = DashboardWidgetType(
  type: 'ttp_sites',
  category: WidgetCategory.homeLab,
  name: 'ttp sites',
  description:
      'How the sites behind your ttp reverse proxy are doing: which are up, '
      'how fast they answer, requests and errors, the tunnel, and '
      'certificates about to run out. Tap a site for more.',
  glyph: '🚇',
  defaultWidth: 4,
  defaultHeight: 4,
  minWidth: 2,
  minHeight: 1,
  fitsItself: true,
  options: const [
    WidgetOption(
      key: 'code',
      label: 'Connection code',
      kind: OptionKind.secret,
      help:
          'Turn on the status feed in ttp’s config, then run “ttp status '
          'code” on that machine and paste what it prints. The code only '
          'lets the panel read the status.',
    ),
    WidgetOption(
      key: 'names',
      label: 'Show each site by',
      kind: OptionKind.choice,
      defaultValue: 'name',
      choices: {'name': 'Its name in ttp', 'host': 'Its address'},
    ),
    WidgetOption(
      key: 'summary',
      label: 'Totals above the list',
      kind: OptionKind.boolean,
      defaultValue: true,
      help: 'Requests and errors, the tunnel and the next certificate to end.',
    ),
    WidgetOption(
      key: 'onlyProblems',
      label: 'List only sites with a problem',
      kind: OptionKind.boolean,
      defaultValue: false,
    ),
    WidgetOption(
      key: 'everySeconds',
      label: 'Read every',
      kind: OptionKind.choice,
      defaultValue: '30',
      choices: {'15': '15 seconds', '30': '30 seconds', '60': 'Minute'},
    ),
  ],
  preview: const [
    PreviewLine('Sites · 1 down', scale: 0.11, muted: true),
    PreviewLine('wiki · 18 ms', scale: 0.13),
    PreviewLine('photos · 42 ms', scale: 0.13),
    PreviewLine('shop · no reply', scale: 0.13),
    PreviewLine('1,284 requests in a day', scale: 0.09, muted: true),
  ],
  build: (context, w) => TtpSitesWidget(w: w),
);

/// What this add-on brings: the panel registers each of these.
final widgetTypes = <DashboardWidgetType>[ttpSitesWidgetType];
