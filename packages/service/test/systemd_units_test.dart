// A suit's wearer is recorded before its programs start, and forgotten only
// once they have stopped.
import 'dart:io';

import 'package:is_deck_chief_service/is_deck_chief_service.dart';
import 'package:is_flight_rules/is_flight_rules.dart' show ProgramsNetwork;
import 'package:is_node_vocabulary/is_node_vocabulary.dart' show TrajectoryId;
import 'package:is_trajectory_os_user_vocabulary/is_trajectory_os_user_vocabulary.dart';
import 'package:test/test.dart';

void main() {
  final suit = NumberedSuit.parse('suit-3')!;
  final a = TrajectoryId.parse('a' * 64)!;
  final b = TrajectoryId.parse('b' * 64)!;
  late Directory dir;
  late File file;
  // Each systemctl call, with what the wearing file held as it ran.
  late List<(List<String>, String?)> calls;
  var refuse = false;

  late WearingFiles wearing;
  SystemdUnits units() => SystemdUnits(
    wearing: wearing,
    systemctl: (arguments) async {
      calls.add((
        arguments,
        file.existsSync() ? file.readAsStringSync() : null,
      ));
      return ProcessResult(0, refuse ? 1 : 0, '', refuse ? 'timed out' : '');
    },
  );

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('wearing');
    wearing = (await WearingFiles.inPrivateFolder(dir.path))!;
    file = File('${dir.path}/suit-3');
    calls = [];
    refuse = false;
  });
  tearDown(() => dir.deleteSync(recursive: true));

  for (final (mode, why) in [
    ('755', 'others can read it'),
    ('770', 'its group can write in it'),
    ('1777', 'anyone can write in it'),
  ]) {
    test('a folder of mode $mode is refused: $why', () async {
      Process.runSync('chmod', [mode, dir.path]);
      expect(await WearingFiles.inPrivateFolder(dir.path), isNull);
    });
  }

  test('a folder that is missing, or a file, is refused', () async {
    expect(await WearingFiles.inPrivateFolder('${dir.path}/none'), isNull);
    final file = File('${dir.path}/f')..createSync();
    expect(await WearingFiles.inPrivateFolder(file.path), isNull);
  });

  test('the wearer is written before the suit starts, as one line', () async {
    await units().openSuitPrograms(
      suit,
      a,
      ProgramsNetwork.noNetworkOfTheirOwn,
    );
    final line = 'TRAJECTORY_WEARING_SUIT=${'a' * 64}\n';
    expect(calls.single.$1, ['start', 'program-contained@suit-3']);
    expect(calls.single.$2, line);
    expect(file.readAsStringSync(), line);
    expect(dir.listSync().map((e) => e.path), [file.path]);
  });

  test('opening again for a new wearer replaces the line', () async {
    await units().openSuitPrograms(
      suit,
      a,
      ProgramsNetwork.noNetworkOfTheirOwn,
    );
    await units().openSuitPrograms(
      suit,
      b,
      ProgramsNetwork.sharesThisMachinesNetwork,
    );
    expect(file.readAsStringSync(), 'TRAJECTORY_WEARING_SUIT=${'b' * 64}\n');
    expect(dir.listSync(), hasLength(1));
  });

  test('the wearer is forgotten after the stop, not before', () async {
    await units().openSuitPrograms(
      suit,
      a,
      ProgramsNetwork.noNetworkOfTheirOwn,
    );
    calls.clear();
    await units().closeSuitPrograms(suit);
    expect(calls.single.$2, isNotNull, reason: 'still there while stopping');
    expect(file.existsSync(), isFalse);
  });

  test('a stop that fails keeps the wearer', () async {
    await units().openSuitPrograms(
      suit,
      a,
      ProgramsNetwork.noNetworkOfTheirOwn,
    );
    refuse = true;
    await expectLater(
      units().closeSuitPrograms(suit),
      throwsA(isA<StartOrStopFailed>()),
    );
    expect(file.existsSync(), isTrue);
  });

  test('closing a suit no one wears is fine', () async {
    await units().closeSuitPrograms(suit);
    expect(file.existsSync(), isFalse);
  });

  test('a wipe forgets the wearer before the suit is emptied', () async {
    await units().openSuitPrograms(
      suit,
      a,
      ProgramsNetwork.noNetworkOfTheirOwn,
    );
    calls.clear();
    await units().wipeSuit(suit);
    expect(calls.last.$1, ['start', 'suit-wipe@suit-3']);
    expect(calls.last.$2, isNull);
  });

  test(
    'a wearer that cannot be written fails the start, which never runs',
    () async {
      dir.deleteSync(recursive: true);
      await expectLater(
        units().openSuitPrograms(suit, a, ProgramsNetwork.noNetworkOfTheirOwn),
        throwsA(isA<StartOrStopFailed>()),
      );
      expect(calls, isEmpty);
      dir.createSync();
    },
  );
}
