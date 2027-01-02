import 'dart:math' as math;
import 'dart:typed_data';

/// What the pictures are drawn from: the sound in the room, as numbers.
class Sound {
  /// How many bands the spectrum is in, bass first.
  static const int bandCount = 40;

  /// How many points the waveform is in.
  static const int wavePoints = 256;

  /// How loud each band is, 0–1.
  final Float64List bands = Float64List(bandCount);

  /// The shape of the sound just now, −1–1.
  final Float64List wave = Float64List(wavePoints);

  /// The same as [bands] without the gentle fall: a meter's needle has a
  /// weight of its own.
  final Float64List now = Float64List(bandCount);

  /// How loud it is altogether, and on each side, for a meter: 1 is the top
  /// of its dial, and a drum may go a little past.
  double loud = 0, left = 0, right = 0;

  /// Whether the two sides have ever differed: a stereo microphone.
  bool stereo = false;

  /// Whether it has heard anything but a steady hum in the last half minute.
  /// A speaker's own microphone may be no more than a socket that hums.
  bool hears = false;

  /// The whole of it, and its three parts, 0–1.
  double level = 0, bass = 0, mid = 0, treble = 0;

  /// 1 on a beat, falling to nothing in about a third of a second.
  double beat = 0;

  /// How many beats there have been, for a picture to notice a new one.
  int beats = 0;

  /// Whether there is nothing to draw.
  bool get quiet {
    if (beat > 0.02) return false;
    for (final b in bands) {
      if (b > 0.012) return false;
    }
    return true;
  }

  /// How loud it is [at] a place across the spectrum, 0–1, between bands.
  double sample(double at) {
    final x = at.clamp(0.0, 1.0) * (bandCount - 1);
    final i = x.floor();
    final j = math.min(i + 1, bandCount - 1);
    return bands[i] + (bands[j] - bands[i]) * (x - i);
  }

  /// Works out [level], [bass], [mid] and [treble] from [bands].
  void sumUp() {
    double mean(int from, int to) {
      var sum = 0.0;
      for (var i = from; i < to; i++) {
        sum += bands[i];
      }
      return sum / (to - from);
    }

    bass = mean(0, 10);
    mid = mean(10, 26);
    treble = mean(26, bandCount);
    level = mean(0, bandCount);
  }
}

/// Turns what one microphone hears into a [Sound].
///
/// The app has an analyser already, for the music on its way to the speaker.
/// A microphone is different: there is always something — a fan, the
/// microphone's own hiss — and music across a room is far quieter than music
/// on a wire. So this one learns how loud the room is in each band when
/// nothing is going on, and draws only what stands above that.
///
/// Arithmetic only: no microphone in here, so it can be tested with numbers.
class SoundAnalyser {
  SoundAnalyser({this.keen = 0}) {
    for (var i = 0; i < _size; i++) {
      _window[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / (_size - 1));
    }
    _fillEdges();
  }

  static const int sampleRate = 24000;

  /// Samples looked at each time: 43 ms of them.
  static const int _size = 1024;

  /// And how many are new each time, so a frame comes every 21 ms.
  static const int hop = 512;

  /// How much of a band is left a frame later: up at once, down gently.
  static const double release = 0.89;

  /// How readily it is moved: −1 for a loud room, 1 for a quiet one or a
  /// microphone that is far away.
  final double keen;

  /// How far above the room's own noise a sound has to be to count.
  double get marginDb => 8 - 2 * keen;

  /// The least there is between a band at nothing and one at the top. A fan
  /// hardly varies, and this keeps what it does vary small; music swings by
  /// more, even when it never stops long enough to hear the room behind it.
  double get leastRangeDb => 10 - 3 * keen;

  /// And the most.
  static const double mostRangeDb = 36;

  /// Nothing is ever taken as quieter than this, nor the top put below
  /// [lowestTopDb]: a microphone that is muted gives pure nothing, and the
  /// first rustle after it is not to fill the screen.
  static const double lowestDb = -90;
  double get lowestTopDb => -62 - 8 * keen;

  /// Music loses about this much an octave as it climbs.
  static const double tiltPerOctave = 3;

  final Sound sound = Sound();

  final _window = Float64List(_size);
  final _re = Float64List(_size);
  final _im = Float64List(_size);
  final _edges = Int32List(Sound.bandCount + 1);
  final _tilt = Float64List(Sound.bandCount);
  final _recent = Float64List(_size);
  int _fresh = 0;
  double _leftPower = 0, _rightPower = 0;

