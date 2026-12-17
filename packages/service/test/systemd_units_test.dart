// Every unit the deck chief starts or stops is its own agency's template,
// with the user's number, or root, as the instance.
import 'dart:io';

import 'package:is_deck_chief_service/is_deck_chief_service.dart';
import 'package:is_flight_rules/is_flight_rules.dart' show ProgramsNetwork;
import 'package:is_trajectory_os_user_vocabulary/is_trajectory_os_user_vocabulary.dart';
import 'package:test/test.dart';

void main() {
  final hart = Agency.parse('hart')!;
  final calls = <String>[];
  final units = SystemdUnits(
    agency: hart,
    systemctl: (arguments) async {
      calls.add(arguments.join(' '));
      return ProcessResult(0, 0, '', '');
    },
  );
  setUp(calls.clear);

  test('a numbered suit and loop user', () async {
    final suit = NumberedSuit.of(hart, 2)!;
    await units.openSuitPrograms(suit, ProgramsNetwork.noNetworkOfTheirOwn);
    await units.openSuitPrograms(
      suit,
      ProgramsNetwork.sharesThisMachinesNetwork,
    );
    await units.wipeSuit(suit);
    await units.startTrajectoryLoop(NumberedLoopUser.of(hart, 2)!);
    await units.stopTrajectoryLoop(NumberedLoopUser.of(hart, 2)!);
    expect(calls, [
      'start hart-program-contained@2',
      'start hart-program-open@2',
      'stop hart-program-contained@2 hart-program-open@2',
      'start hart-suit-wipe@2',
      'start hart-agent-loop@2',
      'stop hart-agent-loop@2',
    ]);
  });

  test("root's units are still its agency's", () async {
    await units.openSuitPrograms(
      OneUser.root,
      ProgramsNetwork.noNetworkOfTheirOwn,
    );
    await units.startTrajectoryLoop(OneUser.root);
    expect(calls, [
      'start hart-program-contained@root',
      'start hart-agent-loop@root',
    ]);
  });
}
