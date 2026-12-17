// A box's settings pick numbered users or root alone, and only one of them.
import 'package:is_deck_chief_service/is_deck_chief_service.dart';
import 'package:is_trajectory_os_user_vocabulary/is_trajectory_os_user_vocabulary.dart';
import 'package:test/test.dart';

void main() {
  UsersToHandOut from(String? loopUsersAndSuitsEach, String? oneUser) =>
      UsersToHandOut.fromSettings(
        agency: Agency.parse('hart')!,
        loopUsersAndSuitsEach: loopUsersAndSuitsEach,
        oneUser: oneUser,
        wipeSuit: (_) async {},
      );

  test('LOOP_USERS_AND_SUITS_EACH alone makes that many loop users', () {
    final users = from('3', null);
    expect(users, isA<NumberedUsersBox>());
    expect(users.loopUsers.map((u) => u.name), [
      'hart-loop-1',
      'hart-loop-2',
      'hart-loop-3',
    ]);
  });

  test('ONE_USER=root alone makes a one-user box', () {
    final users = from(null, 'root');
    expect(users, isA<OneUserBox>());
    expect(users.loopUsers, [OneUser.root]);
  });

  for (final (loopUsersAndSuitsEach, oneUser, why) in [
    (
      '0',
      null,
      'LOOP_USERS_AND_SUITS_EACH is not a whole number from 1 to 999',
    ),
    (
      '-2',
      null,
      'LOOP_USERS_AND_SUITS_EACH is not a whole number from 1 to 999',
    ),
    (
      'two',
      null,
      'LOOP_USERS_AND_SUITS_EACH is not a whole number from 1 to 999',
    ),
    (
      '1000',
      null,
      'LOOP_USERS_AND_SUITS_EACH is not a whole number from 1 to 999',
    ),
    (null, 'nick', 'ONE_USER is not root'),
    ('3', 'root', 'set one of LOOP_USERS_AND_SUITS_EACH and ONE_USER=root'),
    (null, null, 'set one of LOOP_USERS_AND_SUITS_EACH and ONE_USER=root'),
  ]) {
    test(
      'LOOP_USERS_AND_SUITS_EACH=$loopUsersAndSuitsEach ONE_USER=$oneUser is refused: $why',
      () {
        expect(
          () => from(loopUsersAndSuitsEach, oneUser),
          throwsA(isA<FormatException>().having((e) => e.message, 'why', why)),
        );
      },
    );
  }
}
