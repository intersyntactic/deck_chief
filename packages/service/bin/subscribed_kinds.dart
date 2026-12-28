/// Prints the logbook kinds the deck chief subscribes to, sorted and
/// separated by spaces, as a `reads:` line of the logbook's sender table
/// lists them.
library;

import 'dart:io';

import 'package:is_deck_chief_service/is_deck_chief_service.dart'
    show kindsTheDeckChiefReads;

void main() {
  final names = [for (final kind in kindsTheDeckChiefReads) kind.name]..sort();
  stdout.writeln(names.join(' '));
}
