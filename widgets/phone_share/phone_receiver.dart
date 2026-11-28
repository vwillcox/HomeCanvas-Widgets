import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'package:home_canvas/services/config_service.dart';
import 'package:home_canvas/services/panel_link.dart';
import 'package:home_canvas/services/parcel_carriers.dart';
import 'package:home_canvas/services/sealed_share.dart';
import 'package:home_canvas/services/sealed_stream.dart';
import 'package:home_canvas/services/share_inbox_service.dart';

/// Takes in what a paired phone shares — `GET /pubkey` for the key to seal
/// it to, `POST /share` with it — and hands it to the panel's cards.
///
/// There is no relay: the phone talks to the panel itself, through its
/// [PanelLink], which knows which paired phone each request is from.
class PhoneReceiver {
  PhoneReceiver(this.config, this.cards, {ShareKeys? keys, this.folder})
    : keys = keys ?? ShareKeys();

  final ConfigService config;

  /// Where what arrives comes up.
  final ShareInboxService cards;

  /// The panel's end-to-end encryption identity. Rotated on a schedule; see
  /// [ShareKeys] for why per-message keys matter more than the schedule does.
  final ShareKeys keys;
  bool _keysReady = false;

  /// Where a photo or video is kept until it has been seen; null for the
  /// panel's own place for them.
  final Directory? folder;

  /// Answers the phones' requests on [link].
  void register(PanelLink link) => link
    ..route('GET', '/pubkey', publicKey)
    ..route('POST', '/share', share);

  /// Loads the key; until it is, a phone is told to try later.
  Future<void> load() async {
    await keys.load();
    _keysReady = true;
  }

  /// Content type a sealed body arrives as. The real type is inside, where
  /// the network cannot see it.
  static const String sealedMime = 'application/vnd.kiosk.sealed';

  /// The most a link or a piece of text may run to: a phone's share of
  /// either is a few hundred bytes.
  static const maxJsonBytes = 1024 * 1024;

  /// The most a shared file may run to — a long video from a phone — so
  /// that a sender, or a stolen token, cannot fill the card.
  static const maxFileBytes = 2 * 1024 * 1024 * 1024;

  /// The key to seal a share to. Every sender is a paired device holding a
  /// token, so it is handed out to them rather than to the world — it is not
  /// secret, but there is no reason to answer strangers either.
  Future<void> publicKey(HttpRequest request, String sender) async {
    // Something else may have opened the port while the keys load.
    if (!_keysReady) {
      request.response.statusCode = HttpStatus.serviceUnavailable;
      await request.response.close();
      return;
    }
    await keys.maybeRotate();
    request.response
      ..headers.contentType = ContentType.json
      ..write(
        jsonEncode({
          'v': SealedShare.version,
          'kid': keys.currentKeyId,
          'key': base64Encode(await keys.currentPublicKey()),
          'rotatedAt': keys.rotatedAt?.toIso8601String(),
          'rotateEveryHours': keys.rotateEvery.inHours,
        }),
      );
    await request.response.close();
  }

  /// Something shared, from [sender].
  Future<void> share(HttpRequest request, String sender) async {
    try {
      final contentType = request.headers.contentType;
      final sealed = contentType?.mimeType == sealedMime;

      if (!sealed && config.config.shareInbox.requireEncryption) {
        // Refusing rather than quietly accepting: a setting that says
        // everything must be encrypted is worth nothing if a sender can opt
        // out by omitting a header.
        debugPrint('Phone sharing: refused an unencrypted share from $sender');
        request.response.statusCode = HttpStatus.preconditionFailed;
        request.response.write(
          'This kiosk accepts encrypted shares only. Update the app.',
        );
        await request.response.close();
        return;
      }

      if (!sealed) {
        // Said plainly, and only reachable when enforcement is off. Without
        // it a plaintext share and an encrypted one both look like silence in
        // the log, so there is no way to tell by reading it which you got.
        debugPrint('Phone sharing: accepted a PLAINTEXT share from $sender');
      }

      if (sealed) {
        await _handleSealed(request, sender);
      } else if (contentType?.mimeType == 'application/json') {
        await _handleJson(request, await _drain(request), sender);
      } else if (contentType != null) {
        await _handleFile(request, request, sender, contentType.mimeType);
      } else {
        request.response.statusCode = HttpStatus.badRequest;
        await request.response.close();
        return;
      }
    } on _TooLarge {
      debugPrint('Phone sharing: refused an oversized share from $sender');
      request.response.statusCode = HttpStatus.requestEntityTooLarge;
      await request.response.close();
    } on SealedAuthException catch (e) {
      debugPrint('Phone sharing: rejected a sealed share from $sender: $e');
      request.response.statusCode = HttpStatus.unauthorized;
      request.response.write(e.message);
      await request.response.close();
    } on SealedFormatException catch (e) {
      debugPrint('Phone sharing: malformed sealed share from $sender: $e');
      request.response.statusCode = HttpStatus.badRequest;
      request.response.write(e.message);
      await request.response.close();
    } catch (e) {
      debugPrint('Phone sharing: request error: $e');
      request.response.statusCode = HttpStatus.internalServerError;
      await request.response.close();
    }
  }

