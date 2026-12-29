// Each live trajectory's loop is handed its own entries once caught up, and
// nothing after its mission ends; a trajectory with no room waits to start,
// recorded once, until a mission's end makes room.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:checked_json/checked_json.dart' show JsonObject;
import 'package:is_content_id/is_content_id.dart' show ObjectId;
import 'package:is_agent_loop_entries/is_agent_loop_entries.dart'
    show ActionProposedByAgentLoop;
import 'package:is_docking_station_entries/is_docking_station_entries.dart'
    show
        AdmissionDecision,
        CallSettingsChosen,
        DockingStationEntryKind,
        JoinIntoMission,
        MissionEnded,
        OperatorName,
        RelayedEventUnreadable,
        SaidOnTrajectory,
        SaidStartsTrajectory,
        ShownMessageJudgedOnTrajectory,
        StartsMission,
        TrajectoryClosedBecausePersonAsked,
        TrajectoryClosedByOperator,
        encodeDecision;
import 'package:is_conversation_vocabulary/is_conversation_vocabulary.dart'
    show
        AddressInExternalSystem,
        ApprovalCardSecret,
        CardButton,
        ConversationKind,
        ReceivedText,
        ServerAssignedMessageId,
        SourceMessageId,
        UserSaid;
import 'package:is_relayed_event_vocabulary/is_relayed_event_vocabulary.dart'
    show
        ActorsJoinedAddress,
        ChosenInDialog,
        EventKey,
        MessageSaid,
        PersonAskedToCloseTrajectory,
        ShownMessageJudged,
        WhetherForTheAgent,
        WhetherSaidByAPerson;
import 'package:is_flight_rules/is_flight_rules.dart'
    show
        AnyEffort,
        AnyModel,
        AskWhetherToGoOnText,
        AtTrajectoryAddress,
        MayChooseCallSettings,
        Person,
        ProgramsNetwork,
        RulesTable,
        TrajectoryMakeup;
import 'package:is_logbook_client/is_logbook_client.dart'
    show CaughtUp, Entry, Subscribed;
import 'package:is_logbook_vocabulary/is_logbook_vocabulary.dart'
    show
        Kind,
        RefusalWithoutDetail,
        RefusedHole,
        RefusedMissionEnded,
        RefusedTrajectoryClosed,
        RefusedWithoutDetail,
        WriteRefusal;
import 'package:is_model_vocabulary/is_model_vocabulary.dart'
    show Effort, ModelAndAccount, ModelName, ModelTextPiece, ModelTextRetracted;
import 'package:is_account_vocabulary/is_account_vocabulary.dart' show Account;
import 'package:is_deck_chief_service/is_deck_chief_service.dart';
import 'package:is_trajectory_os_user_vocabulary/is_trajectory_os_user_vocabulary.dart'
    show Agency, LoopUser, OneUser, Suit;
import 'package:is_node_vocabulary/is_node_vocabulary.dart'
    show
        ActorId,
        DecidedBy,
        MissionId,
        PersonAccounts,
        PersonName,
        RuleName,
        TrajectoryId;
import 'package:is_deck_chief_entries/is_deck_chief_entries.dart'
    show
        HoldingNewStarts,
        RefusedAtStart,
        TrajectoryStoppedAtUnreadableEntry,
        UsersAssignedToTrajectory,
        WaitingToStart;
import 'package:test/test.dart';

