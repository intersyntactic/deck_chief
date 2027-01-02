import 'package:is_agent_loop_entries/is_agent_loop_entries.dart'
    show ActionProposedByAgentLoop, HistorySummaryAsked, RefusalNoticeAsked;
import 'package:is_deck_chief_entries/is_deck_chief_entries.dart'
    show
        HoldingNewStarts,
        RefusedAtStart,
        TrajectoryStoppedAtUnreadableEntry,
        UsersAssignedToTrajectory,
        WaitingToStart;
import 'package:is_docking_station_entries/trajectory_followers.dart'
    show DecisionKindForTrajectoryFollowers;
import 'package:is_logbook_vocabulary/is_logbook_vocabulary.dart' show Kind;

/// Every kind of entry the deck chief subscribes to: those it acts on, and
/// those a loop reads from its feed. The logbook never sends it another, so
/// no loop can be handed one.
///
/// Left out on purpose: settings choices, which are the flight director's to
/// judge and no loop reads; the flight director's decisions, whose allows hold
/// approval cards' secrets, and the pieces of a model's streamed text.
final Set<Kind> kindsTheDeckChiefReads = Set.unmodifiable({
  for (final kind in DecisionKindForTrajectoryFollowers.values)
    if (kind != DecisionKindForTrajectoryFollowers.callSettingsChosen)
      Kind.parse(kind.wire)!, // the docking station writes it, so it is a kind
  UsersAssignedToTrajectory.kind,
  WaitingToStart.kind,
  RefusedAtStart.kind,
  TrajectoryStoppedAtUnreadableEntry.kind,
  HoldingNewStarts.kind,
  ActionProposedByAgentLoop.kind,
  HistorySummaryAsked.kind,
  RefusalNoticeAsked.kind,
  Kind.outcomeOfProposedAction,
});