  /// For the meters: the whole sound's loudness, smoothed, the room's, and
  /// what the top of the dial stands for.
  double _wholeSmooth = lowestDb, _wholeRoom = lowestDb, _wholeTop = -45;
  double _average = 0;

  /// Each band's loudness smoothed, and the quietest that has been lately:
  /// the room.
  final _smooth = Float64List(Sound.bandCount);
  final _room = Float64List(Sound.bandCount);
  bool _listened = false;

  /// How far the whole sound strays from its own average, in decibels. A fan
  /// hardly does; music and talk do all the time.
  double _stray = 6;

  /// Frames since it began, and since it last heard something.
  int _frames = 0, _sinceHeard = 1 << 30;

  /// How surely this is music or talk rather than a fan, 0–1. A song with no
  /// gaps never lets the room behind it be heard, and its own quietest
  /// moment is taken for the room; the surer this is, the less that counts.
  double get _lively => ((_stray - 1.2) / 1.2).clamp(0.0, 1.0);

  /// Where nothing is: [room] and a margin, or lower under a lively sound,
  /// [reach] below its [top].
  double _floor(double room, double top, double reach) =>
      room + math.min(0, top - reach - room) * _lively;

  /// How much louder the room may be thought to have got, each frame: a
  /// decibel a second while the sound is as steady as a fan, and not at all
  /// through music, which would otherwise be learnt and left out in time.
  double get _rise => _stray < 1.4 ? 1.0 * hop / sampleRate : 0;
  late double _top = lowestTopDb;
  double _wavePeak = 0.02;
  double _punch = 0, _punchBefore = 0;
  int _sinceBeat = 1000;

  /// The level the top of the picture stands for just now, in decibels.
  double get topDb => _top;

  void _fillEdges() {
    const low = 45.0, high = sampleRate * 0.45, bin = sampleRate / _size;
    const bands = Sound.bandCount;
    final octaves = math.log(high / low) / math.ln2;
    for (var b = 0; b < bands; b++) {
      _tilt[b] = tiltPerOctave * octaves * b / bands;
    }
    var last = 0;
    for (var i = 0; i <= bands; i++) {
      final at = (low * math.pow(high / low, i / bands) / bin).round();
      // Each at least one wide, or a bass band would be stuck at nothing.
      last = math.min(math.max(at, last + 1), _size ~/ 2);
      _edges[i] = last;
    }
  }

  /// Takes in more sound: 16-bit at [sampleRate], left and right by turns.
  /// Returns whether [sound] has changed.
  bool add(Int16List samples) {
    var changed = false;
    // If a lot has piled up, only the newest matters.
    final count = samples.length ~/ 2;
    var i = math.max(0, count - _size * 2);
    while (i < count) {
      final take = math.min(hop - _fresh, count - i);
      _recent.setRange(0, _size - take, _recent, take);
      for (var k = 0; k < take; k++) {
        final l = samples[(i + k) * 2] / 32768;
        final r = samples[(i + k) * 2 + 1] / 32768;
        _recent[_size - take + k] = (l + r) / 2;
        _leftPower += l * l;
        _rightPower += r * r;
      }
      i += take;
      _fresh += take;
      if (_fresh == hop) {
        _fresh = 0;
        _analyse();
        changed = true;
      }
    }
    return changed;
  }

  /// Lets everything fall: nothing is coming from the microphone.
  void fade() {
    final s = sound;
    s.now.fillRange(0, Sound.bandCount, 0);
    s.loud = s.left = s.right = 0;
    for (var b = 0; b < Sound.bandCount; b++) {
      s.bands[b] = _small(s.bands[b] * release);
    }
    for (var i = 0; i < Sound.wavePoints; i++) {
      s.wave[i] = _small(s.wave[i] * release);
    }
    s.beat = _small(s.beat * release);
    s.sumUp();
  }

  static double _small(double v) => v.abs() < 0.001 ? 0 : v;

