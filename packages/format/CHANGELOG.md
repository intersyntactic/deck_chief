## 0.2.0

- The first release as `is_trajectory_runner_format`, which replaces
  `is_trajectory_runner_api`: the same two entries, now published from the
  trajectory_runner workspace beside the service that writes them.
- `is_logbook_format` ^0.9.0. `WaitingToStart.kind` is now a
  `SenderWritableKind`, a subtype of the `Kind` it was.

## 0.1.0

- `UsersAssignedToTrajectory` and `WaitingToStart`: the entries
  trajectory_runner writes, read strictly and written back byte for byte.
  Published as `is_trajectory_runner_api`.
