import '../../../database/app_database.dart';

/// 可退金额（分）：一律按**实付**口径，优惠减免不是真实支出，不能退给用户。
int refundableMinor(Transaction txn) => txn.amountMinor - txn.discountMinor;

/// 多笔原账单的可退合计，与单笔口径一致。
int refundableTotal(Iterable<Transaction> txns) => txns.fold<int>(
      0,
      (int sum, Transaction txn) => sum + refundableMinor(txn),
    );
