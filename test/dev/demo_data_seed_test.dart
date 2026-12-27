import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pocket_ledger/core/bootstrap.dart';
import 'package:pocket_ledger/database/app_database.dart';
import 'package:pocket_ledger/dev/demo_data_seed.dart';

void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await bootstrapData(db);
  });

  tearDown(() async {
    await db.close();
  });

  Future<int> countTxns() async {
    final Expression<int> cnt = db.transactions.id.count();
    final TypedResult? row = await (db.selectOnly(db.transactions)
          ..addColumns(<Expression<Object>>[cnt])
          ..where(db.transactions.deleted.equals(false)))
        .getSingleOrNull();
    return row?.read(cnt) ?? 0;
  }

  Future<int> countDemoAccounts() async {
    final Expression<int> cnt = db.accounts.id.count();
    final TypedResult? row = await (db.selectOnly(db.accounts)
          ..addColumns(<Expression<Object>>[cnt])
          ..where(db.accounts.deleted.equals(false) &
              db.accounts.name.like('$kDemoPrefix%')))
        .getSingleOrNull();
    return row?.read(cnt) ?? 0;
  }

  test('注入一年全模块演示数据，统计齐全且无异常', () async {
    final DemoSeedReport report = await seedDemoData(db, year: 2026);

    expect(report.skipped, isFalse);
    expect(report.rangeStart, DateTime.utc(2026, 1, 1));
    expect(report.rangeEnd, DateTime.utc(2026, 12, 31, 23, 59));

    expect(report.accounts, 11);
    expect(report.transactions, greaterThanOrEqualTo(12 * 20));
    expect(report.transfers, greaterThanOrEqualTo(12 * 2));
    expect(report.categories, 13);
    expect(report.tags, 6);
    expect(report.lendRecords, 3);
    expect(report.investmentHoldings, 2);
    expect(report.investmentTrades, 3);
    expect(report.reimbursements, 2);
    expect(report.savingsGoals, 2);
    expect(report.savingsDeposits, 12);
    expect(report.installmentPlans, 1);
    expect(report.budgets, 4);
    expect(report.inventoryItems, 2);
    expect(report.recordTemplates, 3);
    expect(report.importRecords, 1);
    expect(report.totalObjects, greaterThan(350));
  });

  test('数据真实落库：流水/账户/借还/投资/报销/储蓄/分期/预算/物品均在表中', () async {
    await seedDemoData(db, year: 2026);

    expect(await countTxns(), greaterThanOrEqualTo(12 * 20));
    expect(await countDemoAccounts(), 11);

    expect((await db.select(db.lendRecords).get()).length, 3);
    expect((await db.select(db.investmentHoldings).get()).length, 2);
    expect((await db.select(db.reimbursements).get()).length, 2);
    expect((await db.select(db.savingsGoals).get()).length, 2);
    expect((await db.select(db.savingsDeposits).get()).length, 12);
    expect((await db.select(db.installmentPlans).get()).length, 1);
    expect((await db.select(db.installmentPeriods).get()).length, 12);
    expect((await db.select(db.budgets).get()).length, 4);
    expect((await db.select(db.inventoryItems).get()).length, 2);
    expect((await db.select(db.recordTemplates).get()).length, 3);
    expect((await db.select(db.tags).get()).length, 5);
    expect((await db.select(db.tagCategories).get()).length, 1);
  });

  test('幂等：重复调用直接跳过，不产生重复数据', () async {
    final DemoSeedReport first = await seedDemoData(db, year: 2026);
    final int txnAfterFirst = await countTxns();

    final DemoSeedReport second = await seedDemoData(db, year: 2026);
    expect(second.skipped, isTrue);
    expect(second.totalObjects, 0);

    expect(await countTxns(), txnAfterFirst);
    expect(first.totalObjects, greaterThan(0));
  });

  test('同步队列已入队：pending_ops 有记录', () async {
    await seedDemoData(db, year: 2026);
    final Expression<int> cnt = db.pendingOps.localSeq.count();
    final TypedResult? row = await (db.selectOnly(db.pendingOps)
          ..addColumns(<Expression<Object>>[cnt]))
        .getSingleOrNull();
    expect((row?.read(cnt) ?? 0), greaterThan(0));
  });
}
