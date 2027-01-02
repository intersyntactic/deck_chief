// The deck chief against a real logbook service, whose sender table lets it
// read only the kinds it says it reads.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:checked_json/checked_json.dart' show JsonObject;
import 'package:is_agent_loop_entries/is_agent_loop_entries.dart'
    show ActionProposedByAgentLoop;
import 'package:is_account_vocabulary/is_account_vocabulary.dart' show Account;
import 'package:is_content_id/is_content_id.dart' show ObjectId;
import 'package:is_conversation_vocabulary/is_conversation_vocabulary.dart'
    show
        AddressInExternalSystem,
        ConversationKind,
        ReceivedText,
        SourceMessageId,
        UserSaid;
import 'package:is_deck_chief_entries/is_deck_chief_entries.dart'
    show
        TrajectoryStoppedAtUnreadableEntry,
        UsersAssignedToTrajectory,
        WaitingToStart;
import 'package:is_deck_chief_service/is_deck_chief_service.dart';
import 'package:is_docking_station_entries/is_docking_station_entries.dart'
    show
        DockingStationEntryKind,
        SaidStartsTrajectory,
        StartsMission,
        encodeDecision;
import 'package:is_flight_rules/is_flight_rules.dart'
    show AskWhetherToGoOnText, ProgramsNetwork, RulesTable, TrajectoryMakeup;
import 'package:is_logbook_client/is_logbook_client.dart';
import 'package:is_logbook_service/is_logbook_service.dart'
    show LogbookService, SenderTable;
import 'package:is_logbook_vocabulary/is_logbook_vocabulary.dart';
import 'package:is_model_vocabulary/is_model_vocabulary.dart'
    show ModelAndAccount, ModelName;
import 'package:is_node_vocabulary/is_node_vocabulary.dart'
    show ActorId, DecidedBy, PersonAccounts, TrajectoryId;
import 'package:is_relayed_event_vocabulary/is_relayed_event_vocabulary.dart'
    show EventKey, MessageSaid, WhetherForTheAgent, WhetherSaidByAPerson;
import 'package:is_trajectory_os_user_vocabulary/is_trajectory_os_user_vocabulary.dart'
    show Agency, LoopUser, Suit;
import 'package:test/test.dart';