  void _analyse() {
    for (var i = 0; i < _size; i++) {
      _re[i] = _recent[i] * _window[i];
      _im[i] = 0;
    }
    fft(_re, _im);

    // A full-scale tone comes to a quarter of the frame's length: half in
    // each of two bins, and the window halves it again.
    const full = _size / 4;
    final loud = Float64List(Sound.bandCount);
    var loudest = lowestDb, noisiest = lowestDb;
    for (var b = 0; b < Sound.bandCount; b++) {
      var peak = 0.0;
      for (var k = _edges[b]; k < math.max(_edges[b + 1], _edges[b] + 1); k++) {
        peak = math.max(peak, _re[k] * _re[k] + _im[k] * _im[k]);
      }
      final db = math.max(
        lowestDb,
        10 * math.log(peak / (full * full) + 1e-12) / math.ln10 + _tilt[b],
      );
      loud[b] = db;
      if (!_listened) {
        // Nothing known of the room yet. It is taken to be a good deal
        // quieter than this, in case music was playing already.
        _smooth[b] = db;
        _room[b] = math.max(lowestDb, db - 12);
      }
      _smooth[b] += (db - _smooth[b]) * 0.08;
      _room[b] = math.min(_smooth[b], _room[b] + _rise);
      loudest = math.max(loudest, db);
      noisiest = math.max(noisiest, _room[b]);
    }
    _measure();
    _listened = true;

    final lowest = math.max(
      lowestTopDb,
      noisiest + marginDb + leastRangeDb * (1 - _lively),
    );
    _top += loudest > _top ? (loudest - _top) * 0.3 : -0.03;
    _top = math.max(_top, lowest);

    final s = sound;
    var punch = 0.0;
    for (var b = 0; b < Sound.bandCount; b++) {
      final floor = math.max(
        _top - mostRangeDb,
        _floor(_room[b] + marginDb, _top, 16),
      );
      final v = ((loud[b] - floor) / (_top - floor)).clamp(0.0, 1.0);
      // A small speaker has little bass to give, so the beat is listened
      // for everywhere, and most of all down there.
      punch += v * (b < 10 ? 2.0 : 0.67);
      s.now[b] = v;
      s.bands[b] = math.max(v, _small(s.bands[b] * release));
    }
    s.sumUp();
    _beat(punch / Sound.bandCount);
    _shape();
  }

  /// How loud each side is, and the two together, for the meters.
  void _measure() {
    final l = _leftPower / hop, r = _rightPower / hop;
    _leftPower = _rightPower = 0;
    double db(double power) =>
        math.max(lowestDb, 10 * math.log(power + 1e-12) / math.ln10);
    final whole = db((l + r) / 2);
    if (!_listened) {
      _wholeSmooth = whole;
      _wholeRoom = math.max(lowestDb, whole - 12);
    }
    _wholeSmooth += (whole - _wholeSmooth) * 0.08;
    _stray += ((whole - _wholeSmooth).abs() - _stray) * 0.02;
    _wholeRoom = math.min(_wholeSmooth, _wholeRoom + _rise);
    final room = _wholeRoom + marginDb / 2;
    // Set as an engineer sets one: 0 VU, three under the top, is where the
    // loud parts come to over a quarter of a second, as the needle has it.
    // A drum goes well past that, and throws the needle.
    _average += ((l + r) / 2 - _average) * 0.09;
    final full = db(_average) + 3;
    _wholeTop += full > _wholeTop ? (full - _wholeTop) * 0.1 : -0.02;
    _wholeTop = math.max(
      _wholeTop,
      math.max(lowestTopDb + 7, room + leastRangeDb * (1 - _lively)),
    );
    final floor = _floor(room, _wholeTop, 20);
    double on(double db) =>
        ((db - floor) / (_wholeTop - floor)).clamp(0.0, 1.2);
    final s = sound;
    s.loud = on(whole);
    s.left = on(db(l));
    s.right = on(db(r));
    if ((l - r).abs() > (l + r) * 0.02) s.stereo = true;
    // Not in the first seconds, while a hum is still being learnt.
    _sinceHeard++;
    if (++_frames > 200 && _stray > 1.4 && s.loud > 0.3) _sinceHeard = 0;
    s.hears = _sinceHeard < 30 * sampleRate ~/ hop;
  }

  void _beat(double punch) {
    final s = sound;
    s.beat = _small(s.beat * release);
    _sinceBeat++;
    final jump = punch - _punchBefore;
    // No two within a fifth of a second: that is one drum, not two.
    if (jump > 0.05 && punch > _punch * 1.3 + 0.06 && _sinceBeat > 10) {
      s.beat = 1;
      s.beats++;
      _sinceBeat = 0;
    }
    _punchBefore = punch;
    _punch += (punch - _punch) * 0.04;
  }

