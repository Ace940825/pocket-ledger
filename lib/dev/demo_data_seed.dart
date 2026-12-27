/// 演示数据注入器：生成一整年（覆盖全部功能模块）的模拟账单数据。
///
/// 设计原则：
///  - **确定性**：固定随机种子，同样的 [seed] 永远生成同一批数据，便于复现截图/回归。
///  - **幂等**：以「账户名前缀 [kDemoPrefix]」判定是否已注入；重复调用直接跳过。
///  - **一致**：全部走各模块 Repository 的 add/recordBuy/addPlan 等入口，自动联动
///    账户余额、借还冲销、投资份额重算与 pending_ops 同步队列，而非裸写表。
///  - **隔离**：所有新建对象名称带 [kDemoPrefix] 前缀，方便在 UI 里辨认、也便于批量清理。
///
/// 用法（测试）：
/// ```dart
/// final db = AppDatabase(NativeDatabase.memory());
/// await bootstrapData(db);
/// final report = await seedDemoData(db);
/// ```
///
/// 用法（App 内临时开关）：在 main.dart 中 `bootstrapData` 之后按条件调用
/// `await seedDemoData(database)`。默认不开启，避免污染真实账本。
library;

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../database/app_database.dart';
import '../database/daos/tags_dao.dart';
import '../domain/enums.dart';
import '../features/accounts/data/account_repository.dart';
import '../features/budget/data/budget_repository.dart';
import '../features/categories/data/category_repository.dart';
import '../features/installment/data/installment_repository.dart';
import '../features/installment/domain/repeat_rule.dart';
import '../features/inventory/data/inventory_repository.dart';
import '../features/investment/data/investment_repository.dart';
import '../features/ledger/data/import_record_repository.dart';
import '../features/ledger/data/transaction_repository.dart';
import '../features/lend/data/lend_repository.dart';
import '../features/record/data/record_template_repository.dart';
import '../features/reimbursement/data/reimbursement_repository.dart';
import '../features/savings/data/savings_repository.dart';

/// 所有演示对象的名称前缀，用于幂等判定与 UI 辨认。
const String kDemoPrefix = '演示·';

/// 默认账本 ID（与 bootstrapData 一致）。
const String kDemoBookId = 'default';

/// 注入结果统计。
class DemoSeedReport {
  const DemoSeedReport({
    required this.skipped,
    required this.accounts,
    required this.transactions,
    required this.transfers,
    required this.categories,
    required this.tags,
    required this.lendRecords,
    required this.investmentHoldings,
    required this.investmentTrades,
    required this.reimbursements,
    required this.savingsGoals,
    required this.savingsDeposits,
    required this.installmentPlans,
    required this.budgets,
    required this.inventoryItems,
    required this.recordTemplates,
    required this.importRecords,
    required this.rangeStart,
    required this.rangeEnd,
  });

  final bool skipped;
  final int accounts;
  final int transactions;
  final int transfers;
  final int categories;
  final int tags;
  final int lendRecords;
  final int investmentHoldings;
  final int investmentTrades;
  final int reimbursements;
  final int savingsGoals;
  final int savingsDeposits;
  final int installmentPlans;
  final int budgets;
  final int inventoryItems;
  final int recordTemplates;
  final int importRecords;
  final DateTime rangeStart;
  final DateTime rangeEnd;

  int get totalObjects =>
      accounts +
      transactions +
      transfers +
      categories +
      tags +
      lendRecords +
      investmentHoldings +
      investmentTrades +
      reimbursements +
      savingsGoals +
      savingsDeposits +
      installmentPlans +
      budgets +
      inventoryItems +
      recordTemplates +
      importRecords;

  @override
  String toString() => 'DemoSeedReport(skipped: $skipped, total: $totalObjects, '
      'accounts: $accounts, txns: $transactions, transfers: $transfers, '
      'lend: $lendRecords, invest: $investmentHoldings+$investmentTrades, '
      'reimb: $reimbursements, savings: $savingsGoals/$savingsDeposits, '
      'installment: $installmentPlans, range: '
      '${rangeStart.toIso8601String().substring(0, 10)} ~ '
      '${rangeEnd.toIso8601String().substring(0, 10)})';
}

/// 确定性线性同余随机数（避免引入额外依赖）。
class _Rng {
  _Rng(this._seed);

