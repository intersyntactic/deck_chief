import 'dart:io';

import 'package:is_node_vocabulary/is_node_vocabulary.dart' show TrajectoryId;
import 'package:is_trajectory_os_user_vocabulary/is_trajectory_os_user_vocabulary.dart'
    show Suit;

/// One file per suit, `<dir>/<suit>`, naming the trajectory wearing it, for
/// systemd to hand that suit's drivers as `TRAJECTORY_WEARING_SUIT` when they
/// start. systemd reads the file as root.
final class WearingFiles {
  WearingFiles._(this._dir);

  /// The files in [dir], a folder of mode 0700 that this process can write
  /// in, and so its own: no suit's programs can plant or replace a file there.
  /// Null when [dir] is not such a folder.
  static Future<WearingFiles?> inPrivateFolder(String dir) async {
    final stat = await FileStat.stat(dir);
    if (stat.type != FileSystemEntityType.directory) return null;
    if (stat.mode & 0x1ff != 0x1c0) return null;
    final probe = File('$dir/.writable');
    try {
      await probe.writeAsString('');
      await probe.delete();
    } on FileSystemException {
      return null;
    }
    return WearingFiles._(dir);
  }

  final String _dir;

  String pathOf(Suit suit) => '$_dir/$suit';

  /// Records that [trajectory] wears [suit], replacing any earlier record in
  /// one rename, so a reader sees the old file or the new one, never part of
  /// either.
  Future<void> write(Suit suit, TrajectoryId trajectory) async {
    final path = pathOf(suit);
    final temporary = File('$path.writing');
    final file = await temporary.open(mode: FileMode.writeOnly);
    try {
      await file.writeString('TRAJECTORY_WEARING_SUIT=${trajectory.hex}\n');
      await file.flush();
    } finally {
      await file.close();
    }
    await temporary.rename(path);
  }

  /// Removes [suit]'s record; nothing when it has none.
  Future<void> remove(Suit suit) async {
    try {
      await File(pathOf(suit)).delete();
    } on PathNotFoundException {
      return;
    }
  }
}
