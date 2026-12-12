// Every unit trajectory_runner starts or stops is named under its stack's
// prefix, and a prefix that could name another stack's units is refused.
import 'dart:io';

import 'package:is_flight_rules/is_flight_rules.dart' show ProgramsNetwork;
import 'package:is_pool_user_vocabulary/is_pool_user_vocabulary.dart';
import 'package:is_trajectory_runner/is_trajectory_runner.dart';
import 'package:test/test.dart';

void main() {
  test('a prefix is unit-name characters ending in a dash', () {
    for (final ok in ['intersyntactic-enspyr-', 'a-', '-', 'x.y:z_1-']) {
      expect(UnitNamePrefix.parse(ok)?.text, ok, reason: ok);
    }
  });

  test("a prefix that is empty, has '@', has no closing dash, or another "
      'character is refused', () {
    for (final bad in [
      '',
      'intersyntactic-enspyr',
      'intersyntactic@enspyr-',
      'intersyntactic enspyr-',
      'intersyntactic/enspyr-',
      'énspyr-',
    ]) {
      expect(UnitNamePrefix.parse(bad), isNull, reason: bad);
    }
  });

  test('each unit is named under the prefix', () async {
    final calls = <String>[];
    final units = SystemdUnits(
      UnitNamePrefix.parse('intersyntactic-enspyr-')!,
      systemctl: (arguments) async {
        calls.add(arguments.join(' '));
        return ProcessResult(0, 0, '', '');
      },
    );
    final loop = PooledLoopUser.parse('loop-1')!;
    final suit = PooledSuit.parse('suit-1')!;

    await units.startTrajectoryLoop(loop);
    await units.stopTrajectoryLoop(loop);
    await units.openSuitPrograms(suit, ProgramsNetwork.noNetworkOfTheirOwn);
    await units.openSuitPrograms(
      suit,
      ProgramsNetwork.sharesThisMachinesNetwork,
    );
    await units.wipeSuit(suit);

    expect(calls, [
      'start intersyntactic-enspyr-agent-loop@loop-1',
      'stop intersyntactic-enspyr-agent-loop@loop-1',
      'start intersyntactic-enspyr-program-contained@suit-1',
      'start intersyntactic-enspyr-program-open@suit-1',
      'stop intersyntactic-enspyr-program-contained@suit-1 '
          'intersyntactic-enspyr-program-open@suit-1',
      'start intersyntactic-enspyr-suit-wipe@suit-1',
    ]);
  });
}
