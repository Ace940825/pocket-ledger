import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pocket_ledger/database/app_database.dart';
import 'package:pocket_ledger/domain/enums.dart';
import 'package:pocket_ledger/features/categories/data/category_dedupe.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> addCategory({
    required String id,
    required String name,
    int? syncedAt,
    String? parentId,
    int sortOrder = 0,
    bool isSystem = false,
  }) =>
      db.categoriesDao.insertCategory(
        CategoriesCompanion(
          id: Value<String>(id),
          bookId: const Value<String>('default'),
          name: Value<String>(name),
          type: const Value<CategoryType>(CategoryType.expense),
          parentId: Value<String?>(parentId),
          sortOrder: Value<int>(sortOrder),
          isSystem: Value<bool>(isSystem),
          syncedAt: Value<int?>(syncedAt),
          updatedAt: const Value<int>(1000),
        ),
      );

  Future<void> addTxn(String id, String? categoryId) =>
      db.into(db.transactions).insert(
            TransactionsCompanion(
              id: Value<String>(id),
              bookId: const Value<String>('default'),
              type: const Value<TxnType>(TxnType.expense),
              amountMinor: const Value<int>(100),
              accountId: const Value<String>('acc'),
              categoryId: Value<String?>(categoryId),
              occurredAt: const Value<int>(1000),
              sourceModule: const Value<SourceModule>(SourceModule.ledger),
              updatedAt: const Value<int>(1000),
            ),
          );

  test('合并同名同类型同父的重复分类并重定向流水与子分类', () async {
    // 模拟本地树（未同步）与云端树（已同步）各自生成不同 UUID 的同名分类。
    await addCategory(id: 'local-1', name: '餐饮', sortOrder: 2);
    await addCategory(id: 'cloud-1', name: '餐饮', syncedAt: 9999, sortOrder: 0);
    await addCategory(id: 'local-sub', name: '早餐', parentId: 'local-1');
    await addCategory(id: 'cloud-sub', name: '午餐', parentId: 'cloud-1');

    await addTxn('txn-local', 'local-1');
    await addTxn('txn-cloud', 'cloud-1');

    final int removed = await dedupeDuplicateCategories(db);
    expect(removed, 1);

    final List<Category> alive = await (db.select(db.categories)
          ..where((t) => t.deleted.equals(false) & t.name.equals('餐饮')))
        .get();
    expect(alive.length, 1);
    // 云端已确认的那份作为主分类留下。
    expect(alive.single.id, 'cloud-1');

    final List<Transaction> txns = await db.select(db.transactions).get();
    for (final Transaction t in txns) {
      expect(t.categoryId, 'cloud-1');
    }

    final List<Category> children = await (db.select(db.categories)
          ..where((t) => t.deleted.equals(false) & t.parentId.isNotNull()))
        .get();
    expect(
      children.map((Category c) => c.id).toSet(),
      <String>{'local-sub', 'cloud-sub'},
    );
    for (final Category c in children) {
      expect(c.parentId, 'cloud-1');
    }

    final List<PendingOp> ops = await db.pendingOpsDao.pending();
    expect(
      ops.any(
        (PendingOp o) =>
            o.targetTable == 'categories' &&
            o.recordId == 'local-1' &&
            o.opType == SyncOpType.delete,
      ),
      isTrue,
    );
    expect(
      ops.any(
        (PendingOp o) =>
            o.targetTable == 'transactions' && o.recordId == 'txn-local',
      ),
      isTrue,
    );

    // 幂等：再跑一次不应再合并任何记录。
    expect(await dedupeDuplicateCategories(db), 0);
  });

  test('收入与支出同名、系统分类不被误合并，父合并后同名子类随之收敛', () async {
    await addCategory(id: 'exp', name: '其他');
    await db.categoriesDao.insertCategory(
      const CategoriesCompanion(
        id: Value<String>('inc'),
        bookId: Value<String>('default'),
        name: Value<String>('其他'),
        type: Value<CategoryType>(CategoryType.income),
        updatedAt: Value<int>(1000),
      ),
    );
    await addCategory(id: 'sys', name: '退款', isSystem: true);
    await addCategory(id: 'sys-dup', name: '退款', isSystem: true);
    await addCategory(id: 'p1', name: '餐饮');
    await addCategory(id: 'p2', name: '餐饮');
    await addCategory(id: 'c1', name: '早餐', parentId: 'p1');
    await addCategory(id: 'c2', name: '早餐', parentId: 'p2');

    // 收入/支出同名「其他」与两个系统「退款」不合并；
    // 两个「餐饮」合并后，c1/c2 改挂同一父导致同名，下一轮随之合并。
    expect(await dedupeDuplicateCategories(db), 2);

    final List<Category> alive = await (db.select(db.categories)
          ..where((t) => t.deleted.equals(false)))
        .get();
    expect(
      alive.map((Category c) => c.id).toSet(),
      <String>{'exp', 'inc', 'sys', 'sys-dup', 'p1', 'c1'},
    );
    expect(await dedupeDuplicateCategories(db), 0);
  });
}
