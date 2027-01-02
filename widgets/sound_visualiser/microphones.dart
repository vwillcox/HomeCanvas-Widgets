import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'sound_analyser.dart';

/// A microphone that is open: its sound, and how to close it.
class OpenMicrophone {
  OpenMicrophone({required this.bytes, required this.close});

  /// 16-bit little-endian at [SoundAnalyser.sampleRate], left and right by
  /// turns. A microphone with one ear gives the same on both.
  final Stream<List<int>> bytes;
  final Future<void> Function() close;
}

/// What the microphones are got from: PipeWire on the panel, and something
/// made up in a test.
abstract class MicrophoneSource {
  const MicrophoneSource();

  /// The microphones [choice] comes to, as PipeWire's names for them. A null
  /// is its default one, whichever that is.
  Future<List<String?>> find(String choice);

  Future<OpenMicrophone> open(String? name);
}

/// Why there is nothing to see.
enum MicrophoneProblem { none, noTools, notFound }

/// PipeWire's microphones, through its own command-line tools, as voice
/// control hears them. Any number of programs can hear one at once, so this
/// takes nothing from "hey canvas".
class PipeWireMicrophones extends MicrophoneSource {
  const PipeWireMicrophones();

  @override
  Future<List<String?>> find(String choice) async {
    if (choice.isEmpty) return [null];
    final dump = await Process.run('pw-dump', const [], stdoutEncoding: utf8);
    return choose('${dump.stdout}', choice);
  }

  /// Which microphones in what `pw-dump` said are meant by [choice]: `*` for
  /// every one, or part of a name.
  ///
  /// Every one leaves out Bluetooth's: opening the microphone of a phone or a
  /// speaker on Bluetooth switches it to its telephone-call mode, and the
  /// music it is playing turns to mud. Naming one is asking for it.
  @visibleForTesting
  static List<String?> choose(String dump, String choice) {
    final Object? all;
    try {
      all = jsonDecode(dump);
    } on FormatException {
      return const [];
    }
    final wanted = choice.toLowerCase().trim();
    final found = <String>{};
    for (final o in all is List ? all : const []) {
      final info = o is Map ? o['info'] : null;
      final props = info is Map ? info['props'] : null;
      if (props is! Map) continue;
      final kind = '${props['media.class']}';
      final name = '${props['node.name'] ?? ''}';
      if (name.isEmpty || !kind.startsWith('Audio/Source')) continue;
      if (wanted == '*') {
        if (kind == 'Audio/Source' && !name.startsWith('bluez')) {
          found.add(name);
        }
      } else if ('$name ${props['node.description']} ${props['node.nick']}'
          .toLowerCase()
          .contains(wanted)) {
        found.add(name);
      }
    }
    return found.toList();
  }

  @override
  Future<OpenMicrophone> open(String? name) async {
    final command = [
      'pw-record',
      // Bare samples: without it PipeWire 1.6 puts a header on them and
      // writes them the other way round.
      '--raw',
      '--channels=2',
      '--rate=${SoundAnalyser.sampleRate}',
      '--format=s16',
      '--latency=20ms',
      if (name != null) '--target=$name',
      '-',
    ];
    Process process;
    try {
      // Without stdbuf the sound comes four kilobytes at a time, and the
      // picture moves in jerks. It becomes pw-record rather than starting
      // it, so stopping it stops the microphone.
      process = await Process.start('stdbuf', ['-o0', ...command]);
    } on ProcessException {
      process = await Process.start(command.first, command.sublist(1));
    }
    // Read, so that a talkative one never fills its pipe and stops.
    unawaited(process.stderr.drain<void>().catchError((_) {}));
    // A microphone opens with a click, often as loud as it goes.
    var skip = SoundAnalyser.sampleRate * 4 * 3 ~/ 10;
    return OpenMicrophone(
      bytes: process.stdout.map((chunk) {
        if (skip == 0) return chunk;
        final drop = skip < chunk.length ? skip : chunk.length;
        skip -= drop;
        return chunk.sublist(drop);
      }),
      close: () async {
        process.kill();
        await process.exitCode;
      },
    );
  }
}

/// The sound in the room, for as many pictures as are on screen.
///
/// The microphones are open only while something is [attach]ed — which a
/// picture is only while it can be seen. What they hear becomes a few dozen
/// numbers and is gone: nothing is recorded, kept or sent.
class RoomSound extends ChangeNotifier {
  RoomSound(
    this.choice, {
    this.keen = 0,
    this.source = const PipeWireMicrophones(),
    this.linger = const Duration(seconds: 2),
  });

  static final Map<(String, double), RoomSound> _all = {};

  /// The one for [choice]: every tile that hears the same microphones shares
  /// them.
  static RoomSound of(String choice, {double keen = 0}) =>
      _all.putIfAbsent((choice, keen), () => RoomSound(choice, keen: keen));

  /// Empty for the default microphone, `*` for every one, or part of a name.
  final String choice;

  /// See [SoundAnalyser.keen].
  final double keen;
  final MicrophoneSource source;

  /// How long the microphones stay open after the last picture goes, so that
  /// going from a tile to the whole screen doesn't close and open them.
  final Duration linger;

