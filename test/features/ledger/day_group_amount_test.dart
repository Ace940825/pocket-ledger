import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_ledger/database/app_database.dart';
import 'package:pocket_ledger/domain/enums.dart';
import 'package:pocket_ledger/features/ledger/presentation/day_group_amount.dart';

/// 日分组头「N笔 · 金额」的金额口径回归锁：
/// 必须与账单页统计卡一致（收入全额、支出实付、转账/不计收支不算）。
void main() {
  Transaction txn({
    required TxnType type,
    required int amountMinor,
    int discountMinor = 0,
    bool excludeFromStats = false,
  }) {
    return Transaction(
      id: 't$amountMinor',
      bookId: 'default',
      type: type,
      amountMinor: amountMinor,
      currency: 'CNY',
      accountId: 'acc1',
      occurredAt: DateTime(2026, 12, 26, 12).toUtc().millisecondsSinceEpoch,
      sourceModule: SourceModule.ledger,
      feeMinor: 0,
      discountMinor: discountMinor,
      excludeFromStats: excludeFromStats,
      excludeFromBudget: false,
      isReimbursable: false,
      updatedAt: 0,
      deleted: false,
      dirty: false,
    );
  }

  test('支出按实付金额计入，带负号', () {
    expect(
      dayGroupAmountText(<Transaction>[
        txn(type: TxnType.expense, amountMinor: 5000, discountMinor: 300),
      ]),
      '-¥47.00',
    );
  });

  test('收支混合取净额，带正负号', () {
    expect(
      dayGroupAmountText(<Transaction>[
        txn(type: TxnType.income, amountMinor: 10000),
        txn(type: TxnType.expense, amountMinor: 4700),
      ]),
      '+¥53.00',
    );
  });

  test('转账与不计收支项不参与金额', () {
    expect(
      dayGroupAmountText(<Transaction>[
        txn(type: TxnType.transfer, amountMinor: 99900),
        txn(
          type: TxnType.expense,
          amountMinor: 99900,
          excludeFromStats: true,
        ),
      ]),
      isNull,
    );
  });

  test('净额为 0 时不显示金额，只保留笔数', () {
    expect(
      dayGroupAmountText(<Transaction>[
        txn(type: TxnType.income, amountMinor: 3000),
        txn(type: TxnType.expense, amountMinor: 3000),
      ]),
      isNull,
    );
  });
}
