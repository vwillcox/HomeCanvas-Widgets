import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import 'package:home_canvas/services/http_client.dart';

/// What `ttp status code` prints: where the feed is, the fingerprint of its
/// certificate, and the token that opens it.
class TtpCode {
  const TtpCode(this.base, this.pin, this.token);

  final Uri base;
  final String pin;
  final String token;

  static final _shape = RegExp(
    r'^ttp-status:([0-9.]+|\[[0-9a-fA-F:.]+\]):(\d{1,5})/([0-9a-f]{64})/([0-9a-f]{32,128})$',
  );

  /// Null for anything that isn't a code, or that points outside the house.
  static TtpCode? parse(String raw) {
    final m = _shape.firstMatch(raw.replaceAll(RegExp(r'\s'), ''));
    if (m == null) return null;
    final host = m[1]!.replaceAll(RegExp(r'[\[\]]'), '');
    final port = int.parse(m[2]!);
    final address = InternetAddress.tryParse(host);
    if (address == null || port < 1 || port > 65535) return null;
    if (!_private(address)) return null;
    return TtpCode(Uri(scheme: 'https', host: host, port: port), m[3]!, m[4]!);
  }

  static bool _private(InternetAddress a) {
    final b = a.rawAddress;
    if (a.isLoopback) return true;
    if (a.type == InternetAddressType.IPv6) return b[0] & 0xfe == 0xfc;
    return b[0] == 10 ||
        (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
        (b[0] == 192 && b[1] == 168);
  }

  @override
  bool operator ==(Object other) =>
      other is TtpCode &&
      other.base == base &&
      other.pin == pin &&
      other.token == token;

  @override
  int get hashCode => Object.hash(base, pin, token);
}

enum SiteState { up, down, off, checking, unknown }

enum SiteProblem { app, error, tunnel, certificate }

/// Requests to one site.
class SiteTraffic {
  const SiteTraffic({
    this.hour = 0,
    this.day = 0,
    this.errorsDay = 0,
    this.last,
  });

  final int hour;
  final int day;
  final int errorsDay;
  final DateTime? last;
}

class TtpSite {
  const TtpSite({
    required this.name,
    this.host = '',
    this.connector = 'hub',
    this.access = false,
    this.redirect = false,
    this.state = SiteState.up,
    this.problem,
    this.http,
    this.ms,
    this.since,
    this.certState,
    this.certDays,
    this.traffic,
  });

  final String name;
  final String host;
  final String connector;
  final bool access;
  final bool redirect;
  final SiteState state;
  final SiteProblem? problem;
  final int? http;
  final int? ms;
  final DateTime? since;
  final String? certState;
  final int? certDays;

  /// Null for a site on another machine, whose visitors ttp never sees.
  final SiteTraffic? traffic;
}

class TtpStatus {
  const TtpStatus({
    required this.time,
    required this.since,
    this.tunnel = 'ok',
    this.connections = 0,
    this.hourly = const [],
    this.sites = const [],
  });

  final DateTime time;

  /// When ttp started, and began counting requests.
  final DateTime since;
  final String tunnel;
  final int connections;

  /// Requests in each of the last 24 hours, oldest first.
  final List<int> hourly;
  final List<TtpSite> sites;

  Iterable<TtpSite> get watched => sites.where((s) => s.state != SiteState.off);
  int get down => sites.where((s) => s.state == SiteState.down).length;
  int get requests => sites.fold(0, (n, s) => n + (s.traffic?.day ?? 0));
  int get errors => sites.fold(0, (n, s) => n + (s.traffic?.errorsDay ?? 0));

  /// The fewest days left on any certificate in use.
  int? get soonestCert => watched
      .map((s) => s.certDays)
      .whereType<int>()
      .fold<int?>(null, (a, b) => a == null || b < a ? b : a);

