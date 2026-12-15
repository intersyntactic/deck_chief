# is_trajectory_runner_format

The logbook entries trajectory_runner writes, as types every reader shares.
Each reads an entry's body strictly and writes back the same bytes.

- `UsersAssignedToTrajectory`: kind `users-assigned-to-trajectory`. Hands a
  trajectory, in its mission, a loop user and a suit, and roots the
  trajectory's chain; the logbook takes the chain's later entries only from
  the loop user. Body:
  `{"trajectory": <hex>, "mission": <hex>, "loopUser": <name>, "suit": <name>}`.
- `WaitingToStart`: kind `waiting-to-start`. The trajectory has started and
  no loop, loop user or suit is free for it yet. Body:
  `{"trajectory": <hex>}`.

Each has `kind`, `fromJson` (a `JsonFieldException` for anything but exactly
its fields), `parse` (an entry's body, or null), `toJson` and `toBody`.

```dart
final assigned = UsersAssignedToTrajectory.parse(entry.body);
if (assigned != null) print(assigned.loopUser.name);
```
