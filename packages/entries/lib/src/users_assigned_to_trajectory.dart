import 'dart:convert';
import 'dart:typed_data';

import 'package:checked_json/checked_json.dart';
import 'package:is_logbook_vocabulary/is_logbook_vocabulary.dart' show Kind;
import 'package:is_trajectory_os_user_vocabulary/is_trajectory_os_user_vocabulary.dart'
    show LoopUser, Suit;
import 'package:is_node_vocabulary/is_node_vocabulary.dart'
    show MissionId, TrajectoryId;

/// The entry that hands [trajectory], in [mission], its [loopUser] and
/// [suit], and roots the trajectory's chain. The logbook takes the chain's
/// later entries only from [loopUser].
final class UsersAssignedToTrajectory {
  const UsersAssignedToTrajectory({
    required this.trajectory,
    required this.mission,
    required this.loopUser,
    required this.suit,
  });

  static final kind = Kind.usersAssignedToTrajectory;

  /// [json] read strictly: a [JsonFieldException] naming the field for
  /// anything but exactly these four fields, each valid.
  static UsersAssignedToTrajectory fromJson(JsonObject json) => json.strictly(
    (r) => UsersAssignedToTrajectory(
      trajectory: r.parsed(
        'trajectory',
        TrajectoryId.parse,
        WantedPhrase('a trajectory'),
      ),
      mission: r.parsed('mission', MissionId.parse, WantedPhrase('a mission')),
      loopUser: r.parsed(
        'loopUser',
        LoopUser.parse,
        WantedPhrase('a loop user'),
      ),
      suit: r.parsed('suit', Suit.parse, WantedPhrase('a suit')),
    ),
  );

  /// An entry's [body] read strictly; null when it is not exactly this
  /// entry's body.
  static UsersAssignedToTrajectory? parse(Uint8List body) {
    try {
      return fromJson(JsonObject.decode(utf8.decode(body)));
    } on FormatException {
      return null;
    }
  }

  final TrajectoryId trajectory;
  final MissionId mission;
  final LoopUser loopUser;
  final Suit suit;

  JsonObject toJson() => JsonObject.of({
    'trajectory': trajectory.hex,
    'mission': mission.hex,
    'loopUser': loopUser.name,
    'suit': suit.name,
  });

  /// The entry's body, as the logbook stores it.
  Uint8List toBody() => utf8.encode(jsonEncode(toJson()));
}
