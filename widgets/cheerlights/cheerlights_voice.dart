import 'dart:async';

import 'package:home_canvas/l10n/l10n.dart';
import 'package:home_canvas/services/bluesky_api.dart' show BlueskyAccount;

import 'cheerlights_colours.dart';
import 'cheerlights_feed.dart';
import 'cheerlights_send.dart';

/// CheerLights named, as the panel's recognisers write it down: "cheer
/// lights", "cheerlight", and the "cheerleaders" they sometimes hear.
final _mention = RegExp(
  r'\bcheer\s*(lights?|leaders?)\b',
  caseSensitive: false,
);

/// "Hey canvas, make CheerLights purple": a colour said is sent, as the
/// tile sends one, from the Bluesky account a CheerLights tile is given.
/// "What colour is CheerLights?" says what it is, while a tile is watching.
///
/// Where a tile has a switch for the lights at home, "set the lights to
/// follow CheerLights" and "set the lights to normal" turn it on and off.
class CheerVoice {
  CheerVoice({
    required this.account,
    CheerSender? sender,
    CheerFeed? feed,
    this.following,
    this.follow,
    DateTime Function()? clock,
  }) : sender = sender ?? CheerSender.shared,
       feed = feed ?? CheerFeed.shared,
       _clock = clock ?? DateTime.now;

  /// The account to post from: the first CheerLights tile's that has one.
  final BlueskyAccount? Function() account;
  final CheerSender sender;
  final CheerFeed feed;

  /// Whether the lights at home follow, as last known; null for not known.
  final bool? Function()? following;

  /// Has the lights at home follow, or not: false when no tile has a switch
  /// for them, and nothing is done.
  final bool Function(bool on)? follow;
  final DateTime Function() _clock;

  DateTime? _lastAt;
  String? _lastSaid;

  /// Each thing said may be asked about twice, once as each recogniser made
  /// it out: within this, the answer already given stands, and nothing is
  /// sent again.
  static const _same = Duration(seconds: 8);

  /// What to show for [heard], or null when it is not about CheerLights.
  String? hear(String heard) {
    final on = _followIn(heard);
    // Before the check for the same thing heard twice: twice over does no
    // harm here, and "stop" straight after "follow" is to be done.
    if (on != null && (follow?.call(on) ?? false)) {
      return on
          ? tr(
              'widget.cheerlights.voice.follow',
              'Setting the lights to follow CheerLights.',
            )
          : tr(
              'widget.cheerlights.voice.normal',
              'Setting the lights back to normal.',
            );
    }
    if (!_mention.hasMatch(heard)) return null;
    final now = _clock();
    final last = _lastAt;
    if (last != null && now.difference(last) < _same) return _lastSaid;
    final said = _answer(heard);
    _lastAt = now;
    _lastSaid = said;
    return said;
  }

  /// Whether [heard] asks for the lights at home to follow CheerLights
  /// (true) or to be normal (false); null when it asks for neither.
  bool? _followIn(String heard) {
    final said = heard.toLowerCase().replaceAll('’', "'");
    final words = RegExp("[a-z']+").allMatches(said).map((m) => m[0]!).toSet();
    if (!_mention.hasMatch(said)) {
      // "Set the lights to normal", and nothing else with it: a room is
      // Home Assistant's. Normal already, so is what else there is to do.
      return words.contains('normal') &&
              words.any(const {'light', 'lights'}.contains) &&
              words.every(_normalWords.contains) &&
              following?.call() != false
          ? false
          : null;
    }
    // A colour is one to send; a question is not an order.
    if (cheerColoursIn(said).isNotEmpty ||
        RegExp(r'^\s*(is|are|what|which|who|how|why)\b').hasMatch(said)) {
      return null;
    }
    if (words.any(const {'stop', 'off', 'not', "don't", 'dont'}.contains)) {
      return false;
    }
    return words.any(const {'follow', 'following', 'on', 'start'}.contains)
        ? true
        : null;
  }

  static const _normalWords = {
    'normal', 'light', 'lights', 'set', 'make', 'put', 'turn', 'switch', //
    'change', 'go', 'get', 'them', 'all', 'the', 'my', 'our', 'to', 'be',
    'back', 'just', 'again', 'now', 'please',
  };

  String _answer(String heard) {
    final colours = cheerColoursIn(heard);
    if (colours.isEmpty) {
      final now = feed.colour;
      if (now != null && feed.live) {
        return tr('widget.cheerlights.voice.now', 'CheerLights is {colour}.', {
          'colour': now.label.toLowerCase(),
        });
      }
      return tr(
        'widget.cheerlights.voice.sayAColour',
        'Say a colour for CheerLights: red, green, blue, cyan, white, old lace, purple, magenta, yellow, orange or pink.',
      );
    }
    final from = account();
    if (from == null) {
      return tr(
        'widget.cheerlights.voice.noAccount',
        'To send a colour, give a CheerLights tile a Bluesky handle and an app password in the editor.',
      );
    }
    final left = sender.wait(from);
    if (left != null) {
      return tr(
        'widget.cheerlights.wait',
        'CheerLights takes one colour every 30 seconds. Try again in {seconds} s.',
        {'seconds': '${(left.inMilliseconds / 1000).ceil()}'},
      );
    }
    unawaited(sender.send(from, colours));
    return tr(
      'widget.cheerlights.voice.sending',
      'Asking CheerLights for {colours}.',
      {'colours': colours.map((c) => c.label.toLowerCase()).join(', ')},
    );
  }
}
