import 'package:is_deck_chief_service/is_deck_chief_service.dart';
import 'package:is_account_vocabulary/is_account_vocabulary.dart' show Account;
import 'package:test/test.dart';

void main() {
  test('reads account:count pairs, and sets no limit for an account it '
      'does not name', () {
    final limits = LoopLimitPerModelAccount.parse(
      'cam-chatgpt:4,nick-claude-team:0',
    )!;
    expect(limits.of(Account.parse('cam-chatgpt')!), 4);
    expect(limits.of(Account.parse('nick-claude-team')!), 0);
    expect(limits.of(Account.parse('other')!), isNull);
  });

  test('refuses anything but account:count pairs, each account once', () {
    for (final raw in [
      '',
      'cam-chatgpt',
      'cam-chatgpt:',
      'cam-chatgpt:four',
      'cam-chatgpt:-1',
      'cam-chatgpt:+4',
      'cam-chatgpt: 4',
      'cam-chatgpt:4:5',
      'Cam:4',
      'cam-chatgpt:4,',
      'cam-chatgpt:4, nick-claude-team:4',
      'cam-chatgpt:4,cam-chatgpt:2',
    ]) {
      expect(LoopLimitPerModelAccount.parse(raw), isNull, reason: raw);
    }
  });
}
