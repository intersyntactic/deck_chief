# The deck chief

Runs each trajectory on this machine, from bring-up to teardown. The docking
station decides that a trajectory starts; the deck chief gives it what it
runs as, starts its processes, feeds its agent loop, and takes it all down
when the trajectory or its mission ends. It runs as an OS user of its own,
`deck-chief`, and its program is `bin/deck_chief.dart`.

## What it does

It reads every entry of the kinds it acts on or feeds a loop
(`kindsTheDeckChiefReads`) from the logbook's start, then each new one. For
each trajectory the docking station admits, it:

1. hands it two users made ahead of time: a **loop user**
   (`<agency>-loop-<n>`), which runs the trajectory's agent loop and owns no files,
   and a **suit** (`<agency>-suit-<n>`), which owns the trajectory's working tree and
   runs its programs. No two trajectories share either, and a suit is wiped
   before it is handed out. The handout is recorded as a
   `users-assigned-to-trajectory` entry;
2. opens the suit's programs;
3. starts the trajectory's loop, `<agency>-agent-loop@<n>`.

Every unit it starts or stops is named `<agency>-<role>@<n>`, or
`<agency>-<role>@root` on a one-user box. Each template fixes its agency and
role and takes only the number from the instance: `<agency>-agent-loop@<n>`
runs as `<agency>-loop-<n>`, and a suit's units run as `<agency>-suit-<n>`.
An `@root` instance runs as `root`. So no unit can run as another agency's
user or as a user of another role.

When the mission ends, or the trajectory closes, it stops the loop, closes
the programs and frees both users. After a restart it reads the logbook
again and brings up every live trajectory, skipping whatever is already
done: a loop still running is left running.

## The loops' feed

A loop never reads the logbook itself. The deck chief serves each loop
user a socket, `<FEED_DIR>/<loop user>/feed.sock`, that answers the
logbook's `subscribe` with the entries of the trajectory that user holds and
no other's: its history first, then each new entry. That routing is what
keeps a loop from reading another conversation.

The feed holds only the kinds the deck chief subscribes to, and a loop asking
for another is refused `kind not fed: <kind>`. The flight director's decisions
are not among them, since an allow for an approval card holds the card's
secrets; nor are the pieces of a model's streamed text. The logbook's senders
need only grant `deck-chief` the kinds `bin/subscribed_kinds.dart` prints.

## Waiting to start

A trajectory waits, with no users, when no loop user or suit is free, or
when a model account it could use is at its limit. A trajectory counts
against every account the newest rules version lets it switch to, not only
the one it uses now, so no switch can take an account past its limit. A
account with no limit set can't be used at all. A waiting trajectory is
recorded once, as `waiting-to-start` (`{"trajectory": <hex>}`). Its
`users-assigned-to-trajectory` entry ends the wait. A mission's end, a
trajectory's close or a new rules version can make room, and whoever waits
is brought up oldest first. A new rules version never stops a running loop.

## What it cannot read

- **A trajectory's start** whose makeup, post endpoint or addresses it cannot
  read: that trajectory is refused, recorded once as `refused-at-start`
  (`{"trajectory": <hex>}`), and never runs. The rest carry on. If the
  trajectory already has users, the deck chief stops instead: it could
  neither run it nor free them.
- **The newest rules version**: no trajectory is handed users until a version
  it can read, recorded once as `holding-new-starts`
  (`{"rulesVersion": <hex>}`). Trajectories that have users run on, and a new
  one waits.
- **An event on a trajectory** (something said, a change, a verdict): that
  trajectory's loop and programs are stopped and never started again, and the
  rest carry on. It keeps its users until it is closed, but no longer counts
  against an account's limit. Recorded once both have stopped, as
  `trajectory-stopped-at-unreadable-entry`, attached to its
  `users-assigned-to-trajectory` entry. If it had no users yet, it is recorded
  as `refused-at-start` instead.
- **A trajectory's close, or a mission's end**, whose trajectory or mission it
  can read: it is taken as the close or the end.
- **Any other entry of a kind it reads**, or an event or a close naming a
  trajectory the logbook never started: it stops, with exit status 65.

The sender table must let `deck-chief`, and no other user, write
`trajectory-stopped-at-unreadable-entry`, and say it may attach it:

    attaches-as: trajectory-stopped-at-unreadable-entry is-<agency>-deck-chief

## The `users-assigned-to-trajectory` entry

    {"trajectory": <hex>, "mission": <hex>, "loopUser": "<agency>-loop-<n>",
     "suit": "<agency>-suit-<n>"}

Written only by `deck-chief`. It starts the trajectory's chain: the
logbook takes the chain's later entries only from the loop user it names,
until the trajectory closes. The deck chief reads its own entries back
on its subscription, so taking the same assignment twice is a no-op.

## Settings

- `LOGBOOK_READ_SOCKET`, `LOGBOOK_WRITE_SOCKET`: the logbook's sockets.
- `AGENCY`: the agency whose stack the box runs, at the front of every user
  and unit name: lower-case letters and digits, starting with a letter, at
  most 8 long, such as `hart` or `enspyr`.
- `FEED_DIR`: where each loop user's feed socket is made. It must already
  hold one directory per loop user, named for it (`<agency>-loop-<n>`, or
  `root`), whose group is that user and setgid, so the socket gets its group.
- `LOOP_LIMIT_PER_MODEL_ACCOUNT`: `account:count` pairs, each account once.
- Exactly one of:
  - `LOOP_USERS_AND_SUITS_EACH=<n>`, from 1 to 999: the machine has
    `<agency>-loop-1` to `<agency>-loop-<n>` and `<agency>-suit-1` to
    `<agency>-suit-<n>`;
  - `ONE_USER=root`: one person's own machine, where root is both the loop
    user and the suit, one trajectory runs at a time, and nothing is wiped.

## Exit status

- 65: an entry it cannot read and cannot carry on without (see "What it cannot
  read"); starting again meets it again.
- 75: the logbook was unreachable or failed; starting again retries.
- 78: a setting is missing or wrong, or the logbook refused it.
- 1: the logbook broke its protocol, or the subscription ended.

The unit doesn't restart on 65 or 78.