void main() {
  final uid = Process.runSync('id', ['-u']).stdout.toString().trim();
  late Directory tmp;
  late LogbookService service;
  late LogbookReader reader;
  late LogbookWriter writer;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('deck_chief');
    // This test's one user stands in for every program that writes, and
    // reads what the deck chief may.
    final writes = [
      for (final kind in [
        DockingStationEntryKind.rulesVersion,
        DockingStationEntryKind.eventAdmittedToMission,
        UsersAssignedToTrajectory.kind,
        WaitingToStart.kind,
        TrajectoryStoppedAtUnreadableEntry.kind,
        ActionProposedByAgentLoop.kind,
        Kind.flightDirectorDecisionOnAction,
      ])
        kind.name,
    ];
    final reads = [for (final kind in kindsTheDeckChiefReads) kind.name];
    service = await LogbookService.start(
      await Directory('${tmp.path}/record').create(),
      SenderTable.parse(
        utf8.encode(
          '$uid ${writes.join(' ')}\n'
          'reads: $uid ${reads.join(' ')}\n'
          'attaches-as: ${TrajectoryStoppedAtUnreadableEntry.kind.name} '
          '$uid\n',
        ),
      ),
      File('${tmp.path}/write.sock'),
      readSocket: File('${tmp.path}/read.sock'),
      // The loop user is this test's, so it can write as the loop.
      uidOf: (user) =>
          UserId.parse(user == 'hart-loop-1' ? int.parse(uid) : 64001),
    );
    reader = LogbookReader('${tmp.path}/read.sock');
    writer = LogbookWriter('${tmp.path}/write.sock');
  });

  tearDown(() async {
    await service.close();
    await tmp.delete(recursive: true);
  });

  Future<ObjectId> write(
    SenderWritableKind kind,
    Uint8List body, {
    ObjectId? previous,
  }) async => switch (await writer.write(kind, body, previous: previous)) {
    Written(:final entry) || AlreadyRecorded(:final entry) => entry,
    final other => fail('$kind: $other'),
  };

  Uint8List json(JsonObject object) => utf8.encode(jsonEncode(object));

  // A rules version, and the admission that starts a trajectory under it.
  Future<ObjectId> admitATrajectory() async {
    await write(
      DockingStationEntryKind.rulesVersion,
      json(
        RulesTable.of(
          startingModel: ModelAndAccount(
            account: Account.parse('team')!,
            model: ModelName.parse('m')!,
          ),
          askWhetherToGoOn: AskWhetherToGoOnText.parse(
            'Go on for ${AskWhetherToGoOnText.placeholder} more rounds?',
          )!,
          people: PersonAccounts.of(const {}),
          rules: const [],
        )!.toJson(),
      ),
    );
    final (admittedKind, admission) = encodeDecision(
      SaidStartsTrajectory(
        ObjectId.parse('1' * 64)!,
        by: DecidedBy.rules,
        translatedEvent: MessageSaid(
          addressInExternalSystem: AddressInExternalSystem.parse(
            'teams:19:x;messageid=1',
          )!,
          containingAddress: AddressInExternalSystem.parse('teams:19:x')!,
          addressedTo: null,
          postEndpoint: null,
          key: EventKey.parse('message:1')!,
          node: UserSaid(
            author: ActorId.parse('teams:t/p')!,
            source: SourceMessageId.parse('19:x;messageid=1|1')!,
            text: ReceivedText.withBadCharactersReplaced('hi'),
          ),
          conversationKind: ConversationKind.groupChat,
          forTheAgent: WhetherForTheAgent.mentionsTheAgent,
          byAPerson: WhetherSaidByAPerson.saidByAPerson,
        ),
        mission: const StartsMission(),
        trajectoryMakeup: JsonObject.decode(
          jsonEncode(
            TrajectoryMakeup.of(
              programsNetwork: ProgramsNetwork.noNetworkOfTheirOwn,
              programsItMayRun: const [],
              programsItNeeds: const [],
              givenTools: const [],
            )!.toJson(),
          ),
        ),
      ),
    );
    return write(admittedKind, admission);
  }

  test('brings up an admitted trajectory and feeds its loop its own proposal, '
      "and is never sent the flight director's decision on it", () async {
    final admitted = await admitATrajectory();

    final machine = _LoopStarted();
    final received = <Kind>[];
    final fed = StreamController<(TrajectoryId, Entry)>();
    final feed = StreamIterator(fed.stream);
    final ended = runDeckChief(
      subscribe: (kinds) => reader.subscribe(kinds: kinds).map((item) {
        if (item case Entry(:final kind)) received.add(kind);
        return item;
      }),
      send: (kind, previous, body) => write(kind, body, previous: previous),
      usersToHandOut: NumberedUsersBox(
        agency: Agency.parse('hart')!,
        loopUsersAndSuitsEach: 1,
        wipeSuit: (_) async {},
      ),
      router: TrajectoryRouter(),
      deliver: (trajectory, entry) => fed.add((trajectory, entry)),
      loopLimits: LoopLimitPerModelAccount.parse('team:1')!,
      machine: machine,
      say: printOnFailure,
    );
    // Closing the logbook at the end cuts the subscription off.
    unawaited(ended.then<void>((_) {}, onError: (Object _) {}));

    await machine.started.future;
    expect(await feed.moveNext(), isTrue);
    final (trajectory, root) = feed.current;
    expect(trajectory.hex, admitted.hex);
    expect(root.kind, UsersAssignedToTrajectory.kind);

    final first = await write(
      ActionProposedByAgentLoop.kind,
      utf8.encode('first'),
      previous: root.id,
    );
    expect(await feed.moveNext(), isTrue);
    expect(feed.current.$2.id, first);

    await write(
      Kind.flightDirectorDecisionOnAction,
      DecisionBody(
        first,
        AllowHead(
          DriverName.parse('web')!,
          DateTime.utc(2100),
          reads: const {},
        ),
        utf8.encode('a secret'),
      ).encode(),
    );
    final second = await write(
      ActionProposedByAgentLoop.kind,
      utf8.encode('second'),
      previous: first,
    );
    expect(await feed.moveNext(), isTrue);
    expect(
      feed.current.$2.id,
      second,
      reason: 'nothing came between the two proposals',
    );
    expect(received, isNot(contains(Kind.flightDirectorDecisionOnAction)));
    await feed.cancel();
  });

  test('records a stop attached to the trajectory, which an allow can then '
      'decide on', () async {
    final admitted = await admitATrajectory();
    final machine = _LoopStarted();
    final stop = Completer<ObjectId>();
    final ended = runDeckChief(
      subscribe: (kinds) => reader.subscribe(kinds: kinds),
      send: (kind, previous, body) async {
        final id = await write(kind, body, previous: previous);
        if (kind == TrajectoryStoppedAtUnreadableEntry.kind) stop.complete(id);
        return id;
      },
      usersToHandOut: NumberedUsersBox(
        agency: Agency.parse('hart')!,
        loopUsersAndSuitsEach: 1,
        wipeSuit: (_) async {},
      ),
      router: TrajectoryRouter(),
      deliver: (_, _) {},
      loopLimits: LoopLimitPerModelAccount.parse('team:1')!,
      machine: machine,
      say: printOnFailure,
    );
    // Closing the logbook at the end cuts the subscription off.
    unawaited(ended.then<void>((_) {}, onError: (Object _) {}));
    await machine.started.future;

    machine.stopped.clear(); // what ran before it started
    // An event on it, with no more than the logbook itself needs.
    await write(
      DockingStationEntryKind.eventAdmittedToMission,
      utf8.encode('{"event":"${'2' * 64}","trajectory":"${admitted.hex}"}'),
    );
    await write(
      Kind.flightDirectorDecisionOnAction,
      DecisionBody(
        await stop.future,
        AllowHead(
          DriverName.parse('web')!,
          DateTime.utc(2100),
          reads: const {},
        ),
        utf8.encode('tell the person'),
      ).encode(),
    );
    expect(machine.stopped, ['hart-loop-1', 'hart-suit-1']);
  });

  test('may not read the decisions its sender table leaves out', () async {
    await expectLater(
      reader.subscribe(kinds: {Kind.flightDirectorDecisionOnAction}),
      emitsError(isA<ReadRefused>()),
    );
  });
}

/// A machine where everything asked for works, which says when the loop has
/// started.
final class _LoopStarted implements StartsAndStopsTrajectoryProcesses {
  final started = Completer<void>();
  final stopped = <String>[];

  @override
  Future<void> openSuitPrograms(Suit suit, ProgramsNetwork network) async {}

  @override
  Future<void> closeSuitPrograms(Suit suit) async => stopped.add(suit.name);

  @override
  Future<void> startTrajectoryLoop(LoopUser user) async => started.complete();

  @override
  Future<void> stopTrajectoryLoop(LoopUser user) async =>
      stopped.add(user.name);
}
