import 'dart:async';
import 'dart:math' show min;
import 'dart:typed_data';

import 'package:checked_json/checked_json.dart' show VouchedJsonValue;
import 'package:is_content_id/is_content_id.dart' show ObjectId;
import 'package:is_docking_station_entries/trajectory_followers.dart'
    show
        CallSettingsChosenRead,
        EventGoesOnTrajectory,
        EventJoinsMission,
        EventNotAdmittedRead,
        MissionEndedRead,
        NotADecision,
        OtherEntryUnreadable,
        RulesVersionRead,
        TrajectoryClosedRead,
        TrajectoryStarts,
        UnreadableEventOnTrajectory,
        UnreadableMissionEnd,
        UnreadableRulesVersion,
        UnreadableTrajectoryClose,
        UnreadableTrajectoryStart,
        VerdictGoesOnTrajectory,
        readForTrajectoryFollowers;
import 'package:is_flight_rules/is_flight_rules.dart'
    show RulesTable, RulesVersion, TrajectoryAddress, TrajectoryMakeup;
import 'package:is_logbook_client/is_logbook_client.dart'
    show CaughtUp, Entry, Subscribed;
import 'package:is_logbook_vocabulary/is_logbook_vocabulary.dart'
    show
        Kind,
        RefusedHole,
        RefusedMissionEnded,
        RefusedTrajectoryClosed,
        SenderWritableKind,
        WriteRefusal;
import 'package:is_account_vocabulary/is_account_vocabulary.dart' show Account;
import 'package:is_trajectory_os_user_vocabulary/is_trajectory_os_user_vocabulary.dart'
    show LoopUser, Suit;
import 'package:is_node_vocabulary/is_node_vocabulary.dart'
    show EntryId, MissionId, TrajectoryId;
import 'package:is_tool_definition_vocabulary/is_tool_definition_vocabulary.dart'
    show ProposalCheck;
import 'package:is_deck_chief_entries/is_deck_chief_entries.dart'
    show
        HoldingNewStarts,
        RefusedAtStart,
        TrajectoryStoppedAtUnreadableEntry,
        UsersAssignedToTrajectory,
        WaitingToStart;

import 'kinds_the_deck_chief_reads.dart';
import 'loop_limit_per_model_account.dart';
import 'starts_and_stops_trajectory_processes.dart';
import 'trajectory_router.dart';
import 'users_to_hand_out.dart';

/// A live trajectory as its start admitted it, with the accounts the newest
/// rules version could let its calls go as.
typedef _Started = ({
  MissionId mission,
  TrajectoryMakeup makeup,
  TrajectoryAddress at,
  Set<Account> accounts,
});

