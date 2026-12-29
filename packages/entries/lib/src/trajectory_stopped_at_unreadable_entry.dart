import 'dart:convert';
import 'dart:typed_data';

import 'package:checked_json/checked_json.dart';
import 'package:is_logbook_vocabulary/is_logbook_vocabulary.dart' show Kind;
import 'package:is_node_vocabulary/is_node_vocabulary.dart'
    show EntryId, TrajectoryId;

/// The deck chief stopped [trajectory]'s loop and programs because it could
/// not read [unreadable], an event on it. The trajectory keeps its users and
/// stays open until it is closed. Why the event could not be read is for the
/// operator, so it is not here.
///
/// Attached to [usersAssigned], so the trajectory owns it and a decision on
/// it can be allowed. The logbook reads that id from the body's first line.
final class TrajectoryStoppedAtUnreadableEntry {
  const TrajectoryStoppedAtUnreadableEntry({
    required this.usersAssigned,
    required this.trajectory,
    required this.unreadable,
  });

  static final kind = Kind.parse('trajectory-stopped-at-unreadable-entry')!;

  /// An entry's [body] read strictly: the attached entry's id on a line of
  /// its own, then exactly this entry's JSON. Null for anything else.
  static TrajectoryStoppedAtUnreadableEntry? parse(Uint8List body) {
    try {
      final text = utf8.decode(body);
      final lineEnd = text.indexOf('\n');
      if (lineEnd < 0) return null;
      final usersAssigned = EntryId.parse(text.substring(0, lineEnd));
      if (usersAssigned == null) return null;
      return JsonObject.decode(text.substring(lineEnd + 1)).strictly(
        (r) => TrajectoryStoppedAtUnreadableEntry(
          usersAssigned: usersAssigned,
          trajectory: r.parsed(
            'trajectory',
            TrajectoryId.parse,
            WantedPhrase('a trajectory'),
          ),
          unreadable: r.parsed(
            'entry',
            EntryId.parse,
            WantedPhrase('an entry'),
          ),
        ),
      );
    } on FormatException {
      return null;
    }
  }

  /// The trajectory's `users-assigned-to-trajectory` entry.
  final EntryId usersAssigned;
  final TrajectoryId trajectory;

  /// The entry that could not be read.
  final EntryId unreadable;

  /// The entry's body, as the logbook stores it.
  Uint8List toBody() => utf8.encode(
    '${usersAssigned.hex}\n'
    '${jsonEncode(JsonObject.of({'entry': unreadable.hex, 'trajectory': trajectory.hex}))}',
  );
}
