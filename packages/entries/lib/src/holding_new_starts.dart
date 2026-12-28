import 'dart:convert';
import 'dart:typed_data';

import 'package:checked_json/checked_json.dart';
import 'package:is_logbook_vocabulary/is_logbook_vocabulary.dart' show Kind;
import 'package:is_node_vocabulary/is_node_vocabulary.dart' show EntryId;

/// The deck chief could not read [rulesVersion], the newest version of the
/// rules table, so it hands no trajectory users until a version it can read.
/// Trajectories that have users run on. Written once for each such version,
/// on a chain of its own; the next version the deck chief can read ends the
/// hold.
final class HoldingNewStarts {
  const HoldingNewStarts(this.rulesVersion);

  static final kind = Kind.parse('holding-new-starts')!;

  /// [json] read strictly: a [JsonFieldException] naming the field for
  /// anything but exactly a valid `rulesVersion`.
  static HoldingNewStarts fromJson(JsonObject json) => json.strictly(
    (r) => HoldingNewStarts(
      r.parsed('rulesVersion', EntryId.parse, WantedPhrase('an entry')),
    ),
  );

  /// An entry's [body] read strictly; null when it is not exactly this
  /// entry's body.
  static HoldingNewStarts? parse(Uint8List body) {
    try {
      return fromJson(JsonObject.decode(utf8.decode(body)));
    } on FormatException {
      return null;
    }
  }

  /// The entry that wrote the version.
  final EntryId rulesVersion;

  JsonObject toJson() => JsonObject.of({'rulesVersion': rulesVersion.hex});

  /// The entry's body, as the logbook stores it.
  Uint8List toBody() => utf8.encode(jsonEncode(toJson()));
}