/// Runs until [subscribe]'s stream ends. Reads every entry of
/// [kindsTheDeckChiefReads] from the logbook's start; once caught up, brings up each live trajectory in the
/// logbook's order, then each new one. Bringing one up hands it a loop user
/// and a suit from [usersToHandOut], records that with [send], opens the
/// suit's programs and starts its loop, skipping whatever is already done.
///
/// A trajectory waits, recorded once as `waiting-to-start`, when no users are
/// free, or when the newest rules version could let its calls go as a
/// account that [loopLimits] sets no limit for, or one whose limit is reached
/// by trajectories that have users and could go as it. Could, not do: a
/// trajectory may switch to any account the rules allow it. A new rules
/// version recounts every live trajectory and brings up whoever waits; it
/// never stops a loop. A mission's end stops its loops, and a trajectory's
/// close stops its own; either frees the users and brings up whoever waits,
/// oldest first.
///
/// A start whose makeup it cannot read is refused, recorded once as
/// `refused-at-start`, and never brought up. While the newest rules version is
/// one it cannot read, recorded once as `holding-new-starts`, no trajectory is
/// handed users; those that have them run on.
///
/// A trajectory with an event it cannot read is stopped: its loop and
/// programs, never to run again, while its users stay held until it is closed.
/// That is recorded once as `trajectory-stopped-at-unreadable-entry`, when both
/// have stopped. One that had no users yet is refused instead, as for a start.
/// A close or a mission's end it cannot read, but whose trajectory or mission
/// it can, is taken as the close or the end. An event or a close naming a
/// trajectory the logbook never started throws [EntryUnreadable], as does any
/// other entry it cannot read.
///
/// A step the machine refuses is tried again, through [schedule], after a
/// wait that doubles from 2s to a minute, for as long as the trajectory is
/// live. A try waits its turn behind the logbook's entries.
///
/// Entries on a live trajectory's chain are kept in [router]; once caught
/// up, each is also handed to [deliver]. [send] throws [EntryRefused] for an
/// entry the logbook refuses.
Future<void> runDeckChief({
  required Stream<Subscribed> Function(Set<Kind> kinds) subscribe,
  required Future<ObjectId> Function(
    SenderWritableKind kind,
    ObjectId? previous,
    Uint8List body,
  )
  send,
  required UsersToHandOut usersToHandOut,
  required TrajectoryRouter router,
  required void Function(TrajectoryId trajectory, Entry entry) deliver,
  required LoopLimitPerModelAccount loopLimits,
  required StartsAndStopsTrajectoryProcesses machine,
  required void Function(String line) say,
  void Function(Duration after, void Function() then) schedule = _later,
}) async {
  final started = <TrajectoryId, _Started>{};
  final waiting = <TrajectoryId>{};
  RulesVersion? rules;
  // The newest rules version, while it is one this version cannot read.
  EntryId? unreadableRules;
  final holdsRecorded = <EntryId>{};
  // Each open trajectory whose start could not be read.
  final unreadableStarts =
      <TrajectoryId, ({ObjectId start, MissionId mission})>{};
  final refusalsRecorded = <TrajectoryId>{};
  // The first event it could not read on each open trajectory that has one,
  // or that a recorded stop names.
  final unreadableEvents = <TrajectoryId, EntryId>{};
  // Those whose stop is recorded, needs no record, or was given up on.
  final stopsSettled = <TrajectoryId>{};
  // Every trajectory the logbook has started, over or not.
  final trajectoriesStarted = <TrajectoryId>{};
  // The logbook's items and the tries again, taken one at a time.
  late final StreamController<Future<void> Function()> lane;

  /// Whether [trajectory]'s loop and programs have stopped for good.
  bool stoppedForGood(TrajectoryId trajectory) {
    if (!unreadableEvents.containsKey(trajectory)) return false;
    final (:loopUsers, :suits) = usersToHandOut.notYetStopped;
    return switch (usersToHandOut.of(trajectory)) {
      null => true,
      (final users, _) =>
        !loopUsers.contains(users.loopUser) && !suits.contains(users.suit),
    };
  }

  // One stopped for good makes no more calls, so it takes no place.
  int holdingUsers(Account account) => started.entries
      .where((s) => s.value.accounts.contains(account))
      .where((s) => usersToHandOut.of(s.key) != null)
      .where((s) => !stoppedForGood(s.key))
      .length;

  /// [entry] is an event on [trajectory] it cannot read. Its loop is handed
  /// nothing more, even while it is still stopping: it would act on what
  /// follows without knowing what it missed.
  void unreadableOn(TrajectoryId trajectory, EntryId entry) {
    if (unreadableEvents.containsKey(trajectory)) return;
    unreadableEvents[trajectory] = entry;
    router.ended(trajectory);
  }

  void forget(TrajectoryId trajectory) {
    router.ended(trajectory);
    waiting.remove(trajectory);
    started.remove(trajectory);
    unreadableEvents.remove(trajectory);
  }

  Future<void> wait(TrajectoryId trajectory, String why) async {
    if (!waiting.add(trajectory)) return;
    say('${trajectory.hex}: waiting to start: $why');
    await send(WaitingToStart.kind, null, WaitingToStart(trajectory).toBody());
  }

  Future<void> refuse(TrajectoryId trajectory, String why) async {
    if (!refusalsRecorded.add(trajectory)) return;
    say('${trajectory.hex}: refused at start: $why');
    await send(RefusedAtStart.kind, null, RefusedAtStart(trajectory).toBody());
  }

  Future<void> hold(EntryId version) async {
    if (!holdsRecorded.add(version)) return;
    say('holding new starts: cannot read rules version ${version.hex}');
    await send(HoldingNewStarts.kind, null, HoldingNewStarts(version).toBody());
  }

  /// False when the machine refused a step, so trying again may help.
  Future<bool> bringUp(TrajectoryId trajectory, _Started start) async {
    if (unreadableEvents.containsKey(trajectory)) return true;
    var held = usersToHandOut.of(trajectory);
    if (held == null) {
      if (unreadableRules != null) {
        await wait(trajectory, 'the newest rules version cannot be read');
        return true;
      }
      for (final account in start.accounts) {
        switch (loopLimits.of(account)) {
          case null:
            await wait(trajectory, 'no loop limit is set for $account');
            return true;
          case final limit when holdingUsers(account) >= limit:
            await wait(trajectory, '$account is at its limit of $limit');
            return true;
        }
      }
      final UsersAssignedToTrajectory? users;
      try {
        users = await usersToHandOut.ready(trajectory, start.mission);
      } on StartOrStopFailed catch (e) {
        say('${trajectory.hex}: no users made ready: ${e.why}');
        return false;
      }
      if (users == null) {
        final (:loopUsers, :suits) = usersToHandOut.notYetStopped;
        await wait(
          trajectory,
          loopUsers.isEmpty && suits.isEmpty
              ? 'no loop user or suit free'
              : 'no loop user or suit free; not yet stopped: '
                    '${[...loopUsers, ...suits].join(', ')}',
        );
        return true;
      }
      final root = await send(
        UsersAssignedToTrajectory.kind,
        null,
        users.toBody(),
      );
      if (!usersToHandOut.take(users, root)) {
        throw StateError('${users.loopUser}: not taken after ready');
      }
      held = (users, root);
    }
    final (users, _) = held;
    try {
      await machine.openSuitPrograms(users.suit, start.makeup.programsNetwork);
    } on StartOrStopFailed catch (e) {
      say('${trajectory.hex}: its programs cannot run: ${e.why}');
      return false;
    }
    try {
      await machine.startTrajectoryLoop(users.loopUser);
    } on StartOrStopFailed catch (e) {
      say('${trajectory.hex}: its loop did not start: ${e.why}');
      return false;
    }
    return true;
  }

  final tries = <TrajectoryId, int>{};
  final tryPending = <TrajectoryId>{};

  // Brings [trajectory] up again once the wait is over and the lane reaches
  // it, unless a try is already pending or the trajectory has gone.
  void retry(TrajectoryId trajectory) {
    if (!tryPending.add(trajectory)) return;
    final tried = tries[trajectory] = (tries[trajectory] ?? 0) + 1;
    final after = Duration(seconds: min(1 << min(tried, 6), 60));
    say('${trajectory.hex}: trying again in ${after.inSeconds}s');
    schedule(after, () {
      if (lane.isClosed) return;
      lane.add(() async {
        tryPending.remove(trajectory);
        final done = switch (started[trajectory]) {
          final start? => await bringUp(trajectory, start),
          null => true,
        };
        if (done) {
          tries.remove(trajectory);
        } else {
          retry(trajectory);
        }
      });
    });
  }

  /// Brings up every live trajectory with no users, oldest first.
  Future<void> bringUpWaiting() async {
    for (final MapEntry(key: trajectory, value: start)
        in started.entries.toList()) {
      if (usersToHandOut.of(trajectory) == null &&
          !await bringUp(trajectory, start)) {
        retry(trajectory);
      }
    }
  }

  /// Stops each of [loopUsers]' loops and closes each of [suits]' programs,
  /// recording which did not, so none is handed out while still running.
  Future<void> stopEach(
    Iterable<LoopUser> loopUsers,
    Iterable<Suit> suits,
  ) async {
    for (final user in loopUsers) {
      try {
        await machine.stopTrajectoryLoop(user);
        usersToHandOut.stopped(loopUser: user, done: true);
      } on StartOrStopFailed catch (e) {
        say('$user: did not stop: ${e.why}');
        usersToHandOut.stopped(loopUser: user, done: false);
      }
    }
    for (final suit in suits) {
      try {
        await machine.closeSuitPrograms(suit);
        usersToHandOut.stopped(suit: suit, done: true);
      } on StartOrStopFailed catch (e) {
        say('$suit: programs did not close: ${e.why}');
        usersToHandOut.stopped(suit: suit, done: false);
      }
    }
  }

  final recordTries = <TrajectoryId, int>{};
  final recordTryPending = <TrajectoryId>{};

  /// Records that [trajectory] was stopped, once its loop and programs have.
  /// The logbook refuses it while an entry before it is lost, which may never
  /// heal, so it is tried again only [_mostRecordTries] times.
  Future<void> recordStop(TrajectoryId trajectory) async {
    final unreadable = unreadableEvents[trajectory];
    final held = usersToHandOut.of(trajectory);
    if (unreadable == null ||
        held == null ||
        stopsSettled.contains(trajectory) ||
        recordTryPending.contains(trajectory) ||
        !stoppedForGood(trajectory)) {
      return;
    }
    final (_, root) = held;
    try {
      await send(
        TrajectoryStoppedAtUnreadableEntry.kind,
        null,
        TrajectoryStoppedAtUnreadableEntry(
          usersAssigned: EntryId.parse(root.hex)!, // same digest
          trajectory: trajectory,
          unreadable: unreadable,
        ).toBody(),
      );
      stopsSettled.add(trajectory);
    } on EntryRefused catch (e) {
      final refusal = e.refusal;
      if (refusal is RefusedTrajectoryClosed ||
          refusal is RefusedMissionEnded) {
        // It is over, which its close or its mission's end says next.
        stopsSettled.add(trajectory);
      } else if (refusal is RefusedHole) {
        final tried = recordTries[trajectory] =
            (recordTries[trajectory] ?? 0) + 1;
        if (tried > _mostRecordTries) {
          say('${trajectory.hex}: its stop is not recorded: ${refusal.why}');
          stopsSettled.add(trajectory);
          return;
        }
        recordTryPending.add(trajectory);
        schedule(Duration(seconds: min(1 << min(tried, 6), 60)), () {
          if (lane.isClosed) return;
          lane.add(() {
            recordTryPending.remove(trajectory);
            return recordStop(trajectory);
          });
        });
      } else {
        rethrow;
      }
    }
  }

  var stopTries = 0;
  var stopPending = false;

  // Stops again whatever did not stop, after a wait that doubles from 2s to a
  // minute, then brings up whoever waits.
  void retryStops() {
    final (:loopUsers, :suits) = usersToHandOut.notYetStopped;
    if (loopUsers.isEmpty && suits.isEmpty) {
      stopTries = 0;
      return;
    }
    if (stopPending) return;
    stopPending = true;
    final after = Duration(seconds: min(1 << min(++stopTries, 6), 60));
    say('stopping again in ${after.inSeconds}s');
    schedule(after, () {
      if (lane.isClosed) return;
      lane.add(() async {
        stopPending = false;
        final (:loopUsers, :suits) = usersToHandOut.notYetStopped;
        await stopEach(loopUsers, suits);
        for (final trajectory in unreadableEvents.keys.toList()) {
          await recordStop(trajectory);
        }
        retryStops();
        await bringUpWaiting();
      });
    });
  }

  /// Stops [trajectory], which has an event it cannot read, and records that;
  /// refuses it when it has no users.
  Future<void> stopAtUnreadableEvent(TrajectoryId trajectory) async {
    switch (usersToHandOut.of(trajectory)) {
      case null:
        forget(trajectory);
        await refuse(trajectory, 'an event on it cannot be read');
      case (final users, _):
        await stopEach([users.loopUser], [users.suit]);
        retryStops();
        await recordStop(trajectory);
    }
  }

  /// Stops and frees every trajectory [ending] picks, forgets it, and once
  /// caught up ([stop]) brings up whoever waits, oldest first. Users whose
  /// loop or programs did not stop are not handed out until they have.
  Future<void> release(
    bool Function(TrajectoryId trajectory, MissionId mission) ending, {
    required bool stop,
  }) async {
    final freed = [
      for (final (users, _) in usersToHandOut.live)
        if (ending(users.trajectory, users.mission)) users,
    ];
    if (stop) {
      await stopEach(
        [for (final users in freed) users.loopUser],
        [for (final users in freed) users.suit],
      );
    }
    for (final users in freed) {
      router.ended(users.trajectory);
      usersToHandOut.free(users.trajectory);
    }
    final gone = [
      for (final MapEntry(key: trajectory, value: start) in started.entries)
        if (ending(trajectory, start.mission)) trajectory,
    ];
    gone.forEach(forget);
    if (stop) {
      retryStops();
      await bringUpWaiting();
    }
  }

  EntryUnreadable notItsMission(
    ObjectId entry,
    UsersAssignedToTrajectory users,
    MissionId startedIn,
  ) => EntryUnreadable(
    entry,
    'assigns ${users.trajectory.hex} to mission ${users.mission.hex}, '
    'but it started in ${startedIn.hex}',
  );

  var caughtUp = false;
  Future<void> take(Subscribed item) async {
    switch (item) {
      case Entry(:final kind, :final id, :final body)
          when kind == UsersAssignedToTrajectory.kind:
        final users =
            UsersAssignedToTrajectory.parse(body) ??
            (throw EntryUnreadable(id, 'not users assigned to a trajectory'));
        // Its users stay held, so its close frees them; one still open once
        // caught up stops the deck chief.
        if (unreadableStarts[users.trajectory] case (
          :final mission,
          start: _,
        )) {
          if (users.mission != mission) throw notItsMission(id, users, mission);
          if (!usersToHandOut.take(users, id)) {
            throw EntryUnreadable(id, 'assigns users already handed out');
          }
          break;
        }
        // An assignment recorded after its trajectory closed holds nothing:
        // the close already freed whatever the trajectory held.
        final start = started[users.trajectory];
        if (start == null) break;
        if (users.mission != start.mission) {
          throw notItsMission(id, users, start.mission);
        }
        if (!usersToHandOut.take(users, id)) {
          throw EntryUnreadable(
            id,
            'assigns ${users.loopUser} and ${users.suit}, which this box '
            'does not hand out or has already handed out',
          );
        }
        if (unreadableEvents.containsKey(users.trajectory)) break;
        router.rooted(users.trajectory, item);
        if (caughtUp) deliver(users.trajectory, item);
      case Entry(:final kind, :final id, :final body)
          when kind == WaitingToStart.kind:
        waiting.add(
          (WaitingToStart.parse(body) ??
                  (throw EntryUnreadable(id, 'not waiting to start')))
              .trajectory,
        );
      case Entry(:final kind, :final id, :final body)
          when kind == RefusedAtStart.kind:
        final RefusedAtStart(:trajectory) =
            RefusedAtStart.parse(body) ??
            (throw EntryUnreadable(id, 'not a refusal at start'));
        refusalsRecorded.add(trajectory);
        // A refusal stands even if this version can read the start.
        forget(trajectory);
      case Entry(:final kind, :final id, :final body)
          when kind == TrajectoryStoppedAtUnreadableEntry.kind:
        final TrajectoryStoppedAtUnreadableEntry(:trajectory, :unreadable) =
            TrajectoryStoppedAtUnreadableEntry.parse(body) ??
            (throw EntryUnreadable(id, 'not a stop at an unreadable entry'));
        stopsSettled.add(trajectory);
        // A stop stands even if this version can read the event.
        if (started.containsKey(trajectory)) {
          unreadableOn(trajectory, unreadable);
        }
      case Entry(:final kind, :final id, :final body)
          when kind == HoldingNewStarts.kind:
        holdsRecorded.add(
          (HoldingNewStarts.parse(body) ??
                  (throw EntryUnreadable(id, 'not holding new starts')))
              .rulesVersion,
        );
      case Entry(:final id, :final entryId, recorded: final bytes):
        switch (readForTrajectoryFollowers(
          bytes,
          logbookId: id,
          // Only the docking station can write an admission, and it copies the
          // makeup from the operator's file, so no sender wrote any of it. The
          // flight director checks each proposal when the model calls the tool.
          trajectoryMakeup: (json) => TrajectoryMakeup.fromJson(
            VouchedJsonValue.notWrittenBySender(json),
            check: ProposalCheck.none,
          ),
          rulesTable: RulesTable.fromJson,
        )) {
          // A settings choice is the flight director's to judge; it is routed
          // as any entry that is no decision.
          case NotADecision() || CallSettingsChosenRead():
            if (router.route(item) case final trajectory? when caughtUp) {
              deliver(trajectory, item);
            }
          case RulesVersionRead(:final version, :final table):
            final newest = rules = RulesVersion(version, table);
            unreadableRules = null;
            for (final MapEntry(key: trajectory, value: start)
                in started.entries.toList()) {
              started[trajectory] = (
                mission: start.mission,
                makeup: start.makeup,
                at: start.at,
                accounts: newest.accountsCallsCouldGoAs(start.at),
              );
            }
            if (caughtUp) await bringUpWaiting();
          case TrajectoryStarts(
            :final trajectory,
            :final mission,
            :final trajectoryMakeup,
            :final address,
            :final containingAddress,
            :final postEndpoint,
          ):
            // The docking station writes a rules version before it admits
            // anything, so a start before one is not one it wrote.
            final newest = rules;
            if (newest == null && unreadableRules == null) {
              throw EntryUnreadable(
                id,
                'starts a trajectory before any rules version',
              );
            }
            final at = (
              address: address,
              containingAddress: containingAddress,
              postEndpoint: postEndpoint,
            );
            final start = (
              mission: mission,
              makeup: trajectoryMakeup,
              at: at,
              // Counted again at the next version this can read, before
              // which it is handed no users.
              accounts: newest?.accountsCallsCouldGoAs(at) ?? const {},
            );
            started[trajectory] = start;
            trajectoriesStarted.add(trajectory);
            router.started(trajectory, item);
            if (caughtUp && !await bringUp(trajectory, start)) {
              retry(trajectory);
            }
          case EventGoesOnTrajectory(:final trajectory) ||
              VerdictGoesOnTrajectory(:final trajectory):
            if (router.placed(trajectory, item) && caughtUp) {
              deliver(trajectory, item);
            }
          case MissionEndedRead(:final mission):
            unreadableStarts.removeWhere((_, s) => s.mission == mission);
            await release((_, m) => m == mission, stop: caughtUp);
          case TrajectoryClosedRead(:final trajectory):
            unreadableStarts.remove(trajectory);
            await release((t, _) => t == trajectory, stop: caughtUp);
          // Neither starts a trajectory nor joins one, so no loop is handed it.
          case EventJoinsMission():
          case EventNotAdmittedRead():
            break;
          case UnreadableTrajectoryStart(
            :final trajectory,
            :final mission,
            :final why,
          ):
            say('${trajectory.hex}: cannot read its start: ${why.message}');
            unreadableStarts[trajectory] = (start: id, mission: mission);
            trajectoriesStarted.add(trajectory);
            if (caughtUp) await refuse(trajectory, _startCannotBeRead);
          case UnreadableEventOnTrajectory(:final trajectory, :final why):
            if (!trajectoriesStarted.contains(trajectory)) {
              throw EntryUnreadable(id, why.message);
            }
            // Over, refused, or about to be.
            if (!started.containsKey(trajectory)) break;
            say(
              '${trajectory.hex}: cannot read its event ${id.hex}: '
              '${why.message}',
            );
            if (unreadableEvents.containsKey(trajectory)) break;
            unreadableOn(trajectory, entryId);
            if (caughtUp) {
              await stopAtUnreadableEvent(trajectory);
              // It may have left a place under an account's limit.
              await bringUpWaiting();
            }
          case UnreadableTrajectoryClose(:final trajectory, :final why):
            if (!trajectoriesStarted.contains(trajectory)) {
              throw EntryUnreadable(id, why.message);
            }
            say(
              '${trajectory.hex}: closed by ${id.hex}, the rest of which '
              'cannot be read: ${why.message}',
            );
            unreadableStarts.remove(trajectory);
            await release((t, _) => t == trajectory, stop: caughtUp);
          case UnreadableMissionEnd(:final mission, :final why):
            say(
              'mission ${mission.hex}: ended by ${id.hex}, the rest of which '
              'cannot be read: ${why.message}',
            );
            unreadableStarts.removeWhere((_, s) => s.mission == mission);
            await release((_, m) => m == mission, stop: caughtUp);
          case UnreadableRulesVersion(:final why):
            say('cannot read rules version ${id.hex}: ${why.message}');
            final version = unreadableRules = entryId;
            if (caughtUp) await hold(version);
          case OtherEntryUnreadable(:final why):
            throw EntryUnreadable(id, why.message);
        }
      case CaughtUp():
        caughtUp = true;
        // Checked for them all before any is refused, so a version that stops
        // here has refused none, and one that can read them still may.
        for (final MapEntry(key: trajectory, value: (:start, mission: _))
            in unreadableStarts.entries) {
          if (usersToHandOut.of(trajectory) != null) {
            throw EntryUnreadable(start, 'starts a trajectory that has users');
          }
        }
        for (final trajectory in unreadableStarts.keys.toList()) {
          await refuse(trajectory, _startCannotBeRead);
        }
        if (unreadableRules case final version?) await hold(version);
        // A trajectory closed while the deck chief was down was freed in the
        // replay without its loop stopped, so nothing unheld may run on.
        final (:loopUsers, :suits) = usersToHandOut.unheld;
        await stopEach(loopUsers, suits);
        retryStops();
        for (final trajectory in unreadableEvents.keys.toList()) {
          await stopAtUnreadableEvent(trajectory);
        }
        for (final MapEntry(key: trajectory, value: start)
            in started.entries.toList()) {
          if (!await bringUp(trajectory, start)) retry(trajectory);
        }
    }
  }

  late final StreamSubscription<Subscribed> logbook;
  lane = StreamController(
    onListen: () => logbook = subscribe(kindsTheDeckChiefReads).listen(
      (item) => lane.add(() => take(item)),
      onError: lane.addError,
      onDone: lane.close,
    ),
    onPause: () => logbook.pause(),
    onResume: () => logbook.resume(),
    onCancel: () => logbook.cancel(),
  );
  await for (final work in lane.stream) {
    await work();
  }
}

void _later(Duration after, void Function() then) => Timer(after, then);

const _startCannotBeRead = 'its start cannot be read';

/// About six minutes of trying.
const _mostRecordTries = 10;

/// The logbook refused an entry of [kind], for [refusal].
final class EntryRefused implements Exception {
  const EntryRefused(this.kind, this.refusal);

  final Kind kind;
  final WriteRefusal refusal;

  @override
  String toString() => '${kind.name} refused: ${refusal.why}';
}

/// An entry the deck chief cannot read, such as one written under rules
/// this version no longer reads. Reading the logbook again meets it again.
final class EntryUnreadable implements Exception {
  const EntryUnreadable(this.entry, this.why);

  final ObjectId entry;
  final String why;

  @override
  String toString() => 'cannot read ${entry.hex}: $why';
}
