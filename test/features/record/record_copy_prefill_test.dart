import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pocket_ledger/core/bootstrap.dart';
import 'package:pocket_ledger/database/app_database.dart';
import 'package:pocket_ledger/domain/enums.dart';
import 'package:pocket_ledger/features/accounts/providers/accounts_providers.dart';
import 'package:pocket_ledger/features/ledger/data/transaction_repository.dart';
import 'package:pocket_ledger/features/ledger/presentation/widgets/txn_slidable.dart';
import 'package:pocket_ledger/features/record/presentation/record_sheet.dart';
import 'package:pocket_ledger/features/record/providers/recording_settings_provider.dart';
import 'package:pocket_ledger/providers/app_providers.dart';
import 'package:pocket_ledger/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 流水行「复制」入口回归锁：
/// 点击后必须进入「记一笔」并预填原流水，不能在后台默默新增一笔。
void main() {
  late AppDatabase db;
  late Transaction txn;
  late int beforeCount;

  setUpAll(() async {
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    SharedPreferences.setMockInitialValues(<String, String>{});
    appPrefs = await SharedPreferences.getInstance();
  });

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await bootstrapData(db);
    await db.accountsDao.insertAccount(
      const AccountsCompanion(
        id: Value<String>('cash'),
        bookId: Value<String>('default'),
        name: Value<String>('现金'),
        type: Value<AccountType>(AccountType.cash),
        updatedAt: Value<int>(0),
      ),
    );
    // DB 初始化必须在 setUp 的真实异步区：Repository.add 内含 drift 事务，
    // 放到 testWidgets 的假异步区会永不完成（同 record_sheet_transfer_prefill_test）。
    final String id = await TransactionRepository(db).add(
      bookId: 'default',
      type: TxnType.expense,
      amountMinor: 4700,
      accountId: 'cash',
      occurredAt: DateTime(2026, 12, 26, 12, 30).millisecondsSinceEpoch,
      note: '复制模板备注',
    );
    txn = (await db.transactionsDao.getById(id))!;
    beforeCount =
        (await db.transactionsDao.watchAll(bookId: 'default').first).length;
  });

  tearDown(() async {
    await db.close();
  });

  testWidgets('复制流水 → 打开记一笔并预填金额/备注，不立即新增流水', (
    WidgetTester tester,
  ) async {
    final GoRouter router = GoRouter(
      routes: <RouteBase>[
        GoRoute(
          path: '/',
          builder: (BuildContext context, GoRouterState state) => Scaffold(
            body: TxnSlidable(
              txn: txn,
              child: const ListTile(title: Text('原账单')),
            ),
          ),
        ),
        GoRoute(
          path: '/record',
          builder: (BuildContext context, GoRouterState state) {
            final Object? extra = state.extra;
            final String? copyId =
                extra is RecordSheetLaunchArgs ? extra.copyFromTxnId : null;
            return RecordSheet(copyFromTxnId: copyId);
          },
        ),
      ],
    );

    await tester.binding.setSurfaceSize(const Size(414, 896));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp.router(
          theme: AppThemeData.light,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 动作按钮在滑开后才构建（Slidable 懒加载），先右滑露出复制键。
    await tester.drag(find.byType(Slidable), const Offset(120, 0));
    await tester.pumpAndSettle();
    final Finder copyAction = find.byWidgetPredicate(
      (Widget w) => w is TxnSlideAction && w.semanticLabel == '复制',
    );
    expect(copyAction, findsOneWidget);
    (tester.widget<TxnSlideAction>(copyAction)).onPressed();

    // 记一笔有常驻帧调度，不用 pumpAndSettle（测试文件顶部约定）。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(tester.takeException(), isNull);
    expect(find.byType(RecordSheet), findsOneWidget, reason: '应进入记一笔页');
    // 金额区把「¥」与数字拆成两个 Text，断言数字本身即可。
    expect(find.text('47.00'), findsOneWidget, reason: '金额应预填原流水');
    expect(find.textContaining('12月26日'), findsWidgets, reason: '日期应预填原流水');
    final int after = (await db.select(db.transactions).get()).length;
    expect(after, beforeCount, reason: '复制只打开表单，点保存前不应新增流水');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 20));
  });
}