  void _shape() {
    final s = sound;
    var peak = 0.0;
    for (final v in _recent) {
      peak = math.max(peak, v.abs());
    }
    _wavePeak += (peak - _wavePeak) * (peak > _wavePeak ? 0.4 : 0.01);
    _wavePeak = math.max(_wavePeak, 0.003);
    // Starts where the sound crosses nothing on its way up, so a steady
    // note stands still instead of running across.
    const span = Sound.wavePoints * 2;
    var from = 0;
    for (var i = 1; i < _size - span; i++) {
      if (_recent[i - 1] < 0 && _recent[i] >= 0) {
        from = i;
        break;
      }
    }
    // The room's own hiss is not a shape.
    final gate = (s.level * 8).clamp(0.0, 1.0);
    for (var i = 0; i < Sound.wavePoints; i++) {
      final v = (_recent[from + i * 2] + _recent[from + i * 2 + 1]) / 2;
      s.wave[i] = (v / _wavePeak).clamp(-1.0, 1.0) * gate;
    }
  }
}

/// A Fourier transform in place; the length is a power of two.
void fft(Float64List re, Float64List im) {
  final n = re.length;
  for (var i = 1, j = 0; i < n; i++) {
    var bit = n >> 1;
    for (; j & bit != 0; bit >>= 1) {
      j ^= bit;
    }
    j ^= bit;
    if (i < j) {
      final r = re[i], m = im[i];
      re[i] = re[j];
      im[i] = im[j];
      re[j] = r;
      im[j] = m;
    }
  }
  for (var len = 2; len <= n; len <<= 1) {
    final angle = -2 * math.pi / len;
    final stepR = math.cos(angle), stepI = math.sin(angle);
    final half = len >> 1;
    for (var i = 0; i < n; i += len) {
      var wr = 1.0, wi = 0.0;
      for (var k = i; k < i + half; k++) {
        final r = re[k + half] * wr - im[k + half] * wi;
        final m = re[k + half] * wi + im[k + half] * wr;
        re[k + half] = re[k] - r;
        im[k + half] = im[k] - m;
        re[k] += r;
        im[k] += m;
        final next = wr * stepR - wi * stepI;
        wi = wr * stepI + wi * stepR;
        wr = next;
      }
    }
  }
}

/// Several microphones as one: the most any of them hears of each band, and
/// the shape from whichever hears best. Their sound is never added together,
/// as they are different distances away and would cancel each other out.
void combine(List<Sound> heard, Sound into) {
  into.bands.fillRange(0, Sound.bandCount, 0);
  into.now.fillRange(0, Sound.bandCount, 0);
  into.beat = into.loud = into.left = into.right = 0;
  into.stereo = false;
  if (heard.isEmpty) {
    into.wave.fillRange(0, Sound.wavePoints, 0);
    into.sumUp();
    return;
  }
  var best = heard.first;
  var beats = 0;
  for (final s in heard) {
    for (var b = 0; b < Sound.bandCount; b++) {
      into.bands[b] = math.max(into.bands[b], s.bands[b]);
      into.now[b] = math.max(into.now[b], s.now[b]);
    }
    into.loud = math.max(into.loud, s.loud);
    // A microphone with one ear would pull the two sides together.
    if (s.stereo && !into.stereo) {
      into.stereo = true;
      into.left = s.left;
      into.right = s.right;
    } else if (s.stereo == into.stereo) {
      into.left = math.max(into.left, s.left);
      into.right = math.max(into.right, s.right);
    }
    into.beat = math.max(into.beat, s.beat);
    beats = math.max(beats, s.beats);
    if (s.level > best.level) best = s;
  }
  if (!into.stereo) {
    // None can tell left from right — many a webcam says it is stereo and
    // gives the same on both sides — but two in different places can, if
    // both hear. Otherwise both sides are what there is, and neither dead.
    final ears = heard.where((s) => s.hears).toList();
    final two = ears.length > 1;
    into.left = two ? ears[0].loud : into.loud;
    into.right = two ? ears[1].loud : into.loud;
  }
  into.beats = beats;
  into.wave.setAll(0, best.wave);
  into.sumUp();
}