  int _seed;

  int next() {
    _seed = (1103515245 * _seed + 12345) & 0x7fffffff;
    return _seed;
  }

  int between(int min, int max) => min + next() % (max - min + 1);

  double doubleBetween(double min, double max) =>
      min + (next() % 10000) / 10000 * (max - min);

  T pick<T>(List<T> list) => list[next() % list.length];
}

/// 生成并注入一整年演示数据。
///
/// 调用前需先执行 `bootstrapData(db)` 建好默认账本与系统分类。
/// [year] 指定要生成的年份，默认取当前年份；[seed] 控制随机序列。
/// 若检测到已注入过（存在 [kDemoPrefix] 前缀账户），返回 `skipped: true`。
Future<DemoSeedReport> seedDemoData(
  AppDatabase db, {
  int? year,
  int seed = 20261210,
}) async {
  final int targetYear = year ?? DateTime.now().year;
  final _Rng rng = _Rng(seed);
  final String bookId = kDemoBookId;

  // ── 幂等守卫：已注入则直接返回 ──────────────────────────────
  final int existing = await (db.selectOnly(db.accounts)
        ..addColumns([db.accounts.id.count()])
        ..where(db.accounts.name.like('$kDemoPrefix%') &
            db.accounts.deleted.equals(false)))
      .map((row) => row.read(db.accounts.id.count()) ?? 0)
      .getSingle();
  if (existing > 0) {
    return DemoSeedReport(
      skipped: true,
      accounts: 0,
      transactions: 0,
      transfers: 0,
      categories: 0,
      tags: 0,
      lendRecords: 0,
      investmentHoldings: 0,
      investmentTrades: 0,
      reimbursements: 0,
      savingsGoals: 0,
      savingsDeposits: 0,
      installmentPlans: 0,
      budgets: 0,
      inventoryItems: 0,
      recordTemplates: 0,
      importRecords: 0,
      rangeStart: DateTime.utc(targetYear, 1, 1),
      rangeEnd: DateTime.utc(targetYear, 12, 31),
    );
  }

  final AccountRepository accountRepo = AccountRepository(db);
  final TransactionRepository txnRepo = TransactionRepository(db);
  final CategoryRepository categoryRepo = CategoryRepository(db);
  final LendRepository lendRepo = LendRepository(db, txnRepo);
  final InvestmentRepository investRepo = InvestmentRepository(db, txnRepo);
  final ReimbursementRepository reimbRepo = ReimbursementRepository(db);
  final SavingsRepository savingsRepo = SavingsRepository(db);
  final InstallmentRepository installmentRepo = InstallmentRepository(db, txnRepo);
  final BudgetRepository budgetRepo = BudgetRepository(db);
  final InventoryRepository inventoryRepo = InventoryRepository(db);
  final RecordTemplateRepository templateRepo = RecordTemplateRepository(db);
  final ImportRecordRepository importRepo = ImportRecordRepository(db);
  final TagsDao tagsDao = db.tagsDao;

  final DateTime rangeStart = DateTime.utc(targetYear, 1, 1);
  final DateTime rangeEnd = DateTime.utc(targetYear, 12, 31, 23, 59);

  int nAccounts = 0,
      nTxns = 0,
      nTransfers = 0,
      nCategories = 0,
      nTags = 0,
      nLends = 0,
      nHoldings = 0,
      nTrades = 0,
      nReimbs = 0,
      nGoals = 0,
      nDeposits = 0,
      nPlans = 0,
      nBudgets = 0,
      nInventory = 0,
      nTemplates = 0,
      nImports = 0;

  int ts(int month, int day, [int hour = 12, int minute = 0]) =>
      DateTime.utc(targetYear, month, day, hour, minute).millisecondsSinceEpoch;

  // ── 1. 账户：覆盖现金 / 银行 / 信用卡 / 电子钱包 / 投资 / 应收 / 负债 ──
  final String cash = await accountRepo.restoreAccount(
    bookId: bookId,
    name: '$kDemoPrefix钱包现金',
    type: AccountType.cash,
    balanceMinor: 325000,
  );
  final String salaryCard = await accountRepo.restoreAccount(
    bookId: bookId,
    name: '$kDemoPrefix工资卡',
    type: AccountType.bankCard,
    balanceMinor: 18654000,
    iconKey: 'bank',
  );
  final String dailyCard = await accountRepo.restoreAccount(
    bookId: bookId,
    name: '$kDemoPrefix日常储蓄卡',
    type: AccountType.bankCard,
    balanceMinor: 4280000,
  );
  final String creditCard = await accountRepo.restoreAccount(
    bookId: bookId,
    name: '$kDemoPrefix信用卡',
    type: AccountType.creditCard,
    balanceMinor: -368000,
    creditLimitMinor: 5000000,
    billingDay: 5,
    dueDay: 25,
    dueGraceDays: 3,
  );
  final String alipay = await accountRepo.restoreAccount(
    bookId: bookId,
    name: '$kDemoPrefix支付宝',
    type: AccountType.alipay,
    balanceMinor: 1560000,
  );
  final String wechat = await accountRepo.restoreAccount(
    bookId: bookId,
    name: '$kDemoPrefix微信零钱',
    type: AccountType.wechat,
    balanceMinor: 780000,
  );
  final String fundAccount = await accountRepo.restoreAccount(
    bookId: bookId,
    name: '$kDemoPrefix基金账户',
    type: AccountType.fund,
    balanceMinor: 12000000,
  );
  final String lendAccount = await accountRepo.restoreAccount(
    bookId: bookId,
    name: '$kDemoPrefix借出账户',
    type: AccountType.lend,
    balanceMinor: 0,
  );
  final String reimbAccount = await accountRepo.restoreAccount(
    bookId: bookId,
    name: '$kDemoPrefix报销账户',
    type: AccountType.reimbursement,
    balanceMinor: 0,
  );
  final String huabei = await accountRepo.restoreAccount(
    bookId: bookId,
    name: '$kDemoPrefix花呗',
    type: AccountType.huabei,
    balanceMinor: -125000,
  );
  await accountRepo.restoreAccount(
    bookId: bookId,
    name: '$kDemoPrefix定期存款',
    type: AccountType.timeDeposit,
    balanceMinor: 3000000,
  );
  nAccounts = 11;
  final List<String> assetAccounts = <String>[
    cash, salaryCard, dailyCard, alipay, wechat, creditCard,
  ];

  // ── 2. 分类：收入 / 支出 / 转账 三大类，各若干子类 ──────────────
  Future<String> cat(String name, CategoryType type) async {
    final String id = await categoryRepo.ensureNamed(
      bookId: bookId,
      name: name,
      type: type,
    );
    nCategories++;
    return id;
  }

  final Map<String, String> expenseCats = <String, String>{
    '餐饮': await cat('${kDemoPrefix}餐饮', CategoryType.expense),
    '交通': await cat('${kDemoPrefix}交通', CategoryType.expense),
    '购物': await cat('${kDemoPrefix}购物', CategoryType.expense),
    '居住': await cat('${kDemoPrefix}居住', CategoryType.expense),
    '娱乐': await cat('${kDemoPrefix}娱乐', CategoryType.expense),
    '医疗': await cat('${kDemoPrefix}医疗', CategoryType.expense),
    '教育': await cat('${kDemoPrefix}教育', CategoryType.expense),
    '人情': await cat('${kDemoPrefix}人情', CategoryType.expense),
  };
  final Map<String, String> incomeCats = <String, String>{
    '工资': await cat('${kDemoPrefix}工资', CategoryType.income),
    '奖金': await cat('${kDemoPrefix}奖金', CategoryType.income),
    '理财': await cat('${kDemoPrefix}理财收益', CategoryType.income),
    '退款': await cat('${kDemoPrefix}退款', CategoryType.income),
    '兼职': await cat('${kDemoPrefix}兼职', CategoryType.income),
  };

  // ── 3. 标签：标签分组 + 标签 ────────────────────────────────
  final String tagCatId = const Uuid().v7();
  final int tagNow = ts(1, 1);
  await tagsDao.insertCategory(TagCategoriesCompanion(
    id: Value(tagCatId),
    bookId: Value(bookId),
    scope: Value(TagScope.general),
    name: Value('${kDemoPrefix}生活标签'),
    sortOrder: const Value<int>(0),
    updatedAt: Value(tagNow),
  ));
  nTags++; // 分组计 1
  const List<String> tagNames = <String>['必需', '可省', '旅行', '品质', '投资'];
  for (int i = 0; i < tagNames.length; i++) {
    await tagsDao.insertTag(TagsCompanion(
      id: Value(const Uuid().v7()),
      bookId: Value(bookId),
      scope: Value(TagScope.general),
      categoryId: Value(tagCatId),
      name: Value('${kDemoPrefix}${tagNames[i]}'),
      sortOrder: Value(i),
      updatedAt: Value(tagNow),
    ));
    nTags++;
  }

  // ── 4. 流水：一年 12 个月，每月工资 + 多笔日常支出 + 转账 ────────
  const List<String> expenseNotes = <String>[
    '午餐', '同事聚餐', '地铁通勤', '打车', '超市采购', '网购日用品',
    '房租', '水电燃气', '电影票', '健身房', '买药', '书店', '咖啡',
    '手机话费', '朋友生日礼物', '理发', '快递', '宠物用品',
  ];
  const Map<String, int> priceRange = <String, int>{
    '餐饮': 1500,
    '交通': 6000,
    '购物': 20000,
    '居住': 450000,
    '娱乐': 8000,
    '医疗': 15000,
    '教育': 20000,
    '人情': 30000,
  };

  final List<String> demoTxnIds = <String>[];

  for (int month = 1; month <= 12; month++) {
    // 工资：每月 10 号
    final String salaryId = await txnRepo.add(
      bookId: bookId,
      type: TxnType.income,
      amountMinor: 1850000 + rng.between(0, 12) * 10000,
      accountId: salaryCard,
      occurredAt: ts(month, 10, 9, 30),
      categoryId: incomeCats['工资'],
      note: '${targetYear}年${month}月工资',
      sourceModule: SourceModule.ledger,
      source: '演示数据',
      tags: <String>[kDemoPrefix + '必需'],
    );
    demoTxnIds.add(salaryId);
    nTxns++;

    // 每月 1~2 笔理财收益 / 兼职
    final int extraIncomeCount = rng.between(1, 2);
    for (int k = 0; k < extraIncomeCount; k++) {
      final bool isInvest = rng.next().isEven;
      final String id = await txnRepo.add(
        bookId: bookId,
        type: TxnType.income,
        amountMinor: isInvest
            ? rng.between(800, 4500) * 100
            : rng.between(3000, 12000) * 100,
        accountId: isInvest ? fundAccount : dailyCard,
        occurredAt: ts(month, rng.between(15, 27), 14, 20),
        categoryId: isInvest ? incomeCats['理财'] : incomeCats['兼职'],
        note: isInvest ? '基金分红' : '周末兼职收入',
        sourceModule: SourceModule.ledger,
        source: '演示数据',
      );
      demoTxnIds.add(id);
      nTxns++;
    }

    // 日常支出：每月 18~26 笔
    final int expenseCount = rng.between(18, 26);
    for (int i = 0; i < expenseCount; i++) {
      final String catKey = rng.pick(expenseCats.keys.toList());
      final int maxMinor = priceRange[catKey] ?? 10000;
      final int amount = rng.between(1, maxMinor);
      final String accountId = rng.pick(assetAccounts);
      final int day = rng.between(1, 28);
      final String note = rng.pick(expenseNotes);
      final String? tag = rng.next() % 3 == 0
          ? null
          : kDemoPrefix + rng.pick(tagNames);
      final bool reimb = catKey == '交通' && rng.next() % 5 == 0;

      final String id = await txnRepo.add(
        bookId: bookId,
        type: TxnType.expense,
        amountMinor: amount,
        accountId: accountId,
        occurredAt: ts(month, day, rng.between(7, 22), rng.between(0, 59)),
        categoryId: expenseCats[catKey],
        note: '$note（${month}月）',
        sourceModule: SourceModule.ledger,
        source: '演示数据',
        tags: tag == null ? null : <String>[tag],
        isReimbursable: reimb,
        excludeFromStats: false,
        placeName: rng.next() % 4 == 0 ? '示例地点' : null,
      );
      demoTxnIds.add(id);
      nTxns++;
    }

    // 转账：每月 2~3 笔（工资卡 → 支付宝 / 微信 / 日常卡）
    final int transferCount = rng.between(2, 3);
    for (int i = 0; i < transferCount; i++) {
      final String target = rng.pick(<String>[alipay, wechat, dailyCard]);
      await txnRepo.transfer(
        bookId: bookId,
        fromAccountId: salaryCard,
        toAccountId: target,
        amountMinor: rng.between(50000, 300000),
        occurredAt: ts(month, rng.between(2, 28), 10, 0),
        note: '${month}月内部划转',
      );
      nTransfers++;
    }
  }

  // 退款（来自 SourceModule.refund，覆盖退款来源模块）
  final String refundId = await txnRepo.add(
    bookId: bookId,
    type: TxnType.income,
    amountMinor: 29900,
    accountId: alipay,
    occurredAt: ts(6, 18, 16, 45),
    categoryId: incomeCats['退款'],
    note: '演示·商品退货退款',
    sourceModule: SourceModule.refund,
    source: '演示数据',
  );
  demoTxnIds.add(refundId);
  nTxns++;

  // ── 5. 借还：借出 / 借入，进行中 / 已结清 / 已核销 ──────────────
  await lendRepo.add(
    bookId: bookId,
    direction: LendDirection.lendOut,
    status: LendStatus.ongoing,
    counterparty: '${kDemoPrefix}张三',
    amountMinor: 500000,
    repaidMinor: 120000,
    occurredAt: ts(2, 15),
    dueAt: ts(8, 15),
    note: '朋友借款（部分归还）',
    accountId: lendAccount,
  );
  nLends++;
  await lendRepo.add(
    bookId: bookId,
    direction: LendDirection.borrowIn,
    status: LendStatus.settled,
    counterparty: '${kDemoPrefix}李四',
    amountMinor: 300000,
    repaidMinor: 300000,
    occurredAt: ts(3, 8),
    dueAt: ts(5, 8),
    note: '已结清借款',
    accountId: lendAccount,
  );
  nLends++;
  await lendRepo.add(
    bookId: bookId,
    direction: LendDirection.lendOut,
    status: LendStatus.writtenOff,
    counterparty: '${kDemoPrefix}王五',
    amountMinor: 80000,
    occurredAt: ts(4, 20),
    note: '坏账核销示例',
    accountId: lendAccount,
  );
  nLends++;

  // ── 6. 投资：持仓 + 买入/卖出流水 ───────────────────────────
  final String stockHolding = await investRepo.add(
    bookId: bookId,
    symbol: 'DEMO600',
    name: '${kDemoPrefix}示范股票',
    type: InvestmentType.stock,
    quantityMicros: 100 * 1000000,
    avgCostMinor: 1500,
    currentPriceMinor: 1680,
    accountId: fundAccount,
  );
  nHoldings++;
  final String fundHolding = await investRepo.add(
    bookId: bookId,
    symbol: 'DEMOFUND',
    name: '${kDemoPrefix}示范基金',
    type: InvestmentType.fund,
    quantityMicros: 500 * 1000000,
    avgCostMinor: 200,
    currentPriceMinor: 218,
    accountId: fundAccount,
  );
  nHoldings++;

  await investRepo.recordBuy(
    bookId: bookId,
    holdingId: stockHolding,
    symbol: 'DEMO600',
    name: '${kDemoPrefix}示范股票',
    type: InvestmentType.stock,
    amountMinor: 150000,
    priceMinor: 1500,
    feeMinor: 500,
    accountId: fundAccount,
    note: '首次建仓',
    occurredAt: ts(3, 12),
  );
  nTrades++;
  await investRepo.recordBuy(
    bookId: bookId,
    holdingId: fundHolding,
    symbol: 'DEMOFUND',
    name: '${kDemoPrefix}示范基金',
    type: InvestmentType.fund,
    amountMinor: 100000,
    priceMinor: 200,
    accountId: fundAccount,
    note: '定投',
    occurredAt: ts(5, 6),
  );
  nTrades++;
  await investRepo.recordSell(
    bookId: bookId,
    holdingId: stockHolding,
    amountMinor: 33600,
    priceMinor: 1680,
    feeMinor: 300,
    accountId: fundAccount,
    note: '部分止盈 20 股',
    occurredAt: ts(9, 22),
  );
  nTrades++;
  await investRepo.updatePrice(stockHolding, 1750);

  // ── 7. 报销：待报销 / 已报销（已报销含收入流水 + 抵扣） ─────────
  final String pendingReimb = await reimbRepo.add(
    bookId: bookId,
    title: '${kDemoPrefix}出差住宿待报销',
    status: ReimbursementStatus.pending,
    amountMinor: 68000,
    payer: '${kDemoPrefix}我',
    target: '公司',
    occurredAt: ts(7, 14),
    note: '差旅报销待提交',
    accountId: reimbAccount,
  );
  nReimbs++;
  final String doneReimb = await reimbRepo.add(
    bookId: bookId,
    title: '${kDemoPrefix}客户拜访交通费',
    status: ReimbursementStatus.reimbursed,
    amountMinor: 24500,
    payer: '${kDemoPrefix}我',
    target: '公司',
    occurredAt: ts(8, 9),
    receivedAt: ts(8, 25),
    note: '已收到报销款',
    accountId: reimbAccount,
  );
  nReimbs++;
  // 已报销记录配一笔收入流水并做抵扣
  final String reimbIncomeId = await txnRepo.add(
    bookId: bookId,
    type: TxnType.income,
    amountMinor: 24500,
    accountId: dailyCard,
    occurredAt: ts(8, 25, 11, 0),
    categoryId: incomeCats['退款'],
    note: '${kDemoPrefix}报销款到账',
    sourceModule: SourceModule.reimbursement,
    relatedId: doneReimb,
    source: '演示数据',
  );
  demoTxnIds.add(reimbIncomeId);
  nTxns++;
  await reimbRepo.deduct(doneReimb, 24500, incomeTransactionId: reimbIncomeId);
  // 待报销记录也关联一笔支出流水
  final String pendingExpenseId = await txnRepo.add(
    bookId: bookId,
    type: TxnType.expense,
    amountMinor: 68000,
    accountId: creditCard,
    occurredAt: ts(7, 14, 19, 30),
    categoryId: expenseCats['居住'],
    note: '${kDemoPrefix}代垫住宿费',
    sourceModule: SourceModule.reimbursement,
    relatedId: pendingReimb,
    isReimbursable: true,
    source: '演示数据',
  );
  demoTxnIds.add(pendingExpenseId);
  nTxns++;

  // ── 8. 储蓄：固定目标 + 弹性目标 + 每日存款 ──────────────────
  final String goal1 = await savingsRepo.add(
    bookId: bookId,
    name: '${kDemoPrefix}年度旅行基金',
    targetMinor: 2000000,
    currentMinor: 860000,
    accountId: dailyCard,
    sourceAccountId: salaryCard,
    deadlineAt: ts(12, 31),
    note: '年底去旅行',
    mode: 'monthly12',
  );
  nGoals++;
  await savingsRepo.add(
    bookId: bookId,
    name: '${kDemoPrefix}应急备用金',
    targetMinor: 5000000,
    currentMinor: 1200000,
    accountId: dailyCard,
    mode: 'flexible',
    note: '6 个月生活费',
  );
  nGoals++;
  for (int i = 0; i < 12; i++) {
    final int month = i + 1;
    await savingsRepo.depositDay(
      goalId: goal1,
      dayIndex: i,
      amountMinor: 50000 + rng.between(0, 10) * 1000,
      note: '${month}月定存',
    );
    nDeposits++;
  }

  // ── 9. 分期：12 期消费分期，部分期次已还 ──────────────────────
  final String plan = await installmentRepo.addPlan(
    bookId: bookId,
    title: '${kDemoPrefix}家电分期',
    totalMinor: 1200000,
    totalPeriods: 12,
    firstDueAt: ts(1, 15),
    accountId: huabei,
    note: '冰箱洗衣机套装',
    repeatRule: const InstallmentRepeatRule(
      unit: RepeatUnit.month,
      interval: 1,
      monthDay: 15,
    ),
  );
  nPlans++;
  // 标记前 6 期已还（走仓储触发还款流水）
  final List<dynamic> periods = await (db.select(db.installmentPeriods)
        ..where((p) => p.planId.equals(plan)))
      .get();
  for (final dynamic p in periods.take(6)) {
    await installmentRepo.togglePeriodPaid(p.id as String, paid: true);
  }

  // ── 10. 预算：总预算 + 分类预算，月/季/年 ────────────────────
  await budgetRepo.add(
    bookId: bookId,
    scope: BudgetScope.overall,
    period: BudgetPeriod.monthly,
    amountMinor: 600000,
    year: targetYear,
    periodIndex: 1,
  );
  nBudgets++;
  await budgetRepo.add(
    bookId: bookId,
    scope: BudgetScope.overall,
    period: BudgetPeriod.yearly,
    amountMinor: 7200000,
    year: targetYear,
    periodIndex: 0,
  );
  nBudgets++;
  await budgetRepo.add(
    bookId: bookId,
    scope: BudgetScope.category,
    period: BudgetPeriod.monthly,
    amountMinor: 150000,
    year: targetYear,
    periodIndex: 1,
    categoryId: expenseCats['餐饮'],
  );
  nBudgets++;
  await budgetRepo.add(
    bookId: bookId,
    scope: BudgetScope.category,
    period: BudgetPeriod.quarterly,
    amountMinor: 900000,
    year: targetYear,
    periodIndex: 1,
    categoryId: expenseCats['购物'],
  );
  nBudgets++;

  // ── 11. 物品资产：贵重物品 + 不动产 ──────────────────────────
  await inventoryRepo.add(
    bookId: bookId,
    name: '${kDemoPrefix}笔记本电脑',
    itemType: InventoryItemType.valuables,
    purchasePriceMinor: 899900,
    currentValueMinor: 520000,
    purchasedAt: ts(4, 10),
    category: '电子产品',
    usageStatus: UsageStatus.inUse,
    assetStatus: AssetStatus.active,
    note: '主力开发机',
  );
  nInventory++;
  await inventoryRepo.add(
    bookId: bookId,
    name: '${kDemoPrefix}自住房',
    itemType: InventoryItemType.realEstate,
    purchasePriceMinor: 180000000,
    currentValueMinor: 210000000,
    purchasedAt: ts(6, 1),
    category: '住宅',
    address: '示例地址',
    holdingCostType: HoldingCostType.perDay,
    holdingCostAmountMinor: 2000,
    usageStatus: UsageStatus.inUse,
    note: '自住',
  );
  nInventory++;

  // ── 12. 记账模板：支出 / 收入 / 转账各一个 ────────────────────
  await templateRepo.add(
    bookId: bookId,
    name: '${kDemoPrefix}`午餐模板',
    tabIndex: 0,
    amountMinor: 3500,
    accountId: alipay,
    categoryId: expenseCats['餐饮'],
    note: '快捷记午餐',
  );
  nTemplates++;
  await templateRepo.add(
    bookId: bookId,
    name: '${kDemoPrefix}工资模板',
    tabIndex: 1,
    accountId: salaryCard,
    categoryId: incomeCats['工资'],
  );
  nTemplates++;
  await templateRepo.add(
    bookId: bookId,
    name: '${kDemoPrefix}转生活费',
    tabIndex: 2,
    accountId: salaryCard,
    toAccountId: dailyCard,
    amountMinor: 200000,
  );
  nTemplates++;

  // ── 13. 导入记录：模拟一条历史导入 ──────────────────────────
  await importRepo.insert(ImportRecord(
    id: const Uuid().v7(),
    source: 'demo',
    sourceLabel: '${kDemoPrefix}账单导入',
    importedCount: demoTxnIds.length,
    skippedCount: 2,
    createdAt: ts(10, 1),
    failReasons: const <String>['格式不符（演示）', '重复行（演示）'],
    txnIds: List<String>.from(demoTxnIds),
    accountIds: <String>[cash],
    accountNames: <String>['$kDemoPrefix钱包现金', '$kDemoPrefix工资卡'],
  ));
  nImports++;

  return DemoSeedReport(
    skipped: false,
    accounts: nAccounts,
    transactions: nTxns,
    transfers: nTransfers,
    categories: nCategories,
    tags: nTags,
    lendRecords: nLends,
    investmentHoldings: nHoldings,
    investmentTrades: nTrades,
    reimbursements: nReimbs,
    savingsGoals: nGoals,
    savingsDeposits: nDeposits,
    installmentPlans: nPlans,
    budgets: nBudgets,
    inventoryItems: nInventory,
    recordTemplates: nTemplates,
    importRecords: nImports,
    rangeStart: rangeStart,
    rangeEnd: rangeEnd,
  );
}
