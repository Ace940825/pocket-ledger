import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_ledger/database/app_database.dart';
import 'package:pocket_ledger/domain/enums.dart';
import 'package:pocket_ledger/features/record/domain/refund_amount.dart';

/// 退款口径回归锁：优惠减免不是真实支出，退款金额必须按实付计算。
void main() {
  Transaction txn(String id, int amount, int discount) => Transaction(
        id: id,
        bookId: 'default',
        type: TxnType.expense,
        amountMinor: amount,
        currency: 'CNY',
        accountId: 'cash',
        occurredAt: DateTime(2026, 12, 1, 12).toUtc().millisecondsSinceEpoch,
        sourceModule: SourceModule.ledger,
        feeMinor: 0,
        discountMinor: discount,
        excludeFromStats: false,
        excludeFromBudget: false,
        isReimbursable: false,
        updatedAt: 0,
        deleted: false,
        dirty: false,
      );

  test('单笔退款额 = 原价 − 优惠', () {
    expect(refundableMinor(txn('a', 10000, 2000)), 8000);
  });

  test('多笔合计同样按实付，不把优惠算进去', () {
    expect(
      refundableTotal(<Transaction>[
        txn('a', 10000, 2000),
        txn('b', 5000, 0),
      ]),
      13000,
    );
  });
}
