## 0.5.0

- `RefusedAtStart`, kind `refused-at-start`: a trajectory whose makeup the
  deck chief could not read, or that has an event it could not read before
  it had users. It never runs.
- `TrajectoryStoppedAtUnreadableEntry`, kind
  `trajectory-stopped-at-unreadable-entry`: a trajectory with users, stopped
  because an event on it could not be read. The first entry here that attaches
  to another, so a sender table needs an `attaches-as:` line for it.
- `HoldingNewStarts`, kind `holding-new-starts`: the newest rules version
  could not be read, so no trajectory is handed users until one can.
- `is_logbook_vocabulary` ^0.12.0, whose `Kind` is a different Dart type from
  0.11's, so a reader moves both together. The entries and their JSON are
  unchanged.

## 0.4.0

- `is_trajectory_os_user_vocabulary` ^0.4.0: a loop user or suit is named
  with its agency first (`hart-loop-3`, `enspyr-suit-1`), or is `root`. A
  name without an agency, such as `loop-3`, is no longer read.

## 0.3.0

- `checked_json` ^0.7.6. An entry's body is written with its keys sorted
  (RFC 8785), so `UsersAssignedToTrajectory.toBody()` now writes
  `loopUser`, `mission`, `suit`, `trajectory` in that order. Reading takes
  the keys in any order, as before.
- `is_node_vocabulary` ^0.1.0 in place of `is_shapes`: `MissionId` and
  `TrajectoryId` now come from it.
- `is_logbook_vocabulary` ^0.11.0 in place of `is_logbook_format`: `Kind`
  now comes from it.
- `is_trajectory_os_user_vocabulary` ^0.3.0 in place of
  `is_pool_user_vocabulary`: `LoopUser` and `Suit` now come from it. Their
  names and what they parse are unchanged.

## 0.2.0

- The first release as `is_deck_chief_entries`, which replaces
  `is_trajectory_runner_api`: the same two entries, now published beside the
  deck chief, the service that writes them.
- `is_logbook_format` ^0.9.0. `WaitingToStart.kind` is now a
  `SenderWritableKind`, a subtype of the `Kind` it was.

## 0.1.0

- `UsersAssignedToTrajectory` and `WaitingToStart`: the entries the deck
  chief writes, read strictly and written back byte for byte. Published as
  `is_trajectory_runner_api`.
