import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Why a file can't be installed as it is.
enum ApkProblem {
  /// Not an APK at all.
  notApk,

  /// A bundle of several (.xapk, .apkm, .apks), or one part of an app that
  /// comes in parts.
  inParts,
}

class ApkException implements Exception {
  const ApkException(this.problem);
  final ApkProblem problem;
  @override
  String toString() => 'ApkException: ${problem.name}';
}

/// What an APK says it is, read before Android is given it: Waydroid does
/// not say why an app was refused, or that it was.
class ApkInfo {
  const ApkInfo({
    required this.package,
    required this.version,
    required this.minSdk,
    required this.abis,
  });

  final String package;
  final String version;

  /// The oldest Android it runs on, as an API level, or 0 when it says none.
  final int minSdk;

  /// The processors it has code for ("arm64-v8a"); empty when it runs on any.
  final Set<String> abis;

  static const _manifest = 'AndroidManifest.xml';
  static const _maxDirectory = 64 << 20;
  static const _maxManifest = 8 << 20;

  static Future<ApkInfo> read(File file) async {
    final f = await file.open();
    try {
      return await _read(f);
    } on ApkException {
      rethrow;
    } catch (_) {
      // Cut short, or made to look like one: a number in it led nowhere.
      throw const ApkException(ApkProblem.notApk);
    } finally {
      await f.close();
    }
  }

  static Future<Uint8List> _at(RandomAccessFile f, int from, int length) async {
    await f.setPosition(from);
    final bytes = await f.read(length);
    if (bytes.length != length) throw const ApkException(ApkProblem.notApk);
    return bytes;
  }

  static Future<ApkInfo> _read(RandomAccessFile f) async {
    final length = await f.length();
    // A ZIP file: its contents are listed at the end, before a comment of
    // up to 64 KB.
    final tailLength = length < 65557 ? length : 65557;
    final tail = await _at(f, length - tailLength, tailLength);
    final t = ByteData.sublistView(tail);
    var end = tail.length - 22;
    while (end >= 0 && t.getUint32(end, Endian.little) != 0x06054b50) {
      end--;
    }
    if (end < 0) throw const ApkException(ApkProblem.notApk);
    final size = t.getUint32(end + 12, Endian.little);
    final from = t.getUint32(end + 16, Endian.little);
    if (size > _maxDirectory) throw const ApkException(ApkProblem.notApk);
    final directory = await _at(f, from, size);
    final d = ByteData.sublistView(directory);

    final abis = <String>{};
    (int method, int packed, int offset)? manifest;
    var apks = false;
    for (var at = 0; at + 46 <= directory.length;) {
      if (d.getUint32(at, Endian.little) != 0x02014b50) break;
      final nameLength = d.getUint16(at + 28, Endian.little);
      final name = utf8.decode(
        Uint8List.sublistView(directory, at + 46, at + 46 + nameLength),
        allowMalformed: true,
      );
      if (name == _manifest) {
        manifest = (
          d.getUint16(at + 10, Endian.little),
          d.getUint32(at + 20, Endian.little),
          d.getUint32(at + 42, Endian.little),
        );
      } else if (name.startsWith('lib/') && name.endsWith('.so')) {
        abis.add(name.split('/')[1]);
      } else if (name.endsWith('.apk') && !name.startsWith('assets/')) {
        apks = true;
      }
      at +=
          46 +
          nameLength +
          d.getUint16(at + 30, Endian.little) +
          d.getUint16(at + 32, Endian.little);
    }
    if (manifest == null) {
      throw ApkException(apks ? ApkProblem.inParts : ApkProblem.notApk);
    }
    final (method, packed, offset) = manifest;
    if (packed > _maxManifest) throw const ApkException(ApkProblem.notApk);
    final local = ByteData.sublistView(await _at(f, offset, 30));
    final body = await _at(
      f,
      offset +
          30 +
          local.getUint16(26, Endian.little) +
          local.getUint16(28, Endian.little),
      packed,
    );
    return _describe(method == 0 ? body : _inflate(body), abis);
  }

  /// Unpacked a piece at a time, so a little that unpacks to a lot is
  /// stopped at the limit rather than filling the panel's memory.
  static Uint8List _inflate(Uint8List packed) {
    final out = BytesBuilder();
    final into = ZLibDecoder(raw: true)
        .startChunkedConversion(_Limited(out, _maxManifest));
    for (var i = 0; i < packed.length; i += 4096) {
      into.add(
        Uint8List.sublistView(
          packed,
          i,
          i + 4096 < packed.length ? i + 4096 : packed.length,
        ),
      );
    }
    into.close();
    return out.takeBytes();
  }