void main() {
  // A kind a loop writes and reads back.
  final turn = ActionProposedByAgentLoop.kind;
  Entry entry(
    Kind kind,
    ObjectId? previous,
    Uint8List body, {
    TrajectoryId? on,
  }) {
    final recorded = Uint8List.fromList([
      ...utf8.encode('${kind.name}\n${previous?.hex ?? '-'}\n'),
      ...body,
    ]);
    return Entry(
      id: ObjectId.of(recorded),
      kind: kind,
      previous: previous,
      trajectory: on,
      recorded: recorded,
    );
  }

  // [agency]'s loop-[n] and suit-[n], or root as both when [n] is null.
  Entry assigned(
    TrajectoryId trajectory,
    MissionId mission,
    int? n, {
    String agency = 'hart',
  }) => entry(
    UsersAssignedToTrajectory.kind,
    null,
    UsersAssignedToTrajectory(
      trajectory: trajectory,
      mission: mission,
      loopUser: n == null ? OneUser.root : LoopUser.parse('$agency-loop-$n')!,
      suit: n == null ? OneUser.root : Suit.parse('$agency-suit-$n')!,
    ).toBody(),
    on: trajectory,
  );

  Entry said(TrajectoryId on, ObjectId previous, String text) =>
      entry(turn, previous, Uint8List.fromList(utf8.encode(text)), on: on);

  // The thread of the admission numbered [n].
  String threadOf(int n) => 'teams:19:x;messageid=$n';

  // A rules version starting every trajectory's calls on [starting], and
  // letting the one [admitted] numbered n also choose each of [choices][n].
  Entry rulesVersion({
    String starting = 'team',
    Map<int, List<String>> choices = const {},
  }) {
    final nick = PersonName.parse('nick')!;
    final table = RulesTable.of(
      startingModel: ModelAndAccount(
        account: Account.parse(starting)!,
        model: ModelName.parse('m')!,
      ),
      askWhetherToGoOn: AskWhetherToGoOnText.parse(
        'Go on for ${AskWhetherToGoOnText.placeholder} more rounds?',
      )!,
      people: PersonAccounts.of({
        nick: {ActorId.parse('teams:t/p')!},
      }),
      rules: [
        for (final MapEntry(key: n, value: accounts) in choices.entries)
          for (final account in accounts)
            MayChooseCallSettings(
              name: RuleName.parse('choose-$account-$n')!,
              who: Person(nick),
              where: AtTrajectoryAddress(
                AddressInExternalSystem.parse(threadOf(n))!,
              ),
              account: Account.parse(account)!,
              models: const AnyModel(),
              effort: const AnyEffort(),
            ),
      ],
    )!;
    return entry(
      DockingStationEntryKind.rulesVersion,
      null,
      Uint8List.fromList(utf8.encode(jsonEncode(table.toJson()))),
    );
  }

  // A makeup with no programs and no given tools.
  final makeup = JsonObject.decode(
    jsonEncode(
      TrajectoryMakeup.of(
        programsNetwork: ProgramsNetwork.noNetworkOfTheirOwn,
        programsItMayRun: const [],
        programsItNeeds: const [],
        givenTools: const [],
      )!.toJson(),
    ),
  );

  final person = ActorId.parse('teams:t/p')!;
  final channel = AddressInExternalSystem.parse('teams:19:x')!;

  // The relayed event numbered [n]. [n] keeps each decision's bytes, and so
  // its ids, its own.
  ObjectId event(int n) =>
      ObjectId.parse(n.toRadixString(16).padLeft(64, '0'))!;

  // [decision] as the docking station writes it.
  Entry decided(AdmissionDecision decision) {
    final (kind, body) = encodeDecision(decision);
    return entry(kind, null, body);
  }

  // Something the person said in the thread [threadOf] names for [n].
  MessageSaid saidIn(int n) => MessageSaid(
    addressInExternalSystem: AddressInExternalSystem.parse(threadOf(n))!,
    containingAddress: channel,
    addressedTo: null,
    postEndpoint: null,
    key: EventKey.parse('message:$n')!,
    node: UserSaid(
      author: person,
      source: SourceMessageId.parse('19:x;messageid=$n|1')!,
      text: ReceivedText.withBadCharactersReplaced('hi'),
    ),
    conversationKind: ConversationKind.groupChat,
    forTheAgent: WhetherForTheAgent.mentionsTheAgent,
    byAPerson: WhetherSaidByAPerson.saidByAPerson,
  );

  // An admission that starts a mission and its first trajectory, in the
  // thread [threadOf] names, made up of [makeup] or [madeUpOf] when given.
  Entry admitted(int n, {JsonObject? madeUpOf}) => decided(
    SaidStartsTrajectory(
      event(n),
      by: DecidedBy.rules,
      translatedEvent: saidIn(n),
      mission: const StartsMission(),
      trajectoryMakeup: madeUpOf ?? makeup,
    ),
  );

  // Something said on [trajectory], numbered [n].
  Entry saidOn(int n, TrajectoryId trajectory) => decided(
    SaidOnTrajectory(
      event(n),
      by: DecidedBy.rules,
      translatedEvent: saidIn(n),
      trajectory: trajectory,
      startsTurn: true,
    ),
  );

  // The person pressing [button] on an approval card posted on [trajectory],
  // numbered [n].
  Entry pressedOn(int n, TrajectoryId trajectory, CardButton button) => decided(
    ShownMessageJudgedOnTrajectory(
      event(n),
      by: DecidedBy.rules,
      translatedEvent: ShownMessageJudged(
        addressInExternalSystem: AddressInExternalSystem.parse(threadOf(n))!,
        containingAddress: channel,
        addressedTo: null,
        postEndpoint: null,
        from: person,
        key: EventKey.parse('invoke:$n')!,
        to: ServerAssignedMessageId.parse('1700000000000')!,
        approvalCardSecretSha256: ApprovalCardSecret.parse('e' * 64)!.sha256,
        button: button,
      ),
      trajectory: trajectory,
    ),
  );

  // Someone joining the thread [mission] is in, numbered [n].
  Entry joined(int n, MissionId mission) => decided(
    JoinIntoMission(
      event(n),
      by: DecidedBy.rules,
      translatedEvent: ActorsJoinedAddress.of(
        addressInExternalSystem: channel,
        containingAddress: null,
        addressedTo: null,
        postEndpoint: null,
        from: null,
        key: EventKey.parse('join:$n')!,
        joiners: [ActorId.parse('teams:t/q')!],
      )!,
      mission: mission,
    ),
  );

  Entry notAdmitted() =>
      decided(RelayedEventUnreadable(event(0xf6), by: DecidedBy.rules));

  Entry ended(MissionId mission) =>
      decided(MissionEnded(event(0xe5), by: DecidedBy.rules, mission: mission));

  TrajectoryId trajectoryOf(Entry admitted) =>
      TrajectoryId.startedBy(admitted.entryId);
  MissionId missionOf(Entry admitted) => MissionId.startedBy(admitted.entryId);

  // A person's close of [admitted]'s trajectory, numbered [n].
  Entry closed(Entry admitted, int n) => decided(
    TrajectoryClosedBecausePersonAsked(
      event(0xc000 + n),
      by: DecidedBy.rules,
      translatedEvent: PersonAskedToCloseTrajectory(
        addressInExternalSystem: AddressInExternalSystem.parse(threadOf(n))!,
        containingAddress: channel,
        addressedTo: null,
        postEndpoint: null,
        from: person,
        key: EventKey.parse('invoke:$n')!,
        message: SourceMessageId.parse('19:x;messageid=$n|1')!,
        trajectory: trajectoryOf(admitted),
      ),
      trajectory: trajectoryOf(admitted),
      mission: missionOf(admitted),
    ),
  );

  // An operator's close of [admitted]'s trajectory, which names no event.
  Entry closedByOperator(Entry admitted) {
    final (kind, body) = encodeDecision(
      TrajectoryClosedByOperator(
        trajectory: trajectoryOf(admitted),
        mission: missionOf(admitted),
        operator: OperatorName.parse('nick')!,
        reason: 'stuck in a loop',
      ),
    );
    return entry(kind, null, body);
  }

  // A logbook that takes what the deck chief sends and hands it back on the
  // subscription.
  ({
    StreamController<Subscribed> logbook,
    List<Entry> sent,
    List<String> said,
    _Machine machine,
    TrajectoryRouter router,
    List<(TrajectoryId, Entry)> delivered,
    List<(Duration, void Function())> scheduled,
    Future<void> run,
  })
  // [users] loop users and as many suits, or root alone when [users] is
  // null. The logbook refuses the first stops recorded with [refuseStops].
  runner({
    required int? users,
    required String loopLimits,
    List<WriteRefusal> refuseStops = const [],
  }) {
    final refusals = [...refuseStops];
    final logbook = StreamController<Subscribed>();
    final sent = <Entry>[];
    final said = <String>[];
    final machine = _Machine();
    final delivered = <(TrajectoryId, Entry)>[];
    final scheduled = <(Duration, void Function())>[];
    final router = TrajectoryRouter();
    final run = runDeckChief(
      // As the logbook does, it sends only the kinds subscribed to.
      subscribe: (kinds) => logbook.stream.where(
        (item) => switch (item) {
          Entry(:final kind) => kinds.contains(kind),
          CaughtUp() => true,
        },
      ),
      send: (kind, previous, body) async {
        if (kind == TrajectoryStoppedAtUnreadableEntry.kind &&
            refusals.isNotEmpty) {
          throw EntryRefused(kind, refusals.removeAt(0));
        }
        final e = entry(kind, previous, body);
        sent.add(e);
        logbook.add(e);
        return e.id;
      },
      usersToHandOut: switch (users) {
        final size? => NumberedUsersBox(
          agency: Agency.parse('hart')!,
          loopUsersAndSuitsEach: size,
          wipeSuit: (suit) async => machine.calls.add('wipe $suit'),
        ),
        null => OneUserBox(),
      },
      router: router,
      deliver: (trajectory, entry) => delivered.add((trajectory, entry)),
      loopLimits: LoopLimitPerModelAccount.parse(loopLimits)!,
      machine: machine,
      say: said.add,
      schedule: (after, then) => scheduled.add((after, then)),
    );
    return (
      logbook: logbook,
      sent: sent,
      said: said,
      machine: machine,
      router: router,
      delivered: delivered,
      scheduled: scheduled,
      run: run,
    );
  }

  List<String> kindsOf(Iterable<Entry> entries) => [
    for (final e in entries) e.kind.name,
  ];

  test("once caught up, a trajectory's entries go to its loop, its history "
      "first, and none after its mission ends", () async {
    final l = runner(users: 2, loopLimits: 'team:4');
    final [pA, pB] = [admitted(1), admitted(2)];
    final mission = missionOf(pA);
    final a = trajectoryOf(pA);
    final b = trajectoryOf(pB);
    final rootA = assigned(a, mission, 1);
    final rootB = assigned(b, missionOf(pB), 2);
    final a1 = said(a, rootA.id, 'a1');
    l.logbook
      ..add(rulesVersion())
      ..add(pA)
      ..add(pB)
      ..add(rootA)
      ..add(rootB)
      ..add(a1)
      ..add(const CaughtUp(null));
    await pumpEventQueue();
    expect(l.delivered, isEmpty, reason: 'before caught up, history only');
    expect(l.router.history(a), [pA, rootA, a1]);
    l.machine.calls.clear();

    final a2 = said(a, a1.id, 'a2');
    final b1 = said(b, rootB.id, 'b1');
    l.logbook
      ..add(a2)
      ..add(b1)
      ..add(entry(turn, null, Uint8List(0)));
    await pumpEventQueue();
    expect(l.delivered, [(a, a2), (b, b1)]);

    l.logbook
      ..add(ended(mission))
      ..add(said(a, a2.id, 'late'));
    await pumpEventQueue();
    expect(l.delivered, hasLength(2), reason: 'nothing after the end');
    expect(l.router.history(a), isEmpty);
    expect(l.machine.calls, ['stop hart-loop-1', 'close hart-suit-1']);

    await l.logbook.close();
    await l.run;
  });

  test('an admission placed on a live trajectory goes to its loop; one on a '
      'trajectory not live, a join and a refusal go to none', () async {
    final l = runner(users: 1, loopLimits: 'team:4');
    final start = admitted(1);
    l.logbook
      ..add(rulesVersion())
      ..add(start)
      ..add(const CaughtUp(null));
    await pumpEventQueue();
    final trajectory = trajectoryOf(start);
    final followUp = saidOn(2, trajectory);
    final elsewhere = saidOn(3, TrajectoryId.parse('a7' * 32)!);
    final join = joined(4, missionOf(start));
    l.logbook
      ..add(followUp)
      ..add(elsewhere)
      ..add(join)
      ..add(notAdmitted());
    await pumpEventQueue();
    expect(l.delivered.last, (trajectory, followUp));
    expect(
      [for (final (_, e) in l.delivered) e.kind.name],
      ['users-assigned-to-trajectory', 'event-admitted-to-mission'],
    );
    expect(l.router.history(trajectory), [start, l.sent.single, followUp]);

    await l.logbook.close();
    await l.run;
  });

  test('a settings choice goes to no loop and stops nothing', () async {
    final l = runner(users: 1, loopLimits: 'team:4');
    final start = admitted(1);
    final choice = entry(
      DockingStationEntryKind.callSettingsChosen,
      null,
      Uint8List.fromList(
        utf8.encode(
          jsonEncode(
            CallSettingsChosen(
              event: event(0xc5),
              chooser: ActorId.parse('teams:t/p')!,
              settings: ModelAndAccount(
                account: Account.parse('team')!,
                model: ModelName.parse('m')!,
              ),
              effort: Effort.medium,
              how: const ChosenInDialog(),
            ).toJson(),
          ),
        ),
      ),
    );
    l.logbook
      ..add(rulesVersion())
      ..add(start)
      ..add(const CaughtUp(null))
      ..add(choice);
    await pumpEventQueue();
    final trajectory = trajectoryOf(start);
    final followUp = saidOn(2, trajectory);
    l.logbook.add(followUp);
    await pumpEventQueue();
    expect(l.delivered.last, (trajectory, followUp));
    expect(l.router.history(trajectory), [start, l.sent.single, followUp]);

    await l.logbook.close();
    await l.run;
  });

  for (final button in CardButton.values) {
    test('a press of ${button.wire} on an approval card goes to the loop of '
        'the trajectory it was posted on', () async {
      final l = runner(users: 1, loopLimits: 'team:4');
      final start = admitted(1);
      l.logbook
        ..add(rulesVersion())
        ..add(start)
        ..add(const CaughtUp(null));
      await pumpEventQueue();
      final trajectory = trajectoryOf(start);
      final press = pressedOn(2, trajectory, button);
      l.logbook.add(press);
      await pumpEventQueue();
      expect(l.delivered.last, (trajectory, press));

      await l.logbook.close();
      await l.run;
    });
  }

  test(
    "a flight director's decision and a model's streamed text, stamped "
    'with a live trajectory, reach neither its loop nor its history',
    () async {
      final l = runner(users: 1, loopLimits: 'team:4');
      final start = admitted(1);
      l.logbook
        ..add(rulesVersion())
        ..add(start)
        ..add(const CaughtUp(null));
      await pumpEventQueue();
      final trajectory = trajectoryOf(start);
      final before = l.router.history(trajectory);
      for (final kind in [
        Kind.flightDirectorDecisionOnAction,
        ModelTextPiece.kind,
        ModelTextRetracted.kind,
      ]) {
        l.logbook.add(entry(kind, null, Uint8List(0), on: trajectory));
      }
      await pumpEventQueue();
      expect(l.router.history(trajectory), before);
      expect(l.delivered, hasLength(1), reason: 'its users-assigned alone');

      await l.logbook.close();
      await l.run;
    },
  );

  test("a loop's entry holding characters JSON text may not is handed on as "
      'written, and stops nothing', () async {
    final l = runner(users: 1, loopLimits: 'team:4');
    final start = admitted(1);
    l.logbook
      ..add(rulesVersion())
      ..add(start)
      ..add(CaughtUp(start.id));
    await pumpEventQueue();
    final trajectory = trajectoryOf(start);
    final root = l.sent.single;

    final raw = said(trajectory, root.id, '{"text":"\u{FDD0}"}');
    final escaped = said(trajectory, raw.id, r'{"text":"\ud800"}');
    l.logbook
      ..add(raw)
      ..add(escaped);
    await pumpEventQueue();
    expect([for (final (_, e) in l.delivered) e], [root, raw, escaped]);

    await l.logbook.close();
    await l.run;
  });

  test("the logbook's records of who reads go to no loop and stop nothing, "
      'in the backlog and as the head it caught up to', () async {
    final l = runner(users: 1, loopLimits: 'team:4');
    Entry readRecord(String kind, String reader) => entry(
      Kind.read(kind)!,
      null,
      Uint8List.fromList(utf8.encode(jsonEncode({'reader': reader}))),
    );
    final start = admitted(1);
    final ours = readRecord('read-accepted', 'deck-chief');
    l.logbook
      ..add(readRecord('read-accepted', 'deck-chief'))
      ..add(rulesVersion())
      ..add(readRecord('read-refused', 'someone'))
      ..add(start)
      ..add(ours)
      ..add(CaughtUp(ours.id));
    await pumpEventQueue();
    final trajectory = trajectoryOf(start);
    expect(l.sent, hasLength(1), reason: 'the trajectory was brought up');

    l.logbook.add(readRecord('read-accepted', 'airlock'));
    final followUp = saidOn(2, trajectory);
    l.logbook.add(followUp);
    await pumpEventQueue();
    expect([for (final (_, e) in l.delivered) e], [l.sent.single, followUp]);
    expect(l.router.history(trajectory), [start, l.sent.single, followUp]);

    await l.logbook.close();
    await l.run;
  });

  test('after a restart, a loop whose trajectory closed while the deck chief '
      'was down is stopped once caught up, before its user is handed out '
      'again', () async {
    final l = runner(users: 1, loopLimits: 'team:4');
    final p1 = admitted(1);
    final p2 = admitted(2);
    l.logbook
      ..add(rulesVersion())
      ..add(p1)
      ..add(assigned(trajectoryOf(p1), missionOf(p1), 1))
      ..add(closed(p1, 1))
      ..add(p2)
      ..add(const CaughtUp(null));
    await pumpEventQueue();
    expect(l.machine.calls.take(2), ['stop hart-loop-1', 'close hart-suit-1']);
    expect(l.machine.calls.skip(2), [
      'wipe hart-suit-1',
      'open hart-suit-1 noNetworkOfTheirOwn',
      'start hart-loop-1',
    ]);
    expect(
      UsersAssignedToTrajectory.parse(l.sent.single.body)!.trajectory,
      trajectoryOf(p2),
    );

    await l.logbook.close();
    await l.run;
  });

  test('a Team-login trajectory past the limit, or one finding no user '
      'free, waits with no users, recorded once, until a mission ends; '
      'the oldest waiting starts first', () async {
    final l = runner(users: 3, loopLimits: 'team:2,other:9');
    final [p1, p2, p3, p4, p5] = [
      admitted(1),
      admitted(2),
      admitted(3),
      admitted(4),
      admitted(5),
    ];
    l.logbook
      ..add(
        rulesVersion(
          starting: 'other',
          choices: {
            1: ['team'],
            2: ['team'],
            3: ['team'],
          },
        ),
      )
      ..add(const CaughtUp(null))
      ..add(p1)
      ..add(p2)
      ..add(p3)
      ..add(p4)
      ..add(p5);
    await pumpEventQueue();
    expect(kindsOf(l.sent), [
      'users-assigned-to-trajectory',
      'users-assigned-to-trajectory',
      'waiting-to-start', // p3: the Team login is at its limit
      'users-assigned-to-trajectory', // p4: not on the Team login
      'waiting-to-start', // p5: no user free
    ]);
    expect(
      utf8.decode(l.sent[2].body),
      '{"trajectory":"${trajectoryOf(p3).hex}"}',
    );
    expect(l.sent[2].previous, isNull);
    final first = UsersAssignedToTrajectory.parse(l.sent[0].body)!;
    expect(first.trajectory, trajectoryOf(p1));
    expect(first.mission, missionOf(p1), reason: 'ids hash the bytes');
    expect(l.router.history(trajectoryOf(p1)).map((e) => e.id), [
      p1.id,
      l.sent[0].id,
    ], reason: 'the feed starts with the admission, then the root');
    expect(l.machine.calls.where((c) => c.startsWith('start')), [
      'start hart-loop-1',
      'start hart-loop-2',
      'start hart-loop-3',
    ]);

    l.logbook.add(ended(missionOf(p1)));
    await pumpEventQueue();
    expect(kindsOf(l.sent.skip(5)), ['users-assigned-to-trajectory']);
    expect(
      UsersAssignedToTrajectory.parse(l.sent[5].body)!.trajectory,
      trajectoryOf(p3),
    );
    expect(l.machine.calls.skip(15), [
      'stop hart-loop-1',
      'close hart-suit-1',
      'wipe hart-suit-1',
      'open hart-suit-1 noNetworkOfTheirOwn',
      'start hart-loop-1',
    ]);

    await l.logbook.close();
    await l.run;
  });

  test('a restart reads who is waiting from the logbook, and does not '
      'record it again', () async {
    final l = runner(users: 3, loopLimits: 'team:1');
    final [p1, p2] = [admitted(1), admitted(2)];
    l.logbook
      ..add(rulesVersion())
      ..add(p1)
      ..add(p2)
      ..add(
        entry(
          WaitingToStart.kind,
          null,
          Uint8List.fromList(
            utf8.encode('{"trajectory":"${trajectoryOf(p2).hex}"}'),
          ),
        ),
      )
      ..add(const CaughtUp(null));
    await pumpEventQueue();
    expect(kindsOf(l.sent), ['users-assigned-to-trajectory']);
    expect(l.said, isEmpty);

    await l.logbook.close();
    await l.run;
  });

  test('each account has its own limit; a trajectory holds a place under '
      'every account its rules allow, and waits on one with no limit '
      'set', () async {
    final l = runner(users: 5, loopLimits: 'claude:1,chatgpt:1,start:9');
    final [p1, p2, p3, p4, p5] = [
      admitted(1),
      admitted(2),
      admitted(3),
      admitted(4),
      admitted(5),
    ];
    l.logbook
      ..add(
        rulesVersion(
          starting: 'start',
          choices: {
            1: ['claude'],
            2: ['chatgpt'],
            3: ['claude'],
            4: ['claude', 'chatgpt'],
            5: ['other'],
          },
        ),
      )
      ..add(const CaughtUp(null))
      ..add(p1)
      ..add(p2)
      ..add(p3)
      ..add(p4)
      ..add(p5);
    await pumpEventQueue();
    expect(kindsOf(l.sent), [
      'users-assigned-to-trajectory',
      'users-assigned-to-trajectory',
      'waiting-to-start',
      'waiting-to-start',
      'waiting-to-start',
    ]);
    expect(l.said, [
      '${trajectoryOf(p3).hex}: waiting to start: '
          'claude is at its limit of 1',
      '${trajectoryOf(p4).hex}: waiting to start: '
          'claude is at its limit of 1',
      '${trajectoryOf(p5).hex}: waiting to start: '
          'no loop limit is set for other',
    ]);

    l.logbook.add(ended(missionOf(p1)));
    await pumpEventQueue();
    expect(kindsOf(l.sent.skip(5)), ['users-assigned-to-trajectory']);
    expect(
      UsersAssignedToTrajectory.parse(l.sent[5].body)!.trajectory,
      trajectoryOf(p3),
      reason: 'the oldest waiting takes the free claude place',
    );

    await l.logbook.close();
    await l.run;
  });

  test("a closed trajectory's loop stops and its users go to the oldest "
      'waiting; its mission and the others run on', () async {
    final l = runner(users: 2, loopLimits: 'team:4');
    final [p1, p2, p3] = [admitted(1), admitted(2), admitted(3)];
    l.logbook
      ..add(rulesVersion())
      ..add(const CaughtUp(null))
      ..add(p1)
      ..add(p2)
      ..add(p3);
    await pumpEventQueue();
    expect(kindsOf(l.sent), [
      'users-assigned-to-trajectory',
      'users-assigned-to-trajectory',
      'waiting-to-start',
    ]);

    l.logbook.add(closed(p1, 1));
    await pumpEventQueue();
    expect(l.machine.calls.skip(10), [
      'stop hart-loop-1',
      'close hart-suit-1',
      'wipe hart-suit-1',
      'open hart-suit-1 noNetworkOfTheirOwn',
      'start hart-loop-1',
    ]);
    expect(
      UsersAssignedToTrajectory.parse(l.sent[3].body)!.trajectory,
      trajectoryOf(p3),
    );
    expect(l.router.history(trajectoryOf(p1)), isEmpty);
    expect(l.router.history(trajectoryOf(p2)), isNotEmpty);

    await l.logbook.close();
    await l.run;
  });

  test("an operator's close stops the loop and frees its users as a "
      "person's does", () async {
    final l = runner(users: 1, loopLimits: 'team:4');
    final [p1, p2] = [admitted(1), admitted(2)];
    l.logbook
      ..add(rulesVersion())
      ..add(const CaughtUp(null))
      ..add(p1)
      ..add(p2);
    await pumpEventQueue();
    expect(kindsOf(l.sent), [
      'users-assigned-to-trajectory',
      'waiting-to-start',
    ]);

    l.logbook.add(closedByOperator(p1));
    await pumpEventQueue();
    expect(l.machine.calls.skip(5), [
      'stop hart-loop-1',
      'close hart-suit-1',
      'wipe hart-suit-1',
      'open hart-suit-1 noNetworkOfTheirOwn',
      'start hart-loop-1',
    ]);
    expect(
      UsersAssignedToTrajectory.parse(l.sent[2].body)!.trajectory,
      trajectoryOf(p2),
    );
    expect(l.router.history(trajectoryOf(p1)), isEmpty);

    await l.logbook.close();
    await l.run;
  });

  test('a closed trajectory that was waiting never starts', () async {
    final l = runner(users: 1, loopLimits: 'team:4');
    final [p1, p2] = [admitted(1), admitted(2)];
    l.logbook
      ..add(rulesVersion())
      ..add(const CaughtUp(null))
      ..add(p1)
      ..add(p2)
      ..add(closed(p2, 2))
      ..add(ended(missionOf(p1)));
    await pumpEventQueue();
    expect(kindsOf(l.sent), [
      'users-assigned-to-trajectory',
      'waiting-to-start',
    ]);
    expect(l.router.history(trajectoryOf(p2)), isEmpty);

    await l.logbook.close();
    await l.run;
  });

  test('a trajectory allowed two accounts uses up both limits', () async {
    final l = runner(users: 3, loopLimits: 'claude:1,chatgpt:1,start:9');
    final [p1, p2] = [admitted(1), admitted(2)];
    l.logbook
      ..add(
        rulesVersion(
          starting: 'start',
          choices: {
            1: ['claude', 'chatgpt'],
            2: ['chatgpt'],
          },
        ),
      )
      ..add(const CaughtUp(null))
      ..add(p1)
      ..add(p2);
    await pumpEventQueue();
    expect(kindsOf(l.sent), [
      'users-assigned-to-trajectory',
      'waiting-to-start',
    ]);

    await l.logbook.close();
    await l.run;
  });

  test('a loop start the machine refuses is tried again after 2s, then 4s, '
      'until it starts, with its users handed out once', () async {
    final l = runner(users: 1, loopLimits: 'team:4');
    l.machine.refusedStarts = 2;
    l.logbook
      ..add(rulesVersion())
      ..add(const CaughtUp(null))
      ..add(admitted(1));
    await pumpEventQueue();
    expect(
      [for (final (after, _) in l.scheduled) after],
      [const Duration(seconds: 2)],
    );

    l.scheduled.last.$2();
    await pumpEventQueue();
    expect(
      [for (final (after, _) in l.scheduled) after],
      [const Duration(seconds: 2), const Duration(seconds: 4)],
    );

    l.scheduled.last.$2();
    await pumpEventQueue();
    expect(l.scheduled, hasLength(2), reason: 'started, so no more tries');
    expect(l.machine.calls, [
      'stop hart-loop-1',
      'close hart-suit-1',
      'wipe hart-suit-1',
      for (var i = 0; i < 3; i++) ...[
        'open hart-suit-1 noNetworkOfTheirOwn',
        'start hart-loop-1',
      ],
    ]);
    expect(kindsOf(l.sent), ['users-assigned-to-trajectory']);

    await l.logbook.close();
    await l.run;
  });

  test('a trajectory closed while its try waits is not tried', () async {
    final l = runner(users: 1, loopLimits: 'team:4');
    l.machine.refusedStarts = 1;
    final p = admitted(1);
    l.logbook
      ..add(rulesVersion())
      ..add(const CaughtUp(null))
      ..add(p);
    await pumpEventQueue();
    l.logbook.add(closed(p, 1));
    await pumpEventQueue();
    l.machine.calls.clear();

    l.scheduled.single.$2();
    await pumpEventQueue();
    expect(l.machine.calls, isEmpty);
    expect(l.scheduled, hasLength(1));

    await l.logbook.close();
    await l.run;
  });

  test('a one-user box hands root to one trajectory at a time, as loop user '
      'and suit', () async {
    final l = runner(users: null, loopLimits: 'team:4');
    final [p1, p2] = [admitted(1), admitted(2)];
    l.logbook
      ..add(rulesVersion())
      ..add(const CaughtUp(null))
      ..add(p1)
      ..add(p2);
    await pumpEventQueue();
    expect(kindsOf(l.sent), [
      'users-assigned-to-trajectory',
      'waiting-to-start',
    ]);
    final first = UsersAssignedToTrajectory.parse(l.sent.first.body)!;
    expect((first.loopUser, first.suit), (OneUser.root, OneUser.root));

    l.logbook.add(closed(p1, 1));
    await pumpEventQueue();
    expect(l.machine.calls, [
      'stop root',
      'close root',
      'open root noNetworkOfTheirOwn',
      'start root',
      'stop root',
      'close root',
      'open root noNetworkOfTheirOwn',
      'start root',
    ]);
    expect(
      UsersAssignedToTrajectory.parse(l.sent.last.body)!.trajectory,
      trajectoryOf(p2),
    );

    await l.logbook.close();
    await l.run;
  });

  for (final (box, users, n, agency) in [
    ('a numbered-users box, root', 1, null, 'hart'),
    ('a numbered-users box, a user past its size', 1, 2, 'hart'),
    ("hart's numbered-users box, enspyr's users", 1, 1, 'enspyr'),
    ('a one-user box, a numbered user', null, 1, 'hart'),
  ]) {
    test('on $box: an assignment of users the box does not hand out stops '
        'it, naming the entry', () async {
      final l = runner(users: users, loopLimits: 'team:4');
      final p1 = admitted(1);
      final foreign = assigned(
        trajectoryOf(p1),
        missionOf(p1),
        n,
        agency: agency,
      );
      final stopped = expectLater(
        l.run,
        throwsA(
          isA<EntryUnreadable>().having((e) => e.entry, 'entry', foreign.id),
        ),
      );
      l.logbook
        ..add(rulesVersion())
        ..add(p1)
        ..add(foreign);
      await stopped;
      expect(l.machine.calls, isEmpty);
    });
  }

  for (final (box, users, n) in [
    ('a numbered-users box', 2, 1),
    ('a one-user box', null, null),
  ]) {
    test('on $box, a second trajectory assigned users another holds stops '
        'it, naming the entry', () async {
      final l = runner(users: users, loopLimits: 'team:4');
      final [p1, p2] = [admitted(1), admitted(2)];
      final second = assigned(trajectoryOf(p2), missionOf(p2), n);
      final stopped = expectLater(
        l.run,
        throwsA(
          isA<EntryUnreadable>().having((e) => e.entry, 'entry', second.id),
        ),
      );
      l.logbook
        ..add(rulesVersion())
        ..add(p1)
        ..add(p2)
        ..add(assigned(trajectoryOf(p1), missionOf(p1), n))
        ..add(second);
      await stopped;
      expect(l.machine.calls, isEmpty);
    });
  }

  for (final (box, users, loop, suit) in [
    ('a numbered-users box', 1, 'hart-loop-1', 'hart-suit-1'),
    ('a one-user box', null, 'root', 'root'),
  ]) {
    test('on $box, a loop that did not stop is not handed to the next '
        'trajectory until a later stop succeeds', () async {
      final l = runner(users: users, loopLimits: 'team:4');
      final [p1, p2] = [admitted(1), admitted(2)];
      l.logbook
        ..add(rulesVersion())
        ..add(const CaughtUp(null))
        ..add(p1)
        ..add(p2);
      await pumpEventQueue();
      l.machine.calls.clear();
      l.machine.refusedStops = 1;

      l.logbook.add(closed(p1, 1));
      await pumpEventQueue();
      expect(l.machine.calls, ['stop $loop', 'close $suit']);
      expect(kindsOf(l.sent), [
        'users-assigned-to-trajectory',
        'waiting-to-start',
      ], reason: 'the next trajectory waits while the old loop runs');

      l.machine.calls.clear();
      l.scheduled.last.$2();
      await pumpEventQueue();
      expect(l.machine.calls, [
        'stop $loop',
        if (users != null) 'wipe $suit',
        'open $suit noNetworkOfTheirOwn',
        'start $loop',
      ]);
      expect(
        UsersAssignedToTrajectory.parse(l.sent.last.body)!.trajectory,
        trajectoryOf(p2),
      );

      await l.logbook.close();
      await l.run;
    });
  }

  test('an assignment naming a mission other than its trajectory\'s stops '
      'it, naming the entry', () async {
    final l = runner(users: 1, loopLimits: 'team:4');
    final [p1, p2] = [admitted(1), admitted(2)];
    final wrong = assigned(trajectoryOf(p1), missionOf(p2), 1);
    final stopped = expectLater(
      l.run,
      throwsA(isA<EntryUnreadable>().having((e) => e.entry, 'entry', wrong.id)),
    );
    l.logbook
      ..add(rulesVersion())
      ..add(p1)
      ..add(wrong);
    await stopped;
  });

  test('an assignment recorded after its trajectory closed holds nothing, '
      'so root goes to the next trajectory', () async {
    final l = runner(users: null, loopLimits: 'team:4');
    final [p1, p2] = [admitted(1), admitted(2)];
    l.logbook
      ..add(rulesVersion())
      ..add(p1)
      ..add(closed(p1, 1))
      ..add(assigned(trajectoryOf(p1), missionOf(p1), null))
      ..add(p2)
      ..add(const CaughtUp(null));
    await pumpEventQueue();
    expect(
      UsersAssignedToTrajectory.parse(l.sent.single.body)!.trajectory,
      trajectoryOf(p2),
    );

    await l.logbook.close();
    await l.run;
  });

  // A rules version whose body is [json].
  Entry rulesVersionOf(String json) => entry(
    DockingStationEntryKind.rulesVersion,
    null,
    Uint8List.fromList(utf8.encode(json)),
  );

  test('a v6 rules table and a makeup with a run tool, as JSON, are read and '
      'the trajectory brought up', () async {
    final l = runner(users: 1, loopLimits: 'team:4,claude:4');
    l.logbook
      ..add(rulesVersionOf(_rulesTableV6))
      ..add(admitted(1, madeUpOf: JsonObject.decode(_makeupWithRunTool)))
      ..add(const CaughtUp(null));
    await pumpEventQueue();
    expect(kindsOf(l.sent), ['users-assigned-to-trajectory']);
    expect(l.machine.calls.last, 'start hart-loop-1');

    await l.logbook.close();
    await l.run;
  });

  final rulesV5 = rulesVersionOf(
    _rulesTableV6.replaceFirst('"format": "v6"', '"format": "v5"'),
  );

  // An admission numbered [n] whose makeup this version cannot read.
  Entry unreadableStart(int n) => admitted(
    n,
    madeUpOf: JsonObject.decode('{"whatMayLeaveThisMachine":{}}'),
  );

  TrajectoryId? refusedIn(Entry entry) =>
      RefusedAtStart.parse(entry.body)?.trajectory;

  test('a start whose makeup this version cannot read is refused, and one '
      'after it is brought up', () async {
    final l = runner(users: 1, loopLimits: 'team:4');
    final bad = unreadableStart(1);
    l.logbook
      ..add(rulesVersion())
      ..add(const CaughtUp(null))
      ..add(bad)
      ..add(saidOn(3, trajectoryOf(bad)))
      ..add(admitted(2));
    await pumpEventQueue();
    expect(kindsOf(l.sent), [
      'refused-at-start',
      'users-assigned-to-trajectory',
    ]);
    expect(refusedIn(l.sent.first), trajectoryOf(bad));
    expect(l.router.history(trajectoryOf(bad)), isEmpty);
    expect(l.machine.calls.last, 'start hart-loop-1');

    await l.logbook.close();
    await l.run;
  });

  test('a refusal missing from the logbook is written once caught up; one '
      'recorded is not written again', () async {
    final l = runner(users: 1, loopLimits: 'team:4');
    final [recorded, missing] = [unreadableStart(1), unreadableStart(2)];
    l.logbook
      ..add(rulesVersion())
      ..add(recorded)
      ..add(
        entry(
          RefusedAtStart.kind,
          null,
          RefusedAtStart(trajectoryOf(recorded)).toBody(),
        ),
      )
      ..add(missing)
      ..add(const CaughtUp(null));
    await pumpEventQueue();
    expect(l.sent.map(refusedIn), [trajectoryOf(missing)]);

    await l.logbook.close();
    await l.run;
  });

  test(
    'a recorded refusal stands when this version can read the start',
    () async {
      final l = runner(users: 1, loopLimits: 'team:4');
      final start = admitted(1);
      l.logbook
        ..add(rulesVersion())
        ..add(start)
        ..add(
          entry(
            RefusedAtStart.kind,
            null,
            RefusedAtStart(trajectoryOf(start)).toBody(),
          ),
        )
        ..add(const CaughtUp(null));
      await pumpEventQueue();
      expect(l.sent, isEmpty);

      await l.logbook.close();
      await l.run;
    },
  );

  test('a start it cannot read whose trajectory still has users stops it, '
      'naming the start, stopping no loop and refusing none', () async {
    final l = runner(users: 1, loopLimits: 'team:4');
    final [waitingToo, bad] = [unreadableStart(2), unreadableStart(1)];
    final stopped = expectLater(
      l.run,
      throwsA(isA<EntryUnreadable>().having((e) => e.entry, 'entry', bad.id)),
    );
    l.logbook
      ..add(rulesVersion())
      ..add(waitingToo)
      ..add(bad)
      ..add(assigned(trajectoryOf(bad), missionOf(bad), 1))
      ..add(const CaughtUp(null));
    await stopped;
    expect(l.machine.calls, isNot(contains('stop hart-loop-1')));
    expect(l.sent, isEmpty);
  });

  // The ways a trajectory is over.
  final overBy = [
    ('closed', closedByOperator),
    ('its mission ended', (Entry start) => ended(missionOf(start))),
  ];

  for (final (what, end) in overBy) {
    test('a start it cannot read, whose trajectory had users and is over '
        '($what), stops nothing, and its users go to the next', () async {
      final l = runner(users: 1, loopLimits: 'team:4');
      final bad = unreadableStart(1);
      l.logbook
        ..add(rulesVersion())
        ..add(bad)
        ..add(assigned(trajectoryOf(bad), missionOf(bad), 1))
        ..add(end(bad))
        ..add(admitted(2))
        ..add(const CaughtUp(null));
      await pumpEventQueue();
      expect(kindsOf(l.sent), ['users-assigned-to-trajectory']);
      expect(l.machine.calls.last, 'start hart-loop-1');

      await l.logbook.close();
      await l.run;
    });
  }

  for (final (what, end) in overBy) {
    test('a start it cannot read that is over ($what) before it had users is '
        'not refused', () async {
      final l = runner(users: 1, loopLimits: 'team:4');
      final bad = unreadableStart(1);
      l.logbook
        ..add(rulesVersion())
        ..add(bad)
        ..add(end(bad))
        ..add(const CaughtUp(null));
      await pumpEventQueue();
      expect(l.sent, isEmpty);

      await l.logbook.close();
      await l.run;
    });
  }

  // [decision] with who decided it made no one this version knows.
  Entry unreadable(Entry decision) {
    final json = JsonObject.decode(utf8.decode(decision.body));
    return entry(
      decision.kind,
      decision.previous,
      utf8.encode(
        jsonEncode(
          JsonObject.of({
            for (final key in json.keys) key: json.raw(key),
            'by': 'nobody',
          }),
        ),
      ),
    );
  }

  TrajectoryStoppedAtUnreadableEntry? stopIn(Entry entry) =>
      entry.kind == TrajectoryStoppedAtUnreadableEntry.kind
      ? TrajectoryStoppedAtUnreadableEntry.parse(entry.body)
      : null;

  final stopKind = TrajectoryStoppedAtUnreadableEntry.kind.name;

  test('an event it cannot read stops its trajectory alone, then records that '
      'once, and its users go to no other', () async {
    final l = runner(users: 2, loopLimits: 'team:4');
    final [a, b] = [admitted(1), admitted(2)];
    l.logbook
      ..add(rulesVersion())
      ..add(const CaughtUp(null))
      ..add(a)
      ..add(b);
    await pumpEventQueue();
    final root = l.sent.first;
    l.sent.clear();
    l.machine.calls.clear();

    final bad = unreadable(saidOn(3, trajectoryOf(a)));
    l.logbook
      ..add(bad)
      ..add(unreadable(saidOn(4, trajectoryOf(a))))
      ..add(admitted(5));
    await pumpEventQueue();
    expect(l.machine.calls, ['stop hart-loop-1', 'close hart-suit-1']);
    expect(kindsOf(l.sent), [stopKind, 'waiting-to-start']);
    final stop = stopIn(l.sent.first)!;
    expect(stop.usersAssigned.hex, root.id.hex);
    expect(stop.trajectory, trajectoryOf(a));
    expect(stop.unreadable, bad.entryId);

    // Its close frees them.
    l.logbook.add(closed(a, 1));
    await pumpEventQueue();
    expect(kindsOf(l.sent).last, 'users-assigned-to-trajectory');
    expect(l.machine.calls.last, 'start hart-loop-1');

    await l.logbook.close();
    await l.run;
  });

  test('a stopped trajectory leaves its place under the limit', () async {
    final l = runner(users: 2, loopLimits: 'team:1');
    final [a, b] = [admitted(1), admitted(2)];
    l.logbook
      ..add(rulesVersion())
      ..add(const CaughtUp(null))
      ..add(a)
      ..add(b)
      ..add(unreadable(saidOn(3, trajectoryOf(a))));
    await pumpEventQueue();
    expect(l.machine.calls.last, 'start hart-loop-2');

    await l.logbook.close();
    await l.run;
  });

  test('a stop is recorded only once the loop has stopped, and the place it '
      'holds is kept until then', () async {
    final l = runner(users: 2, loopLimits: 'team:1');
    final [a, b] = [admitted(1), admitted(2)];
    l.logbook
      ..add(rulesVersion())
      ..add(const CaughtUp(null))
      ..add(a)
      ..add(b);
    await pumpEventQueue();
    l.sent.clear();
    l.delivered.clear();
    l.machine.refusedStops = 1;
    l.logbook
      ..add(unreadable(saidOn(3, trajectoryOf(a))))
      ..add(saidOn(4, trajectoryOf(a)));
    await pumpEventQueue();
    expect(l.sent, isEmpty);
    expect(l.delivered, isEmpty, reason: 'its loop would not know of the gap');
    expect(l.router.history(trajectoryOf(a)), isEmpty);

    l.scheduled.single.$2();
    await pumpEventQueue();
    expect(kindsOf(l.sent), [stopKind, 'users-assigned-to-trajectory']);

    await l.logbook.close();
    await l.run;
  });

  test('an event it cannot read on a trajectory waiting for users refuses '
      'it', () async {
    final l = runner(users: 1, loopLimits: 'team:4');
    final [a, b] = [admitted(1), admitted(2)];
    l.logbook
      ..add(rulesVersion())
      ..add(const CaughtUp(null))
      ..add(a)
      ..add(b)
      ..add(unreadable(saidOn(3, trajectoryOf(b))))
      ..add(closed(a, 1));
    await pumpEventQueue();
    expect(kindsOf(l.sent), [
      'users-assigned-to-trajectory',
      'waiting-to-start',
      'refused-at-start',
    ]);
    expect(refusedIn(l.sent.last), trajectoryOf(b));

    await l.logbook.close();
    await l.run;
  });

  for (final (what, recorded) in [
    ('recorded', true),
    ('not recorded', false),
  ]) {
    test('after a restart, a trajectory with an event it cannot read, its stop '
        '$what, is stopped and not started', () async {
      final l = runner(users: 2, loopLimits: 'team:4');
      final [a, b] = [admitted(1), admitted(2)];
      final root = assigned(trajectoryOf(a), missionOf(a), 1);
      // Once recorded, a stop stands though this version reads the event.
      final event = saidOn(3, trajectoryOf(a));
      final bad = recorded ? event : unreadable(event);
      l.logbook
        ..add(rulesVersion())
        ..add(a)
        ..add(root)
        ..add(b)
        ..add(bad);
      if (recorded) {
        l.logbook.add(
          entry(
            TrajectoryStoppedAtUnreadableEntry.kind,
            null,
            TrajectoryStoppedAtUnreadableEntry(
              usersAssigned: root.entryId,
              trajectory: trajectoryOf(a),
              unreadable: bad.entryId,
            ).toBody(),
            on: trajectoryOf(a),
          ),
        );
      }
      l.logbook.add(const CaughtUp(null));
      await pumpEventQueue();
      expect(l.machine.calls, contains('stop hart-loop-1'));
      expect(l.machine.calls, isNot(contains('start hart-loop-1')));
      expect(l.machine.calls.last, 'start hart-loop-2');
      expect(kindsOf(l.sent), [
        if (!recorded) stopKind,
        'users-assigned-to-trajectory',
      ]);

      await l.logbook.close();
      await l.run;
    });
  }

  test('a loop start being tried again is not, once an event on it cannot be '
      'read', () async {
    final l = runner(users: 1, loopLimits: 'team:4');
    final a = admitted(1);
    l.machine.refusedStarts = 1;
    l.logbook
      ..add(rulesVersion())
      ..add(const CaughtUp(null))
      ..add(a)
      ..add(unreadable(saidOn(3, trajectoryOf(a))));
    await pumpEventQueue();
    l.machine.calls.clear();
    l.scheduled.single.$2();
    await pumpEventQueue();
    expect(l.machine.calls, isEmpty);

    await l.logbook.close();
    await l.run;
  });

  final some = ObjectId.parse('a' * 64)!;
  for (final (what, refusal) in [
    ('trajectory closed', RefusedTrajectoryClosed(some)),
    ('mission ended', RefusedMissionEnded(some)),
  ]) {
    test('a stop the logbook refuses since its $what is let be', () async {
      final l = runner(users: 1, loopLimits: 'team:4', refuseStops: [refusal]);
      final a = admitted(1);
      l.logbook
        ..add(rulesVersion())
        ..add(const CaughtUp(null))
        ..add(a)
        ..add(unreadable(saidOn(3, trajectoryOf(a))));
      await pumpEventQueue();
      expect(l.scheduled, isEmpty);
      expect(kindsOf(l.sent), ['users-assigned-to-trajectory']);

      await l.logbook.close();
      await l.run;
    });
  }

  for (final (what, holes, tries, written) in [
    ('is tried again until it is taken', 2, 2, true),
    ('is given up after ten more tries', 11, 10, false),
  ]) {
    test('a stop the logbook refuses for lost bytes $what', () async {
      final l = runner(
        users: 1,
        loopLimits: 'team:4',
        refuseStops: [for (var i = 0; i < holes; i++) RefusedHole(some)],
      );
      final a = admitted(1);
      l.logbook
        ..add(rulesVersion())
        ..add(const CaughtUp(null))
        ..add(a)
        ..add(unreadable(saidOn(3, trajectoryOf(a))));
      await pumpEventQueue();
      for (var i = 0; i < tries; i++) {
        expect(l.scheduled, hasLength(i + 1));
        l.scheduled.last.$2();
        await pumpEventQueue();
      }
      expect(l.scheduled, hasLength(tries));
      expect(kindsOf(l.sent).contains(stopKind), written);

      await l.logbook.close();
      await l.run;
    });
  }

  test('while a refused stop waits to be tried again, another user being '
      'stopped does not try it too', () async {
    final l = runner(
      users: 2,
      loopLimits: 'team:4',
      refuseStops: [RefusedHole(some)],
    );
    final [a, b] = [admitted(1), admitted(2)];
    l.logbook
      ..add(rulesVersion())
      ..add(const CaughtUp(null))
      ..add(a)
      ..add(b)
      ..add(unreadable(saidOn(3, trajectoryOf(a))));
    await pumpEventQueue();
    l.machine.refusedStops = 1;
    l.logbook.add(closed(b, 2));
    await pumpEventQueue();
    expect(l.scheduled, hasLength(2));

    l.scheduled.last.$2();
    await pumpEventQueue();
    expect(kindsOf(l.sent), isNot(contains(stopKind)));
    l.scheduled.first.$2();
    await pumpEventQueue();
    expect(kindsOf(l.sent).last, stopKind);

    await l.logbook.close();
    await l.run;
  });

  test(
    'a stop the logbook refuses for any other reason ends the run',
    () async {
      final l = runner(
        users: 1,
        loopLimits: 'team:4',
        refuseStops: [
          const RefusedWithoutDetail(RefusalWithoutDetail.parentUnowned),
        ],
      );
      final a = admitted(1);
      final ended = expectLater(l.run, throwsA(isA<EntryRefused>()));
      l.logbook
        ..add(rulesVersion())
        ..add(const CaughtUp(null))
        ..add(a)
        ..add(unreadable(saidOn(3, trajectoryOf(a))));
      await ended;
    },
  );

  for (final live in [true, false]) {
    for (final (what, end) in overBy) {
      test('one whose trajectory is over ($what) by an entry it cannot read is '
          'over, ${live ? 'live' : 'in the replay'}', () async {
        final l = runner(users: 1, loopLimits: 'team:4');
        final [a, b] = [admitted(1), admitted(2)];
        if (live) {
          l.logbook
            ..add(rulesVersion())
            ..add(const CaughtUp(null))
            ..add(a)
            ..add(b)
            ..add(unreadable(end(a)));
        } else {
          l.logbook
            ..add(rulesVersion())
            ..add(a)
            ..add(assigned(trajectoryOf(a), missionOf(a), 1))
            ..add(b)
            ..add(unreadable(end(a)))
            ..add(const CaughtUp(null));
        }
        await pumpEventQueue();
        expect(l.machine.calls, contains('stop hart-loop-1'));
        expect(
          UsersAssignedToTrajectory.parse(l.sent.last.body)?.trajectory,
          trajectoryOf(b),
        );
        expect(l.machine.calls.last, 'start hart-loop-1');

        // Nothing is left of it for an event it cannot read to stop.
        l.sent.clear();
        l.logbook.add(unreadable(saidOn(3, trajectoryOf(a))));
        await pumpEventQueue();
        expect(l.sent, isEmpty);

        await l.logbook.close();
        await l.run;
      });
    }
  }

  for (final (what, bad) in [
    ('event', unreadable(saidOn(3, trajectoryOf(admitted(1))))),
    ('close', unreadable(closedByOperator(admitted(1)))),
  ]) {
    test('an unreadable $what naming nothing the logbook started stops it, '
        'naming the entry', () async {
      final l = runner(users: 1, loopLimits: 'team:4');
      final stopped = expectLater(
        l.run,
        throwsA(isA<EntryUnreadable>().having((e) => e.entry, 'entry', bad.id)),
      );
      l.logbook
        ..add(rulesVersion())
        ..add(bad);
      await stopped;
    });
  }

  test('an unreadable end of a mission with no trajectory stops '
      'nothing', () async {
    final l = runner(users: 1, loopLimits: 'team:4');
    l.logbook
      ..add(rulesVersion())
      ..add(const CaughtUp(null))
      ..add(unreadable(ended(missionOf(admitted(1)))))
      ..add(admitted(2));
    await pumpEventQueue();
    expect(l.machine.calls.last, 'start hart-loop-1');

    await l.logbook.close();
    await l.run;
  });

  test('users assigned to a start it cannot read, in another mission, stop '
      'it, naming the assignment', () async {
    final l = runner(users: 1, loopLimits: 'team:4');
    final bad = unreadableStart(1);
    final wrong = assigned(trajectoryOf(bad), missionOf(admitted(2)), 1);
    final stopped = expectLater(
      l.run,
      throwsA(isA<EntryUnreadable>().having((e) => e.entry, 'entry', wrong.id)),
    );
    l.logbook
      ..add(rulesVersion())
      ..add(bad)
      ..add(wrong);
    await stopped;
  });

  test('a rules version it cannot read holds new starts and stops no loop; '
      'the next it can read starts whoever waited', () async {
    final l = runner(users: 2, loopLimits: 'team:4');
    l.logbook
      ..add(rulesVersion())
      ..add(admitted(1))
      ..add(const CaughtUp(null));
    await pumpEventQueue();
    l.sent.clear();
    l.machine.calls.clear();

    final late = admitted(2);
    l.logbook
      ..add(rulesV5)
      ..add(late);
    await pumpEventQueue();
    expect(kindsOf(l.sent), ['holding-new-starts', 'waiting-to-start']);
    expect(
      HoldingNewStarts.parse(l.sent.first.body)?.rulesVersion,
      rulesV5.entryId,
    );
    expect(l.machine.calls, isEmpty);

    l.logbook.add(rulesVersionOf(_rulesTableV6));
    await pumpEventQueue();
    expect(l.machine.calls, isEmpty, reason: 'claude has no loop limit here');
    l.logbook.add(rulesVersion());
    await pumpEventQueue();
    expect(kindsOf(l.sent).last, 'users-assigned-to-trajectory');
    expect(l.machine.calls.last, 'start hart-loop-2');

    await l.logbook.close();
    await l.run;
  });

  test('restarted under a rules version it cannot read, it brings up who has '
      'users and nobody else, and records the hold once', () async {
    final l = runner(users: 2, loopLimits: 'team:4');
    final [held, fresh] = [admitted(1), admitted(2)];
    l.logbook
      ..add(rulesV5)
      ..add(
        entry(
          HoldingNewStarts.kind,
          null,
          HoldingNewStarts(rulesV5.entryId).toBody(),
        ),
      )
      ..add(held)
      ..add(assigned(trajectoryOf(held), missionOf(held), 1))
      ..add(fresh)
      ..add(const CaughtUp(null));
    await pumpEventQueue();
    expect(kindsOf(l.sent), ['waiting-to-start']);
    expect(l.machine.calls.last, 'start hart-loop-1');

    await l.logbook.close();
    await l.run;
  });

  test('a start before any rules version stops it, naming the entry', () async {
    final l = runner(users: 1, loopLimits: 'team:4');
    final early = admitted(1);
    final stopped = expectLater(
      l.run,
      throwsA(
        isA<EntryUnreadable>()
            .having((e) => e.entry, 'entry', early.id)
            .having((e) => e.why, 'why', contains('before any rules version')),
      ),
    );
    l.logbook.add(early);
    await stopped;
    expect(l.machine.calls, isEmpty);
  });

  test(
    'a new rules version recounts: one waiting on an account it can no '
    'longer go as starts, and a running loop now over a limit runs on',
    () async {
      final l = runner(users: 3, loopLimits: 'team:9,claude:1');
      final [p1, p2, p3] = [admitted(1), admitted(2), admitted(3)];
      l.logbook
        ..add(
          rulesVersion(
            choices: {
              1: ['claude'],
              2: ['claude'],
            },
          ),
        )
        ..add(const CaughtUp(null))
        ..add(p1)
        ..add(p2);
      await pumpEventQueue();
      expect(kindsOf(l.sent), [
        'users-assigned-to-trajectory',
        'waiting-to-start', // p2: claude is at its limit
      ]);
      l.machine.calls.clear();

      // p2 may no longer choose claude, so it starts; p1 keeps its loop.
      l.logbook.add(
        rulesVersion(
          choices: {
            1: ['claude'],
          },
        ),
      );
      await pumpEventQueue();
      expect(kindsOf(l.sent.skip(2)), ['users-assigned-to-trajectory']);
      expect(
        UsersAssignedToTrajectory.parse(l.sent[2].body)!.trajectory,
        trajectoryOf(p2),
      );

      // Every trajectory may now choose claude: p3 waits, p1 and p2 run on.
      l.logbook
        ..add(
          rulesVersion(
            choices: {
              1: ['claude'],
              2: ['claude'],
              3: ['claude'],
            },
          ),
        )
        ..add(p3);
      await pumpEventQueue();
      expect(kindsOf(l.sent.skip(3)), ['waiting-to-start']);
      expect(l.machine.calls.where((c) => c.startsWith('stop')), isEmpty);

      await l.logbook.close();
      await l.run;
    },
  );

  test('a try due after the logbook ends does nothing', () async {
    final l = runner(users: 1, loopLimits: 'team:4');
    l.machine.refusedStarts = 1;
    l.logbook
      ..add(rulesVersion())
      ..add(const CaughtUp(null))
      ..add(admitted(1));
    await pumpEventQueue();
    await l.logbook.close();
    await l.run;
    l.machine.calls.clear();

    l.scheduled.single.$2();
    await pumpEventQueue();
    expect(l.machine.calls, isEmpty);
  });
}

