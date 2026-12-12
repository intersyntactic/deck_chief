import 'dart:io';

import 'package:is_flight_rules/is_flight_rules.dart' show ProgramsNetwork;
import 'package:is_pool_user_vocabulary/is_pool_user_vocabulary.dart';

/// What trajectory_runner asks of the machine for a trajectory. Each call throws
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

/// The text a stack puts before each of its unit names, separator included:
/// `intersyntactic-enspyr-` names `intersyntactic-enspyr-agent-loop@…`.
/// One or more of systemd's unit-name characters, no `@`, ending in `-`.
final class UnitNamePrefix {
  const UnitNamePrefix._(this.text);

  static final _shape = RegExp(r'^[A-Za-z0-9:_.-]*-$');

  /// [s] as a prefix; null when it is not one.
  static UnitNamePrefix? parse(String s) =>
      _shape.hasMatch(s) ? UnitNamePrefix._(s) : null;

  final String text;

  @override
  bool operator ==(Object other) =>
      other is UnitNamePrefix && other.text == text;

  @override
  int get hashCode => text.hashCode;

  @override
  String toString() => text;
}

/// The machine's template units, named under this stack's [UnitNamePrefix],
/// started and stopped with systemctl; polkit lets trajectory_runner's user
/// touch these instances and nothing else.
final class SystemdUnits implements StartsAndStopsTrajectoryProcesses {
  SystemdUnits(
    this._prefix, {
    Future<ProcessResult> Function(List<String> arguments)? systemctl,
  }) : _systemctl =
           systemctl ??
           ((arguments) =>
               Process.run('systemctl', ['--no-ask-password', ...arguments]));

  final UnitNamePrefix _prefix;
  final Future<ProcessResult> Function(List<String> arguments) _systemctl;

  String _named(String role, Object instance) => '$_prefix$role@$instance';

  Future<void> _run(List<String> arguments) async {
    final result = await _systemctl(arguments);
    if (result.exitCode != 0) {
      throw StartOrStopFailed(
        'systemctl ${arguments.join(' ')}: exit ${result.exitCode}: '
        '${'${result.stderr}'.trim()}',
      );
    }
  }

  String _unit(ProgramsNetwork network, Suit suit) => switch (network) {
    ProgramsNetwork.noNetworkOfTheirOwn => _named('program-contained', suit),
    ProgramsNetwork.sharesThisMachinesNetwork => _named('program-open', suit),
  };

  /// Stops [suit]'s programs, then empties its home and ends every process
  /// running as it. Only a pooled suit is ever wiped.
  Future<void> wipeSuit(PooledSuit suit) async {
    await closeSuitPrograms(suit);
    await _run(['start', _named('suit-wipe', suit)]);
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
      _run(['start', _named('agent-loop', user)]);

  @override
  Future<void> stopTrajectoryLoop(LoopUser user) =>
      _run(['stop', _named('agent-loop', user)]);
}
