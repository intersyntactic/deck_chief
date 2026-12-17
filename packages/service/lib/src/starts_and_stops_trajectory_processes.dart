import 'dart:io';

import 'package:is_flight_rules/is_flight_rules.dart' show ProgramsNetwork;
import 'package:is_node_vocabulary/is_node_vocabulary.dart' show TrajectoryId;
import 'package:is_trajectory_os_user_vocabulary/is_trajectory_os_user_vocabulary.dart';

import 'wearing_files.dart';

/// What the deck chief asks of the machine for a trajectory. Each call throws
/// [StartOrStopFailed] when it did not do what it says.
abstract interface class StartsAndStopsTrajectoryProcesses {
  /// Starts [suit]'s programs for [wearer], whose id its drivers are handed.
  Future<void> openSuitPrograms(
    Suit suit,
    TrajectoryId wearer,
    ProgramsNetwork network,
  );

  /// Stops [suit]'s programs and their drivers, and forgets its wearer once
  /// they have stopped.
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

/// The machine's template units, started and stopped by name with systemctl;
/// polkit lets the deck chief's user touch these instances and nothing else.
final class SystemdUnits implements StartsAndStopsTrajectoryProcesses {
  SystemdUnits({
    required this._wearing,
    Future<ProcessResult> Function(List<String> arguments)? systemctl,
  }) : _systemctl =
           systemctl ??
           ((arguments) =>
               Process.run('systemctl', ['--no-ask-password', ...arguments]));

  final WearingFiles _wearing;
  final Future<ProcessResult> Function(List<String> arguments) _systemctl;

  Future<void> _run(List<String> arguments) async {
    final result = await _systemctl(arguments);
    if (result.exitCode != 0) {
      throw StartOrStopFailed(
        'systemctl ${arguments.join(' ')}: exit ${result.exitCode}: '
        '${'${result.stderr}'.trim()}',
      );
    }
  }

  static String _unit(ProgramsNetwork network, Suit suit) => switch (network) {
    ProgramsNetwork.noNetworkOfTheirOwn => 'program-contained@$suit',
    ProgramsNetwork.sharesThisMachinesNetwork => 'program-open@$suit',
  };

  /// Stops [suit]'s programs, then empties its home and ends every process
  /// running as it. Only a numbered suit is ever wiped.
  Future<void> wipeSuit(NumberedSuit suit) async {
    await closeSuitPrograms(suit);
    await _run(['start', 'suit-wipe@$suit']);
  }

  @override
  Future<void> openSuitPrograms(
    Suit suit,
    TrajectoryId wearer,
    ProgramsNetwork network,
  ) async {
    try {
      await _wearing.write(suit, wearer);
    } on FileSystemException catch (e) {
      throw StartOrStopFailed('$suit: wearer not recorded: ${e.message}');
    }
    await _run(['start', _unit(network, suit)]);
  }

  @override
  Future<void> closeSuitPrograms(Suit suit) async {
    await _run([
      'stop',
      for (final network in ProgramsNetwork.values) _unit(network, suit),
    ]);
    try {
      await _wearing.remove(suit);
    } on FileSystemException catch (e) {
      throw StartOrStopFailed('$suit: wearer not forgotten: ${e.message}');
    }
  }

  @override
  Future<void> startTrajectoryLoop(LoopUser user) =>
      _run(['start', 'agent-loop@$user']);

  @override
  Future<void> stopTrajectoryLoop(LoopUser user) =>
      _run(['stop', 'agent-loop@$user']);
}
