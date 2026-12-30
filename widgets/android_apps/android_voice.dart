import 'package:home_canvas/addons/addon_host.dart';

import 'android_session.dart';

/// "Turn Android off": the way back that needs no touch, for when an
/// Android app has the whole screen.
class AndroidVoice implements Switchable {
  AndroidVoice(this.session);

  final AndroidSession session;

  @override
  String get id => 'android';

  @override
  String get label => 'Android';

  @override
  Set<String> get words => const {'android'};

  @override
  List<String> get names => const [];

  /// Only while it is up: there is nothing to turn on without an app to open.
  @override
  bool get ready => session.isUp;

  @override
  Future<String?> setPower(bool on, {String? named}) async {
    if (on) return null;
    return await session.stop() ? null : "Android didn't stop.";
  }
}
