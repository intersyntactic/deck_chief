import 'dart:convert';
import 'dart:typed_data';

import 'package:checked_json/checked_json.dart';
import 'package:is_logbook_vocabulary/is_logbook_vocabulary.dart' show Kind;
import 'package:is_node_vocabulary/is_node_vocabulary.dart' show TrajectoryId;

/// [trajectory] was admitted, but the deck chief could not read what it is
/// made up of, or
/// an event on it before it had users, so it never gets users and never runs. Written once, on a
/// chain of its own, so the entry names the trajectory itself. Why is for
/// the operator, so it is not here.
final class RefusedAtStart {
  const RefusedAtStart(this.trajectory);

  static final kind = Kind.parse('refused-at-start')!;

  /// [json] read strictly: a [JsonFieldException] naming the field for
  /// anything but exactly a valid `trajectory`.
  static RefusedAtStart fromJson(JsonObject json) => json.strictly(
    (r) => RefusedAtStart(
      r.parsed('trajectory', TrajectoryId.parse, WantedPhrase('a trajectory')),
    ),
  );

  /// An entry's [body] read strictly; null when it is not exactly this
  /// entry's body.
  static RefusedAtStart? parse(Uint8List body) {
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