  final Sound _sound = Sound();
  final Map<String?, SoundAnalyser> _analysers = {};
  final List<OpenMicrophone> _open = [];
  final List<StreamSubscription<List<int>>> _subs = [];
  final Set<SoundAnalyser> _live = {};
  Timer? _leaving, _retry, _watch;
  int _viewers = 0, _turn = 0, _failures = 0;
  bool _heard = false, _wasQuiet = true;
  MicrophoneProblem _problem = MicrophoneProblem.none;

  MicrophoneProblem get problem => _problem;

  /// Whether a microphone is open.
  bool get listening => _subs.isNotEmpty;

  /// The sound just now, every microphone taken together.
  Sound read() {
    combine([for (final a in _live) a.sound], _sound);
    return _sound;
  }

  void attach() {
    _viewers++;
    _leaving?.cancel();
    _leaving = null;
    if (_viewers == 1 && _subs.isEmpty && _retry == null) {
      unawaited(_start());
    }
  }

  void detach() {
    if (_viewers == 0 || --_viewers > 0) return;
    _leaving?.cancel();
    _leaving = Timer(linger, () {
      _leaving = null;
      unawaited(_stop());
    });
  }

  Future<void> _start() async {
    final turn = ++_turn;
    bool stale() => turn != _turn;
    try {
      final names = await source.find(choice);
      if (stale()) return;
      if (names.isEmpty) return _again(MicrophoneProblem.notFound);
      for (final name in names) {
        final mic = await source.open(name);
        if (stale()) {
          await mic.close();
          return;
        }
        // Kept from last time, as it knows how loud the room is.
        final analyser = _analysers.putIfAbsent(
          name,
          () => SoundAnalyser(keen: keen),
        );
        _live.add(analyser);
        _open.add(mic);
        final odd = BytesBuilder();
        late final StreamSubscription<List<int>> sub;
        sub = mic.bytes.listen(
          (chunk) => _take(analyser, odd, chunk),
          onError: (Object _) {},
          onDone: () => _ended(analyser, mic, sub),
        );
        _subs.add(sub);
      }
      // No sound coming is a microphone that has stopped, not one that is
      // hearing what it last heard for ever.
      _watch = Timer.periodic(const Duration(milliseconds: 150), (_) {
        if (!_heard && !read().quiet) {
          for (final a in _live) {
            a.fade();
            a.fade();
          }
        }
        _heard = false;
      });
      notifyListeners();
    } on ProcessException {
      if (stale()) return;
      await _stop();
      _say(MicrophoneProblem.noTools);
    } catch (_) {
      if (!stale()) _again(MicrophoneProblem.notFound);
    }
  }

  void _take(SoundAnalyser analyser, BytesBuilder odd, List<int> chunk) {
    _heard = true;
    _failures = 0;
    if (_problem != MicrophoneProblem.none) _say(MicrophoneProblem.none);
    odd.add(chunk);
    // Left and right are four bytes, and a chunk may end among them.
    final all = odd.takeBytes();
    final whole = all.length & ~3;
    if (whole < all.length) odd.add(all.sublist(whole));
    final count = whole ~/ 2;
    final data = ByteData.sublistView(all);
    final samples = Int16List(count);
    for (var i = 0; i < count; i++) {
      samples[i] = data.getInt16(i * 2, Endian.little);
    }
    if (!analyser.add(samples)) return;
    final quiet = analyser.sound.quiet;
    // Only the first sound after a silence is news: the pictures have
    // stopped moving by then, and read for themselves while they move.
    if (!quiet && _wasQuiet) notifyListeners();
    _wasQuiet = quiet;
  }

  /// One microphone has gone: unplugged, or PipeWire started again. All are
  /// looked for afresh once the last has, and until then the rest do.
  void _ended(
    SoundAnalyser analyser,
    OpenMicrophone mic,
    StreamSubscription<List<int>> sub,
  ) {
    if (!_open.remove(mic)) return;
    _subs.remove(sub);
    _live.remove(analyser);
    unawaited(mic.close());
    if (_subs.isEmpty) _again(MicrophoneProblem.notFound);
  }

  void _again(MicrophoneProblem why) {
    unawaited(_stop());
    // One that only blinked is not worth a word.
    if (++_failures > 1) _say(why);
    if (_viewers == 0) return;
    final wait = Duration(seconds: _failures < 5 ? 1 << _failures : 30);
    _retry = Timer(wait, () {
      _retry = null;
      if (_viewers > 0) unawaited(_start());
    });
  }

  void _say(MicrophoneProblem problem) {
    if (problem == _problem) return;
    _problem = problem;
    notifyListeners();
  }

  Future<void> _stop() async {
    _turn++;
    _retry?.cancel();
    _retry = null;
    _watch?.cancel();
    _watch = null;
    final subs = [..._subs], open = [..._open];
    _subs.clear();
    _open.clear();
    _live.clear();
    _wasQuiet = true;
    for (final s in subs) {
      unawaited(s.cancel());
    }
    for (final m in open) {
      await m.close();
    }
  }

  @override
  void dispose() {
    _viewers = 0;
    _leaving?.cancel();
    unawaited(_stop());
    super.dispose();
  }
}
