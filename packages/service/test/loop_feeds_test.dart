// A loop reads its feed with the logbook's own client and gets its
// trajectory's entries and no other's, then each new one live.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:is_content_id/is_content_id.dart' show ObjectId;
import 'package:is_agent_loop_entries/is_agent_loop_entries.dart'
    show ActionProposedByAgentLoop, HistorySummaryAsked, RefusalNoticeAsked;
import 'package:is_docking_station_entries/is_docking_station_entries.dart'
    show DockingStationEntryKind;
import 'package:is_logbook_client/is_logbook_client.dart';
import 'package:is_logbook_vocabulary/is_logbook_vocabulary.dart' show Kind;
import 'package:is_deck_chief_service/is_deck_chief_service.dart';
import 'package:is_trajectory_os_user_vocabulary/is_trajectory_os_user_vocabulary.dart'
    show LoopUser;
import 'package:is_node_vocabulary/is_node_vocabulary.dart' show TrajectoryId;
import 'package:is_deck_chief_entries/is_deck_chief_entries.dart'
    show UsersAssignedToTrajectory;
import 'package:test/test.dart';

void main() {
  final turn = ActionProposedByAgentLoop.kind;
  final returned = Kind.outcomeOfProposedAction;
  final loop1 = LoopUser.parse('hart-loop-1')!;
  final loop2 = LoopUser.parse('hart-loop-2')!;
  final a = TrajectoryId.parse('a1' * 32)!;
  final b = TrajectoryId.parse('b2' * 32)!;
  Entry entry(Kind kind, ObjectId? previous, String body, {TrajectoryId? on}) {
    final recorded = Uint8List.fromList(
      utf8.encode('${kind.name}\n${previous?.hex ?? '-'}\n$body'),
    );
    return Entry(
      id: ObjectId.of(recorded),
      kind: kind,
      previous: previous,
      trajectory: on,
      recorded: recorded,
    );
  }

  late Directory dir;
  late TrajectoryRouter router;
  late LoopFeeds feeds;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('feeds');
    await Directory('${dir.path}/hart-loop-1').create();
    await Directory('${dir.path}/hart-loop-2').create();
    router = TrajectoryRouter();
    feeds = LoopFeeds(
      dir: dir.path,
      router: router,
      trajectoryOf: (user) => user == loop1
          ? a
          : user == loop2
          ? b
          : null,
    );
    await feeds.bind([loop1, loop2]);
  });

  tearDown(() => dir.delete(recursive: true));

  test("a loop gets its own trajectory's entries and nothing of another's; "
      'then new ones live', () async {
    final rootA = entry(UsersAssignedToTrajectory.kind, null, 'a', on: a);
    final rootB = entry(UsersAssignedToTrajectory.kind, null, 'b', on: b);
    router
      ..rooted(a, rootA)
      ..rooted(b, rootB);
    final proposal = entry(turn, rootA.id, 'propose', on: a);
    final outcome = entry(returned, proposal.id, 'outcome', on: a);
    for (final e in [
      proposal,
      entry(turn, rootB.id, 'b only', on: b),
      entry(returned, null, 'stamped nothing'),
      outcome,
    ]) {
      router.route(e);
    }

    final feed = LogbookReader(feeds.pathOf(loop1)).subscribe();
    final got = StreamIterator(feed);
    final seen = <(ObjectId, TrajectoryId?)>[];
    while (await got.moveNext() && got.current is Entry) {
      final e = got.current as Entry;
      seen.add((e.id, e.trajectory));
    }
    expect(seen, [
      (rootA.id, a),
      (proposal.id, a),
      (outcome.id, a),
    ], reason: "each entry carries the logbook's stamp");
    expect(got.current, isA<CaughtUp>());

    final live = entry(turn, proposal.id, 'live', on: a);
    router.route(live);
    feeds.deliver(a, live);
    feeds.deliver(b, entry(turn, rootB.id, 'not for a', on: b));
    expect(await got.moveNext(), isTrue);
    expect((got.current as Entry).id, live.id);
    expect((got.current as Entry).trajectory, a);
    await got.cancel();
  });

  test('a loop gets its admissions, replayed and live, and never a relayed '
      'event', () async {
    final admittedKind = DockingStationEntryKind.eventAdmittedToMission;
    final eventKind = Kind.parse('teams-event')!;
    final raw = entry(eventKind, null, 'first message');
    final admission = entry(admittedKind, null, raw.id.hex);
    final rootA = entry(UsersAssignedToTrajectory.kind, null, 'a', on: a);
    router.route(raw);
    router
      ..started(a, admission)
      ..rooted(a, rootA);
    final firstTurn = entry(turn, rootA.id, 'reply', on: a);
    router.route(firstTurn);

    final feed = LogbookReader(feeds.pathOf(loop1))
        .subscribe(kinds: {turn, admittedKind});
    final got = StreamIterator(feed);
    final seen = <ObjectId>[];
    while (await got.moveNext() && got.current is Entry) {
      seen.add((got.current as Entry).id);
    }
    expect(seen, [admission.id, firstTurn.id]);

    final rawLive = entry(eventKind, null, 'second message');
    final placedLive = entry(admittedKind, null, rawLive.id.hex);
    expect(router.route(rawLive), isNull);
    expect(router.placed(a, placedLive), isTrue);
    feeds.deliver(a, placedLive);
    expect(await got.moveNext(), isTrue);
    final e = got.current as Entry;
    expect(e.id, placedLive.id);
    expect(e.recorded, placedLive.recorded);
    await got.cancel();
  });

  test('every kind the agent loop asks for is fed', () async {
    final feed = LogbookReader(feeds.pathOf(loop1)).subscribe(
      kinds: {
        Kind.usersAssignedToTrajectory,
        DockingStationEntryKind.eventAdmittedToMission,
        ActionProposedByAgentLoop.kind,
        HistorySummaryAsked.kind,
        RefusalNoticeAsked.kind,
        Kind.outcomeOfProposedAction,
      },
    );
    expect(await feed.first, isA<CaughtUp>());
  });

  test('a kind the deck chief does not read is refused by name', () async {
    for (final kind in [
      Kind.flightDirectorDecisionOnAction,
      Kind.parse('teams-event')!,
    ]) {
      await expectLater(
        LogbookReader(feeds.pathOf(loop1)).subscribe(kinds: {turn, kind}),
        emitsError(
          isA<ReadRefused>().having(
            (e) => '$e',
            'why',
            contains('kind not fed: ${kind.name}'),
          ),
        ),
      );
    }
  });

  test('a loop that hangs up before it is answered ends only its own '
      'connection', () async {
    router.rooted(a, entry(UsersAssignedToTrajectory.kind, null, 'a', on: a));
    // Enough that the answer cannot fit in the socket's buffer.
    for (var i = 0; i < 64; i++) {
      router.route(entry(turn, null, '$i${'x' * 65536}', on: a));
    }
    for (final request in ['subscribe * from start\n', 'tip x\n']) {
      for (var i = 0; i < 20; i++) {
        final socket = await Socket.connect(
          InternetAddress(feeds.pathOf(loop1), type: InternetAddressType.unix),
          0,
        );
        socket.add(ascii.encode(request));
        await socket.flush();
        socket.destroy();
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));

    final feed = LogbookReader(feeds.pathOf(loop1)).subscribe();
    expect(await feed.where((item) => item is CaughtUp).first, isNotNull);
  });

  test('anything but subscribe from start is refused', () async {
    final socket = await Socket.connect(
      InternetAddress(feeds.pathOf(loop1), type: InternetAddressType.unix),
      0,
    );
    socket.add(ascii.encode('tip ${'a' * 64}\n'));
    expect(await utf8.decoder.bind(socket).join(), 'refused only subscribe\n');
  });

  test('a request that grows past 4096 bytes with no newline is refused, '
      'not buffered', () async {
    final socket = await Socket.connect(
      InternetAddress(feeds.pathOf(loop1), type: InternetAddressType.unix),
      0,
    );
    final answer = utf8.decoder.bind(socket).join();
    for (var i = 0; i < 5; i++) {
      socket.add(ascii.encode('x' * 1000));
      await socket.flush();
    }
    expect(await answer, 'refused request too long\n');
  });
}
