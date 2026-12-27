import 'package:drift/drift.dart';

import '../../../database/app_database.dart';
import '../../../database/sync_enqueue.dart';
import '../../../domain/enums.dart';
import '../../../sync/record_codec.dart';

/// 合并「同名同类型同父」的重复分类（幂等，启动 / 同步后可安全重复运行）。
///
/// 根因：原生端默认分类树与云端同步拉回的分类树各自用 UUID v7 生成主键，
/// 多设备（或 Web 首次全量拉取）汇合后，同一类目会以两个不同 ID 同时存在；
/// 云端同步按 ID 做 LWW，无法自动识别并合并同名行，于是「记一笔」的分类网格
/// 出现重复格子，且同一类目的流水被拆到两个 ID 下，统计也会分裂。
///
/// 合并口径（保守，只合并完全等价的非系统分类）：
///  - 名称、type、parentId（一级均为 null）完全相同，且都未删除；
///  - 主分类优先选 `syncedAt != null`（云端已确认，避免把云端主行删掉），
///    其次引用流水更多、sortOrder 更小、ID 字典序更小者；
///  - 把流水 / 预算 / 记账模板对副本 ID 的引用重定向到主分类，
///    参与同步的表同步标记 dirty 并入队，保证其他设备也收敛；
///  - 副本名下的子分类改挂主分类（若因此产生新的同名子分类，下一轮继续合并）；
///  - 副本软删除并入队 delete，使云端与其他设备不再 resurrect 它。
///
/// 返回本次合并掉的副本数量（0 表示本来就干净）。
Future<int> dedupeDuplicateCategories(AppDatabase db) async {
  int totalRemoved = 0;
  // 子分类改挂主分类后可能与主分类下已有子类同名，最多再收敛几轮。
  for (int round = 0; round < 4; round++) {
    final int removed = await _mergeOnce(db);
    totalRemoved += removed;
    if (removed == 0) break;
  }
  return totalRemoved;
}

Future<int> _mergeOnce(AppDatabase db) async {
  final int now = DateTime.now().toUtc().millisecondsSinceEpoch;
  final List<Category> all = await (db.select(db.categories)
        ..where((Categories t) => t.deleted.equals(false)))
      .get();
  if (all.length < 2) return 0;

  // 统计每个分类 ID 被多少条流水引用，作为选主依据之一。
  final Map<String, int> txnCount = <String, int>{};
  final List<TypedResult> countRows = await (db.selectOnly(db.transactions)
        ..addColumns(<Expression<Object>>[
          db.transactions.categoryId,
          db.transactions.id.count(),
        ])
        ..where(db.transactions.deleted.equals(false))
        ..groupBy(<Expression<Object>>[db.transactions.categoryId]))
      .get();
  for (final TypedResult row in countRows) {
    final String? cid = row.read(db.transactions.categoryId);
    final int? count = row.read(db.transactions.id.count());
    if (cid != null && count != null) txnCount[cid] = count;
  }

  // 严格按 (name, type, parentId) 分组；系统分类不参与合并。
  final Map<(String, int, String?), List<Category>> groups =
      <(String, int, String?), List<Category>>{};
  for (final Category c in all) {
    if (c.isSystem) continue;
    groups.putIfAbsent((c.name, c.type.index, c.parentId), () => <Category>[])
        .add(c);
  }

  int removed = 0;
  for (final List<Category> group in groups.values) {
    if (group.length < 2) continue;
    final List<Category> sorted = <Category>[...group]
      ..sort((Category a, Category b) {
        // 云端已确认者优先留下，避免删掉云端主行。
        final int sa = a.syncedAt == null ? 0 : 1;
        final int sb = b.syncedAt == null ? 0 : 1;
        if (sa != sb) return sb.compareTo(sa);
        final int ca = txnCount[a.id] ?? 0;
        final int cb = txnCount[b.id] ?? 0;
        if (ca != cb) return cb.compareTo(ca);
        if (a.sortOrder != b.sortOrder) {
          return a.sortOrder.compareTo(b.sortOrder);
        }
        return a.id.compareTo(b.id);
      });
    final Category primary = sorted.first;

    for (final Category dup in sorted.skip(1)) {
      await _repointReferences(db, primary.id, dup.id, now);
      await _reparentChildren(db, primary.id, dup.id, now);
      await (db.update(db.categories)
            ..where((Categories t) => t.id.equals(dup.id)))
          .write(
        CategoriesCompanion(
          deleted: const Value<bool>(true),
          isArchived: const Value<bool>(true),
          dirty: const Value<bool>(true),
          updatedAt: Value<int>(now),
        ),
      );
      await enqueueSyncOp(
        db,
        table: SyncTables.categories,
        recordId: dup.id,
        opType: SyncOpType.delete,
        updatedAt: now,
      );
      removed++;
    }
  }
  return removed;
}

/// 把 [dupId] 的业务引用改指向 [primaryId]。
Future<void> _repointReferences(
  AppDatabase db,
  String primaryId,
  String dupId,
  int now,
) async {
  // 流水：参与同步，需 dirty + 入队。
  final List<Transaction> txns = await (db.select(db.transactions)
        ..where((Transactions t) => t.categoryId.equals(dupId)))
      .get();
  for (final Transaction t in txns) {
    await (db.update(db.transactions)
          ..where((Transactions x) => x.id.equals(t.id)))
        .write(
      TransactionsCompanion(
        categoryId: Value<String?>(primaryId),
        dirty: const Value<bool>(true),
        updatedAt: Value<int>(now),
      ),
    );
    await enqueueSyncOp(
      db,
      table: SyncTables.transactions,
      recordId: t.id,
      opType: SyncOpType.update,
      updatedAt: now,
    );
  }

  // 预算：参与同步，需 dirty + 入队。
  final List<Budget> budgets = await (db.select(db.budgets)
        ..where((Budgets b) => b.categoryId.equals(dupId)))
      .get();
  for (final Budget b in budgets) {
    await (db.update(db.budgets)..where((Budgets x) => x.id.equals(b.id)))
        .write(
      BudgetsCompanion(
        categoryId: Value<String?>(primaryId),
        dirty: const Value<bool>(true),
        updatedAt: Value<int>(now),
      ),
    );
    await enqueueSyncOp(
      db,
      table: SyncTables.budgets,
      recordId: b.id,
      opType: SyncOpType.update,
      updatedAt: now,
    );
  }

  // 记账模板：纯本地偏好，不入同步队列。
  await (db.update(db.recordTemplates)
        ..where((RecordTemplates t) => t.categoryId.equals(dupId)))
      .write(
    RecordTemplatesCompanion(
      categoryId: Value<String?>(primaryId),
    ),
  );
}

/// 把副本名下的子分类改挂到主分类，并同步入队。
Future<void> _reparentChildren(
  AppDatabase db,
  String primaryId,
  String dupId,
  int now,
) async {
  final List<Category> children = await (db.select(db.categories)
        ..where(
          (Categories t) =>
              t.parentId.equals(dupId) & t.deleted.equals(false),
        ))
      .get();
  for (final Category child in children) {
    await (db.update(db.categories)
          ..where((Categories t) => t.id.equals(child.id)))
        .write(
      CategoriesCompanion(
        parentId: Value<String?>(primaryId),
        dirty: const Value<bool>(true),
        updatedAt: Value<int>(now),
      ),
    );
    await enqueueSyncOp(
      db,
      table: SyncTables.categories,
      recordId: child.id,
      opType: SyncOpType.update,
      updatedAt: now,
    );
  }
}
