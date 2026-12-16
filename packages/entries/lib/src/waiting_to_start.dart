import 'dart:convert';
import 'dart:typed_data';

import 'package:checked_json/checked_json.dart';
import 'package:is_logbook_vocabulary/is_logbook_vocabulary.dart' show Kind;
import 'package:is_node_vocabulary/is_node_vocabulary.dart' show TrajectoryId;

/// [trajectory] has started and its work has not begun: no loop has room
/// for it, or no loop user or suit is free. Written once, before the
/// trajectory has users, on a chain of its own, so the entry names the
/// trajectory itself; its `users-assigned-to-trajectory` ends the wait. Why
/// it waits is for the operator, so it is not here.
final class WaitingToStart {
  const WaitingToStart(this.trajectory);

  static final kind = Kind.parse('waiting-to-start')!;

  /// [json] read strictly: a [JsonFieldException] naming the field for
  /// anything but exactly a valid `trajectory`.
  static WaitingToStart fromJson(JsonObject json) => json.strictly(
    (r) => WaitingToStart(
      r.parsed('trajectory', TrajectoryId.parse, WantedPhrase('a trajectory')),
    ),
  );

  /// An entry's [body] read strictly; null when it is not exactly this
  /// entry's body.
  static WaitingToStart? parse(Uint8List body) {
    try {
      return fromJson(JsonObject.decode(utf8.decode(body)));
    } on FormatException {
      return null;
    }
  }

  final TrajectoryId trajectory;

  JsonObject toJson() => JsonObject.of({'trajectory': trajectory.hex});

  /// The entry's body, as the logbook stores it.
  Uint8List toBody() => utf8.encode(jsonEncode(toJson()));
}
