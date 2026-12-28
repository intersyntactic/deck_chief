import 'dart:convert';
import 'dart:typed_data';

import 'package:is_deck_chief_entries/is_deck_chief_entries.dart';
import 'package:test/test.dart';

Uint8List bytes(String s) => Uint8List.fromList(utf8.encode(s));

void main() {
  final t = 'a1' * 32;
  final m = 'b2' * 32;

  group('UsersAssignedToTrajectory', () {
    final literal =
        '{"loopUser":"hart-loop-3","mission":"$m","suit":"hart-suit-7","trajectory":"$t"}';

    test('a body the logbook stores round-trips byte for byte', () {
      final read = UsersAssignedToTrajectory.parse(bytes(literal))!;
      expect(read.trajectory.hex, t);
      expect(read.mission.hex, m);
      expect(read.loopUser.name, 'hart-loop-3');
      expect(read.suit.name, 'hart-suit-7');
      expect(read.toBody(), bytes(literal));
    });

    test('root is a loop user and a suit', () {
      final root = literal
          .replaceFirst('hart-loop-3', 'root')
          .replaceFirst('hart-suit-7', 'root');
      expect(
        UsersAssignedToTrajectory.parse(bytes(root))!.toBody(),
        bytes(root),
      );
    });

    test('its kind is users-assigned-to-trajectory', () {
      expect(
        UsersAssignedToTrajectory.kind.name,
        'users-assigned-to-trajectory',
      );
    });

    for (final (why, body) in [
      ('a fifth field', literal.replaceFirst('}', ',"x":1}')),
      (
        'a missing suit',
        '{"loopUser":"hart-loop-3","mission":"$m","trajectory":"$t"}',
      ),
      (
        'a loop user with no such name',
        literal.replaceFirst('hart-loop-3', 'nick'),
      ),
      ('a suit with no such name', literal.replaceFirst('hart-suit-7', '-rf')),
      ('an upper-case trajectory', literal.replaceFirst(t, t.toUpperCase())),
      ('a short mission', literal.replaceFirst(m, 'b2')),
      ('a repeated key', literal.replaceFirst('}', ',"suit":"hart-suit-7"}')),
      ('a list', '[]'),
      ('bytes that are not UTF-8', null),
    ]) {
      test('$why is no body of it', () {
        final b = body == null ? Uint8List.fromList([0xff, 0xfe]) : bytes(body);
        expect(UsersAssignedToTrajectory.parse(b), isNull);
      });
    }
  });

  group('WaitingToStart', () {
    final literal = '{"trajectory":"$t"}';

    test('a body round-trips byte for byte', () {
      final read = WaitingToStart.parse(bytes(literal))!;
      expect(read.trajectory.hex, t);
      expect(read.toBody(), bytes(literal));
    });

    test('its kind is waiting-to-start', () {
      expect(WaitingToStart.kind.name, 'waiting-to-start');
    });

    for (final (why, body) in [
      ('a second field', '{"trajectory":"$t","mission":"$m"}'),
      ('no trajectory', '{}'),
      ('a trajectory that is not one', '{"trajectory":"x"}'),
    ]) {
      test('$why is no body of it', () {
        expect(WaitingToStart.parse(bytes(body)), isNull);
      });
    }
  });

  for (final (name, field, parse) in [
    (
      'refused-at-start',
      'trajectory',
      (Uint8List b) => RefusedAtStart.parse(b)?.toBody(),
    ),
    (
      'holding-new-starts',
      'rulesVersion',
      (Uint8List b) => HoldingNewStarts.parse(b)?.toBody(),
    ),
  ]) {
    group(name, () {
      test('a body round-trips byte for byte', () {
        final literal = bytes('{"$field":"$t"}');
        expect(parse(literal), literal);
      });

      for (final (why, body) in [
        ('a second field', '{"$field":"$t","x":1}'),
        ('no $field', '{}'),
        ('a $field that is not an id', '{"$field":"x"}'),
      ]) {
        test('$why is no body of it', () {
          expect(parse(bytes(body)), isNull);
        });
      }
    });
  }

  test('the kinds of a refusal and a hold are as readers know them', () {
    expect(RefusedAtStart.kind.name, 'refused-at-start');
    expect(HoldingNewStarts.kind.name, 'holding-new-starts');
  });
}
