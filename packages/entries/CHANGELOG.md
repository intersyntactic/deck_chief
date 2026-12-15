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