  /// Opens a sealed body and hands the plaintext to the ordinary handlers.
  ///
  /// The decryption streams, so a video is written to disk a chunk at a time
  /// rather than being assembled in memory first.
  Future<void> _handleSealed(HttpRequest request, String sender) async {
    if (!_keysReady) {
      request.response.statusCode = HttpStatus.serviceUnavailable;
      await request.response.close();
      return;
    }

    final header = Completer<SealedHeader>();
    // Plain StreamController, not broadcast: it holds what arrives until a
    // listener attaches, which is what lets the route be chosen from the
    // header — known only once the first bytes have been decrypted — without
    // losing the bytes that followed it.
    final plaintext = StreamController<List<int>>();

    final reader = SealedReader(keyFor: keys.keyPairFor);
    reader
        .open(
          request,
          onHeader: (h) {
            if (!header.isCompleted) header.complete(h);
          },
        )
        .listen(
          plaintext.add,
          onError: (Object e, StackTrace st) {
            if (!header.isCompleted) header.completeError(e, st);
            if (!plaintext.isClosed) plaintext.addError(e, st);
            unawaited(plaintext.close());
          },
          onDone: () {
            if (!header.isCompleted) {
              header.completeError(
                const SealedFormatException('the message carried no header'),
              );
            }
            if (!plaintext.isClosed) plaintext.close();
          },
          cancelOnError: true,
        );

    final open = await header.future;
    // Naming the key it was sealed to, so rotation can be watched working:
    // the id here changes when the panel rotates, and a share sealed to the
    // previous key still opens for one further period.
    debugPrint(
      'Phone sharing: opened a SEALED share from $sender '
      '(key ${open.kid}, ${open.mime})',
    );

    if (open.mime == 'application/json') {
      await _handleJson(request, await _drain(plaintext.stream), sender);
      return;
    }
    await _handleFile(request, plaintext.stream, sender, open.mime);
  }

  Future<void> _handleJson(
    HttpRequest request,
    List<int> bytes,
    String sender,
  ) async {
    final body = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    final kindStr = body['type'] as String?;
    final content = (body['content'] as String? ?? '').trim();
    if (!const {'link', 'text', 'parcel'}.contains(kindStr) ||
        content.isEmpty) {
      request.response.statusCode = HttpStatus.badRequest;
      await request.response.close();
      return;
    }
    // A tracking link or number goes on the Parcels tile, whether it was
    // sent as one or shared from a carrier's email like any other link.
    final parcel = ParcelRef.find(content, explicit: kindStr == 'parcel');
    if (kindStr == 'parcel' && parcel == null) {
      request.response
        ..statusCode = HttpStatus.badRequest
        ..write('That is not a tracking number or a tracking link.');
      await request.response.close();
      return;
    }
    final label = body['label'] is String
        ? (body['label'] as String).trim()
        : '';
    cards.add(
      SharedItem(
        type: parcel != null
            ? ShareType.parcel
            : kindStr == 'link'
            ? ShareType.link
            : ShareType.text,
        sender: sender,
        content: content,
        // Kept to a line, as the Parcels list keeps it.
        title: parcel == null || label.isEmpty
            ? null
            : label.length > 60
            ? label.substring(0, 60)
            : label,
        parcel: parcel,
      ),
    );
    await _respondOk(request);
  }

  Future<void> _handleFile(
    HttpRequest request,
    Stream<List<int>> body,
    String sender,
    String mime,
  ) async {
    final type = _typeForMime(mime);
    if (type == null) {
      request.response.statusCode = HttpStatus.unsupportedMediaType;
      await request.response.close();
      return;
    }
    final into = folder ?? ShareInboxService.sharedDir;
    await into.create(recursive: true);
    final path = p.join(
      into.path,
      '${DateTime.now().microsecondsSinceEpoch}${_extForMime(mime)}',
    );
    final sink = File(path).openWrite();
    try {
      // A sealed stream raises at the end if it was cut short, so reaching
      // the end of this without error is what proves the file whole.
      await sink.addStream(_capped(body, maxFileBytes));
      await sink.close();
    } catch (e) {
      await sink.close();
      // A half-written file from a message that failed its check is rubbish;
      // leaving it would put a truncated video in the queue.
      try {
        await File(path).delete();
      } catch (_) {}
      rethrow;
    }
    cards.add(SharedItem(type: type, sender: sender, localPath: path));
    await _respondOk(request);
  }

  Future<void> _respondOk(HttpRequest request) async {
    request.response.statusCode = HttpStatus.ok;
    request.response.headers.contentType = ContentType.json;
    request.response.write('{"ok":true}');
    await request.response.close();
  }

  Future<List<int>> _drain(Stream<List<int>> stream) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in _capped(stream, maxJsonBytes)) {
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  /// [stream] as it is, until it has sent more than [max] bytes: then it
  /// ends with [_TooLarge].
  static Stream<List<int>> _capped(Stream<List<int>> stream, int max) async* {
    var total = 0;
    await for (final chunk in stream) {
      total += chunk.length;
      if (total > max) throw const _TooLarge();
      yield chunk;
    }
  }

  ShareType? _typeForMime(String mime) {
    if (mime == 'image/gif') return ShareType.gif;
    if (mime.startsWith('image/')) return ShareType.image;
    if (mime.startsWith('video/')) return ShareType.video;
    return null;
  }

  String _extForMime(String mime) => switch (mime) {
    'image/gif' => '.gif',
    'image/png' => '.png',
    'image/webp' => '.webp',
    'video/mp4' => '.mp4',
    'video/quicktime' => '.mov',
    'video/webm' => '.webm',
    _ => mime.startsWith('image/') ? '.jpg' : '.bin',
  };
}

/// A share bigger than the inbox takes.
class _TooLarge implements Exception {
  const _TooLarge();
}
