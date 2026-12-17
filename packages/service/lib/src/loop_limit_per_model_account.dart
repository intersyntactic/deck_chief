import 'package:is_account_vocabulary/is_account_vocabulary.dart' show Account;

/// How many trajectories holding loop users may at once be allowed to make
/// model calls as each account.
final class LoopLimitPerModelAccount {
  LoopLimitPerModelAccount._(this._limits);

  /// [raw] as comma-separated `account:count` pairs, such as
  /// `cam-chatgpt:4,nick-claude-team:4`; null when a pair is not exactly
  /// that, with a count of plain digits, or an account is named twice.
  static LoopLimitPerModelAccount? parse(String raw) {
    final limits = <Account, int>{};
    for (final pair in raw.split(',')) {
      if (pair.split(':') case [final name, final count]) {
        final account = Account.parse(name);
        final limit = _digits.hasMatch(count) ? int.tryParse(count) : null;
        if (account == null || limit == null || limits.containsKey(account)) {
          return null;
        }
        limits[account] = limit;
      } else {
        return null;
      }
    }
    return LoopLimitPerModelAccount._(Map.unmodifiable(limits));
  }

  final Map<Account, int> _limits;

  /// The limit for [account]; null when none is set.
  int? of(Account account) => _limits[account];
}

final _digits = RegExp(r'^[0-9]+$');
