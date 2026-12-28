/// Prints the logbook kinds the deck chief subscribes to: `deck_chief`
/// followed by each kind, sorted, separated by spaces. infra compares this
/// line with the `reads:` line of the logbook's sender table.
library;

import 'dart:io';

import 'package:is_deck_chief_service/is_deck_chief_service.dart'
    show kindsTheDeckChiefReads;

void main() {
  final names = [for (final kind in kindsTheDeckChiefReads) kind.name]..sort();
  stdout.writeln(['deck_chief', ...names].join(' '));
}
