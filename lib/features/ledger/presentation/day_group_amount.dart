import 'package:pocket_ledger/database/app_database.dart';
import 'package:pocket_ledger/domain/enums.dart';
import 'package:pocket_ledger/shared/models/money.dart';

/// 日分组头「N笔」旁的统计金额口径。
///
/// 与账单页统计卡（ledger_page 的 _PeriodStats）完全一致：
/// - 收入按 `amountMinor` 计入；
/// - 支出按实付 `amountMinor - discountMinor` 计入；
/// - 转账、不计收支项不参与（它们不改变总资产）。
///
/// 返回带符号的展示文本（`+¥100.00` / `-¥52.00`）；净额为 0 时返回 null，
/// 让纯转账或全是零金额的分组右侧只保留笔数，不新增无意义数字。
String? dayGroupAmountText(Iterable<Transaction> txns) {
  int net = 0;
  for (final Transaction t in txns) {
    if (t.excludeFromStats || t.type == TxnType.transfer) continue;
    net += switch (t.type) {
      TxnType.income => t.amountMinor,
      TxnType.expense => -(t.amountMinor - t.discountMinor),
      TxnType.transfer => 0,
    };
  }
  if (net == 0) return null;
  return Money.fromMinor(net).formatSigned();
}