  /// Reads the manifest, which is XML in Android's own binary form: a pool
  /// of strings, then the elements, whose names and values point into it.
  static ApkInfo _describe(Uint8List bytes, Set<String> abis) {
    final d = ByteData.sublistView(bytes);
    int u16(int at) => d.getUint16(at, Endian.little);
    int u32(int at) => d.getUint32(at, Endian.little);
    if (u16(0) != 0x0003) throw const ApkException(ApkProblem.notApk);

    var strings = const <String>[];
    var ids = const <int>[];
    String? package;
    var version = '';
    var minSdk = 0;

    for (var at = u16(2); at + 8 <= bytes.length;) {
      final type = u16(at), size = u32(at + 4);
      if (size < 8) break;
      if (type == 0x0001) {
        strings = _strings(bytes, at);
      } else if (type == 0x0180) {
        ids = [for (var i = at + u16(at + 2); i < at + size; i += 4) u32(i)];
      } else if (type == 0x0102) {
        final element = strings[u32(at + 20)];
        final first = at + 16 + u16(at + 24);
        final each = u16(at + 26), count = u16(at + 28);
        for (var i = 0; i < count; i++) {
          final a = first + i * each;
          final name = u32(a + 4), kind = bytes[a + 15], value = u32(a + 16);
          final id = name < ids.length ? ids[name] : 0;
          final called = strings[name];
          final text = kind == 0x03 ? strings[value] : null;
          if (element == 'manifest') {
            if (called == 'package') package = text;
            if (id == 0x0101021c) version = text ?? '';
            // One part of an app, or one that is no use without the rest.
            if ((called == 'split' && (text ?? '').isNotEmpty) ||
                (id == 0x0101064e && (text ?? '').isNotEmpty) ||
                (id == 0x01010591 && value != 0)) {
              throw const ApkException(ApkProblem.inParts);
            }
          } else if (element == 'uses-sdk' &&
              id == 0x0101020c &&
              kind != 0x03) {
            minSdk = value;
          } else if (element == 'application' &&
              id == 0x01010591 &&
              value != 0) {
            throw const ApkException(ApkProblem.inParts);
          }
        }
      }
      at += size;
    }
    if (package == null || package.isEmpty) {
      throw const ApkException(ApkProblem.notApk);
    }
    return ApkInfo(
      package: package,
      version: version,
      minSdk: minSdk,
      abis: abis,
    );
  }

  static List<String> _strings(Uint8List bytes, int at) {
    final d = ByteData.sublistView(bytes);
    final count = d.getUint32(at + 8, Endian.little);
    final asUtf8 = d.getUint32(at + 16, Endian.little) & 0x100 != 0;
    final start = at + d.getUint32(at + 20, Endian.little);
    final offsets = at + d.getUint16(at + 2, Endian.little);
    if (count * 4 > bytes.length) throw const ApkException(ApkProblem.notApk);
    String one(int i) {
      var p = start + d.getUint32(offsets + i * 4, Endian.little);
      if (asUtf8) {
        // Its length in letters, which nothing here needs, then in bytes.
        p += bytes[p] & 0x80 != 0 ? 2 : 1;
        var n = bytes[p++];
        if (n & 0x80 != 0) n = (n & 0x7f) << 8 | bytes[p++];
        return utf8.decode(
          Uint8List.sublistView(bytes, p, p + n),
          allowMalformed: true,
        );
      }
      var n = d.getUint16(p, Endian.little);
      p += 2;
      if (n & 0x8000 != 0) {
        n = (n & 0x7fff) << 16 | d.getUint16(p, Endian.little);
        p += 2;
      }
      return String.fromCharCodes([
        for (var k = 0; k < n; k++) d.getUint16(p + k * 2, Endian.little),
      ]);
    }

    return [for (var i = 0; i < count; i++) one(i)];
  }
}

class _Limited implements Sink<List<int>> {
  _Limited(this.out, this.limit);
  final BytesBuilder out;
  final int limit;

  @override
  void add(List<int> data) {
    if (out.length + data.length > limit) {
      throw const ApkException(ApkProblem.notApk);
    }
    out.add(data);
  }

  @override
  void close() {}
}