final class _Machine implements StartsAndStopsTrajectoryProcesses {
  final calls = <String>[];

  /// How many loop starts to refuse before one is done.
  var refusedStarts = 0;

  @override
  Future<void> openSuitPrograms(Suit suit, ProgramsNetwork network) async =>
      calls.add('open $suit ${network.name}');

  @override
  Future<void> closeSuitPrograms(Suit suit) async => calls.add('close $suit');

  @override
  Future<void> startTrajectoryLoop(LoopUser user) async {
    calls.add('start $user');
    if (refusedStarts > 0) {
      refusedStarts--;
      throw const StartOrStopFailed('start request repeated too quickly');
    }
  }

  /// How many loop stops to refuse before one is done.
  var refusedStops = 0;

  @override
  Future<void> stopTrajectoryLoop(LoopUser user) async {
    calls.add('stop $user');
    if (refusedStops > 0) {
      refusedStops--;
      throw const StartOrStopFailed('stop timed out');
    }
  }
}

/// A rules table as the operator's command writes it: a settings choice, a
/// post, a fetch saved to a file, and a program run that builds a file.
const _rulesTableV6 = r'''
{
  "format": "v6",
  "askWhetherToGoOn": "Go on for {rounds} more rounds?",
  "startingModel": {"account": "team", "model": "m"},
  "people": {"nick": ["teams:t/p"]},
  "postShapes": {
    "slack_message": {
      "platform": "slack",
      "driver": "web-driver",
      "webRequests": {
        "address": {
          "base": {"literal": "https://slack.com/api/"},
          "segments": [{"literal": "chat.postMessage"}]
        },
        "response": {"createdAt":["ts"],"refusingStatuses":[429]}
      },
      "escapeTables": {"slack": {"&": "&amp;", "<": "&lt;", ">": "&gt;"}},
      "templates": {
        "message": {
          "object": {
            "channel": {"pinned": "channel"},
            "thread_ts": {"pinned": "thread_ts"},
            "text": {
              "text": {
                "source": "post",
                "escape": "slack",
                "maxLength": 4000,
                "nonEmpty": true
              }
            }
          }
        }
      },
      "body": "message",
      "maxRequestsPerPost": 3
    }
  },
  "rules": [
    {
      "name": "nick-claude",
      "who": {"person": "nick"},
      "where": "anywhere",
      "allows": {
        "kind": "chooseCallSettings",
        "account": "claude",
        "models": ["m"],
        "effort": {"upTo": "high"}
      }
    },
    {
      "name": "posts-on-slack",
      "where": "anywhere",
      "allows": {
        "kind": "post",
        "goesAs": {"kind": "account", "account": "hart-bot"},
        "shape": "slack_message"
      },
      "needsFirst": "nothing"
    },
    {
      "name": "saves-docx",
      "where": "anywhere",
      "allows": {
        "kind": "fetch",
        "grant": {
          "from": {
            "kind": "pathsMatching",
            "origin": "https://graph.microsoft.com",
            "patterns": [
              {
                "path": "/v1.0/drives/b!d_1/items/01R:/{name}:/content",
                "queryOptions": []
              }
            ]
          },
          "goesAs": {"kind": "account", "account": "reader"},
          "keeps": {"rule": "wholeBody"},
          "savesToFile": {"mostBytes": 8388608}
        }
      },
      "needsFirst": {
        "okayFrom": {"who": {"person": "nick"}, "answerWithinSeconds": 3600}
      }
    },
    {
      "name": "builds-docx",
      "where": "anywhere",
      "allows": {
        "kind": "runProgram",
        "grant": {
          "program": "markdown_to_docx",
          "stdin": {"kind": "text", "mostBytes": 65536},
          "flags": [],
          "stdout": {
            "kind": "builtFile",
            "mostBytes": 4194304,
            "contentType": "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
          }
        }
      },
      "needsFirst": "nothing"
    }
  ]
}
''';

/// A makeup as an operator's file spells it, giving one tool that runs a
/// program.
const _makeupWithRunTool = r'''
{
  "programsNetwork": "noNetworkOfTheirOwn",
  "programsItMayRun": ["markdown_to_docx"],
  "programsItNeeds": ["markdown_to_docx"],
  "givenTools": [
    {
      "name": "write_docx",
      "description": "Writes a Word document.",
      "inputSchema": {
        "type": "object",
        "properties": {},
        "required": [],
        "additionalProperties": false
      },
      "steps": [
        "propose",
        "run",
        "markdown_to_docx",
        {"recordOf": {"entries": {"stdin": "# Hi"}}}
      ]
    }
  ]
}
''';
