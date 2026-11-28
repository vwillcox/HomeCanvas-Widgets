import 'package:home_canvas/addons/addon_host.dart';
import 'package:home_canvas/services/computer_power.dart';

/// The computers, for the voice: "the PC", "the computer", or one by its
/// name.
class PcVoice implements Switchable {
  PcVoice(this.power);

  final ComputerPower power;

  @override
  String get id => 'pc';

  @override
  String get label => 'PC';

  @override
  Set<String> get words => const {'pc', 'computer', 'desktop'};

  @override
  List<String> get names => power.names;

  @override
  bool get ready => power.any;

  @override
  Future<String?> setPower(bool on, {String? named}) async =>
      said(await power.setPower(on, named: named), on: on);

  /// What to say of [result], or nothing when it went as asked.
  static String? said(PcSwitch result, {required bool on}) => switch (result) {
    PcSwitch.done || PcSwitch.none => null,
    PcSwitch.already => 'The PC is already ${on ? 'on' : 'off'}.',
    PcSwitch.notWoken => "The PC didn't wake up.",
    PcSwitch.cannotWake => "The PC hasn't told the panel how to wake it yet.",
    PcSwitch.notChosen =>
      'Choose in Settings whether the PC shuts down or sleeps.',
    PcSwitch.cannotSleep => "The PC's helper is too old to put it to sleep.",
  };
}
