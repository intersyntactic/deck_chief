# is_deck_chief_entries

The logbook entries the deck chief writes, as types every reader shares.
Each reads an entry's body strictly and writes back the same bytes.

- `UsersAssignedToTrajectory`: kind `users-assigned-to-trajectory`. Hands a
  trajectory, in its mission, a loop user and a suit, and roots the
  trajectory's chain; the logbook takes the chain's later entries only from
  the loop user. Body:
  `{"trajectory": <hex>, "mission": <hex>, "loopUser": <name>, "suit": <name>}`.
- `WaitingToStart`: kind `waiting-to-start`. The trajectory has started and
  no loop, loop user or suit is free for it yet. Body:
  `{"trajectory": <hex>}`.
- `RefusedAtStart`: kind `refused-at-start`. The deck chief could not read
  what the trajectory is made up of, or an event on it before it had users, so
  it never runs. Body:
  `{"trajectory": <hex>}`.
- `TrajectoryStoppedAtUnreadableEntry`: kind
  `trajectory-stopped-at-unreadable-entry`. The deck chief could not read an
  event on the trajectory, so it stopped its loop and programs. The trajectory
  keeps its users until it is closed. Attached to its users-assigned entry,
  whose id is the body's first line: `<hex>\n{"entry": <hex>, "trajectory": <hex>}`.
- `HoldingNewStarts`: kind `holding-new-starts`. The deck chief could not read
  the newest rules version, so no trajectory gets users until one it can read.
  Body: `{"rulesVersion": <hex>}`.

Each has `kind`, `parse` (an entry's body, or null) and `toBody`. All but
`TrajectoryStoppedAtUnreadableEntry`, whose body is not JSON alone, also have
`fromJson` (a `JsonFieldException` for anything but exactly its fields) and
`toJson`.

```dart
final assigned = UsersAssignedToTrajectory.parse(entry.body);
if (assigned != null) print(assigned.loopUser.name);
```
