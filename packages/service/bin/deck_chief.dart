import 'dart:io';

import 'package:is_logbook_client/is_logbook_client.dart';
import 'package:is_deck_chief_service/is_deck_chief_service.dart';
import 'package:is_trajectory_os_user_vocabulary/is_trajectory_os_user_vocabulary.dart'
    show Agency;

/// Exit status for a missing or unreadable setting; systemd should not
/// restart on it.
const badConfig = 78;

/// An entry this version cannot read; starting again meets it again.
const unreadableEntry = 65;

/// A write the logbook did not answer or did not finish; starting again
/// sends it again, which is safe.
const logbookUnavailable = 75;

Never _stop(int code, String why) {
  stderr.writeln('deck_chief: $why');
  exit(code);
}

/// Printed once every loop's feed is bound.
const startupLine = 'deck_chief: feeds bound, following the logbook';

String? _optional(String name) => switch (Platform.environment[name]) {
  final value? when value.isNotEmpty => value,
  _ => null,
};

String _setting(String name) =>
    _optional(name) ?? _stop(badConfig, '$name is not set');

Future<void> main() async {
  final readSocket = _setting('LOGBOOK_READ_SOCKET');
  final writeSocket = _setting('LOGBOOK_WRITE_SOCKET');
  final agency =
      Agency.parse(_setting('AGENCY')) ??
      _stop(
        badConfig,
        'AGENCY is not lower-case letters and digits, starting with a '
        'letter, at most ${Agency.maxLength} long',
      );
  final machine = SystemdUnits(agency: agency);
  final UsersToHandOut usersToHandOut;
  try {
    usersToHandOut = UsersToHandOut.fromSettings(
      agency: agency,
      loopUsersAndSuitsEach: _optional('LOOP_USERS_AND_SUITS_EACH'),
      oneUser: _optional('ONE_USER'),
      wipeSuit: machine.wipeSuit,
    );
  } on FormatException catch (e) {
    _stop(badConfig, e.message);
  }
  final loopLimits =
      LoopLimitPerModelAccount.parse(
        _setting('LOOP_LIMIT_PER_MODEL_ACCOUNT'),
      ) ??
      (() {
        stderr.writeln(
          'deck_chief: LOOP_LIMIT_PER_MODEL_ACCOUNT is not '
          'account:count pairs, each account once',
        );
        exit(badConfig);
      })();

  final feedDir = _setting('FEED_DIR');

  final reader = LogbookReader(readSocket);
  final writer = LogbookWriter(writeSocket);
  final router = TrajectoryRouter();
  final feeds = LoopFeeds(
    dir: feedDir,
    router: router,
    trajectoryOf: usersToHandOut.heldBy,
  );
  await feeds.bind(usersToHandOut.loopUsers);
  stdout.writeln(startupLine);

  try {
    await runDeckChief(
      subscribe: (kinds) => reader.subscribe(kinds: kinds),
      send: (kind, previous, body) async =>
          switch (await writer.write(kind, body, previous: previous)) {
            Written(:final entry) || AlreadyRecorded(:final entry) => entry,
            // Everything the deck chief writes starts a chain of its own.
            NotTip(:final tip) => throw StateError('$kind: not tip, $tip is'),
            WriteRefused(:final refusal) => throw EntryRefused(kind, refusal),
            WriteFailed(:final why) => _stop(
              logbookUnavailable,
              '$kind failed: $why',
            ),
            Unanswered(:final why) => _stop(
              logbookUnavailable,
              '$kind unanswered: $why',
            ),
          },
      usersToHandOut: usersToHandOut,
      router: router,
      deliver: feeds.deliver,
      loopLimits: loopLimits,
      machine: machine,
      say: (line) => stdout.writeln(line),
    );
  } on EntryUnreadable catch (e) {
    _stop(unreadableEntry, '$e');
  } on EntryRefused catch (e) {
    _stop(badConfig, '$e');
  } on ReadFailure catch (e) {
    _stop(switch (e) {
      // The logbook never skips an entry it owes, so starting again meets it.
      ReadUnreadableEntry() => unreadableEntry,
      ReadUnreachable() || ReadFailed() => logbookUnavailable,
      // A subscription the logbook refuses is one it was not set up to take.
      ReadRefused() => badConfig,
      ReadBroken() => 1,
    }, 'reading the logbook: $e');
  }
  stderr.writeln('deck_chief: the logbook stream ended');
  exit(1);
}
