import 'dart:io';

import 'package:is_flight_rules/is_flight_rules.dart' show ProgramsNetwork;
import 'package:is_trajectory_os_user_vocabulary/is_trajectory_os_user_vocabulary.dart';

/// What the deck chief asks of the machine for a trajectory. Each call throws
/// [StartOrStopFailed] when it did not do what it says.
abstract interface class StartsAndStopsTrajectoryProcesses {
  Future<void> openSuitPrograms(Suit suit, ProgramsNetwork network);

  Future<void> closeSuitPrograms(Suit suit);

  /// Starts the loop that runs as [user]; it finds its trajectory in the
  /// logbook. Does nothing if it is running.
  Future<void> startTrajectoryLoop(LoopUser user);

  Future<void> stopTrajectoryLoop(LoopUser user);
}

final class StartOrStopFailed implements Exception {
  const StartOrStopFailed(this.why);

  final String why;

  @override
  String toString() => 'StartOrStopFailed: $why';
}

/// The machine's template units for [_agency]'s stack, each named
/// `<agency>-<role>@<instance>`: a numbered user's number, or `root`. The
/// template names the user from it, so no instance can name another agency's
/// user or a user of another role. Started and stopped by name with systemctl;
/// polkit lets the deck chief's user touch these instances and nothing else.
final class SystemdUnits implements StartsAndStopsTrajectoryProcesses {
  SystemdUnits({
    required this._agency,
    Future<ProcessResult> Function(List<String> arguments)? systemctl,
  }) : _systemctl =
           systemctl ??
           ((arguments) =>
               Process.run('systemctl', ['--no-ask-password', ...arguments]));

  final Agency _agency;
  final Future<ProcessResult> Function(List<String> arguments) _systemctl;

  String _named(String role, String instance) =>
      '${_agency.name}-$role@$instance';

  static String _ofSuit(Suit suit) => switch (suit) {
    NumberedSuit(:final n) => '$n',
    OneUser(:final name) => name,
  };

  static String _ofLoopUser(LoopUser user) => switch (user) {
    NumberedLoopUser(:final n) => '$n',
    OneUser(:final name) => name,
  };

  Future<void> _run(List<String> arguments) async {
    final result = await _systemctl(arguments);
    if (result.exitCode != 0) {
      throw StartOrStopFailed(
        'systemctl ${arguments.join(' ')}: exit ${result.exitCode}: '
        '${'${result.stderr}'.trim()}',
      );
    }
  }

  String _unit(ProgramsNetwork network, Suit suit) => _named(switch (network) {
    ProgramsNetwork.noNetworkOfTheirOwn => 'program-contained',
    ProgramsNetwork.sharesThisMachinesNetwork => 'program-open',
  }, _ofSuit(suit));

  /// Stops [suit]'s programs, then empties its home and ends every process
  /// running as it. Only a numbered suit is ever wiped.
  Future<void> wipeSuit(NumberedSuit suit) async {
    await closeSuitPrograms(suit);
    await _run(['start', _named('suit-wipe', _ofSuit(suit))]);
  }

  @override
  Future<void> openSuitPrograms(Suit suit, ProgramsNetwork network) =>
      _run(['start', _unit(network, suit)]);

  @override
  Future<void> closeSuitPrograms(Suit suit) => _run([
    'stop',
    for (final network in ProgramsNetwork.values) _unit(network, suit),
  ]);

  @override
  Future<void> startTrajectoryLoop(LoopUser user) =>
      _run(['start', _named('agent-loop', _ofLoopUser(user))]);

  @override
  Future<void> stopTrajectoryLoop(LoopUser user) =>
      _run(['stop', _named('agent-loop', _ofLoopUser(user))]);
}