  /// Reads the feed; throws [FormatException] for anything else. A field that
  /// is missing or of the wrong kind is taken as not known.
  static TtpStatus parse(String body) {
    final Object? json;
    try {
      json = jsonDecode(body);
    } on FormatException {
      throw const FormatException('not JSON');
    }
    if (json is! Map || json['sites'] is! List) {
      throw const FormatException('not a ttp status');
    }
    if (json['version'] != 1) throw const TtpVersionException();
    return TtpStatus(
      time: _time(json['time']) ?? DateTime.now(),
      since: _time(json['since']) ?? DateTime.now(),
      tunnel: _text(json['tunnel']),
      connections: _int(json['connections']) ?? 0,
      hourly: [
        if (json['hourly'] case final List hours)
          for (final h in hours.take(24)) _int(h) ?? 0,
      ],
      sites: [
        for (final s in json['sites'] as List)
          if (s is Map && _text(s['name']).isNotEmpty) _site(s),
      ],
    );
  }

  static TtpSite _site(Map s) {
    final cert = s['cert'];
    final traffic = s['traffic'];
    return TtpSite(
      name: _text(s['name']),
      host: _text(s['host']),
      connector: _text(s['connector']),
      access: s['access'] == true,
      redirect: s['redirect'] == true,
      state: SiteState.values.asNameMap()[s['state']] ?? SiteState.checking,
      problem: SiteProblem.values.asNameMap()[s['problem']],
      http: _int(s['http']),
      ms: _int(s['ms']),
      since: _time(s['since']),
      certState: cert is Map ? _text(cert['state']) : null,
      certDays: cert is Map ? _int(cert['days']) : null,
      traffic: traffic is Map
          ? SiteTraffic(
              hour: _int(traffic['hour']) ?? 0,
              day: _int(traffic['day']) ?? 0,
              errorsDay: _int(traffic['errors_day']) ?? 0,
              last: _time(traffic['last']),
            )
          : null,
    );
  }

  static String _text(Object? v) => v is String ? v : '';
  static int? _int(Object? v) => v is num && v.isFinite ? v.toInt() : null;
  static DateTime? _time(Object? v) {
    final s = _int(v);
    return s == null || s < 0 || s > 99999999999
        ? null
        : DateTime.fromMillisecondsSinceEpoch(s * 1000);
  }
}

/// A feed newer than this widget knows how to read.
class TtpVersionException implements Exception {
  const TtpVersionException();
}

/// The code's token was refused: a newer one has been made.
class TtpTokenException implements Exception {
  const TtpTokenException();
}

/// Whatever answered isn't the ttp the code was made on.
class TtpIdentityException implements Exception {
  const TtpIdentityException();
}

/// Reads the feed, over a connection that trusts one certificate only: the
/// one whose fingerprint is in the code. It is checked in the handshake,
/// before the token is sent.
class TtpClient {
  TtpClient(this.code)
    : _dio = httpClient(
        connect: const Duration(seconds: 5),
        receive: const Duration(seconds: 5),
        responseType: ResponseType.plain,
        followRedirects: false,
        validateStatus: (_) => true,
      ) {
    _dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () =>
          HttpClient(context: SecurityContext(withTrustedRoots: false))
            ..badCertificateCallback = (cert, host, port) =>
                host == code.base.host &&
                port == code.base.port &&
                sha256.convert(cert.der).toString() == code.pin,
    );
  }

  final TtpCode code;
  final Dio _dio;

  Future<TtpStatus> fetch() async {
    final Response<String> r;
    try {
      r = await _dio
          .getUri<String>(
            code.base.replace(path: '/v1/status'),
            options: Options(
              headers: {'Authorization': 'Bearer ${code.token}'},
            ),
          )
          .timeout(const Duration(seconds: 12));
    } on DioException catch (e) {
      if (e.type == DioExceptionType.badCertificate ||
          e.error is TlsException) {
        throw const TtpIdentityException();
      }
      rethrow;
    }
    if (r.statusCode == 401) throw const TtpTokenException();
    if (r.statusCode != 200) throw HttpException('HTTP ${r.statusCode}');
    return TtpStatus.parse(r.data ?? '');
  }

  void close() => _dio.close(force: true);
}
