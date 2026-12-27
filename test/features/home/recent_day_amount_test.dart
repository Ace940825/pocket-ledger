import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_ledger/database/app_database.dart';
import 'package:pocket_ledger/domain/enums.dart';
import 'package:pocket_ledger/features/accounts/providers/accounts_providers.dart';
import 'package:pocket_ledger/features/budget/providers/budget_providers.dart';
import 'package:pocket_ledger/features/home/presentation/home_page.dart';
import 'package:pocket_ledger/features/ledger/providers/ledger_providers.dart';
import 'package:pocket_ledger/features/lend/providers/lend_providers.dart';
import 'package:pocket_ledger/shared/widgets/day_group_header.dart';

/// 首页「最近流水」日分组头笔数旁的统计金额：
/// 两页共用同一个 DayGroupHeader，这里锁住首页确实把分组金额传进去了。
void main() {
  Transaction txn(TxnType type, int amountMinor) => Transaction(
        id: '${type.name}_$amountMinor',
        bookId: 'default',
        type: type,
        amountMinor: amountMinor,
        currency: 'CNY',
        accountId: 'acc1',
        occurredAt: DateTime(2026, 12, 26, 12).toUtc().millisecondsSinceEpoch,
        sourceModule: SourceModule.ledger,
        feeMinor: 0,
        discountMinor: 0,
        excludeFromStats: false,
        excludeFromBudget: false,
        isReimbursable: false,
        updatedAt: 0,
        deleted: false,
        dirty: false,
      );

  Widget wrap(List<Transaction> recent) => ProviderScope(
        overrides: <Override>[
          netAssetsProvider.overrideWithValue(const AsyncValue<int>.data(0)),
          totalAssetsProvider.overrideWithValue(const AsyncValue<int>.data(0)),
          totalLiabilitiesProvider.overrideWithValue(
            const AsyncValue<int>.data(0),
          ),
          borrowInOngoingProvider.overrideWith(
            (Ref ref) => Stream<int>.value(0),
          ),
          monthBudgetSummaryProvider(CategoryType.expense).overrideWithValue(
            (total: 0, spent: 0, remaining: 0),
          ),
          monthBudgetSummaryProvider(CategoryType.income).overrideWithValue(
            (total: 0, spent: 0, remaining: 0),
          ),
          monthIncomeProvider.overrideWith((Ref ref) => Stream<int>.value(0)),
          monthExpenseProvider.overrideWith((Ref ref) => Stream<int>.value(0)),
          recentTransactionsProvider.overrideWith(
            (Ref ref) => Stream<List<Transaction>>.value(recent),
          ),
        ],
        child: const MaterialApp(home: HomePage()),
      );

  testWidgets('最近流水的日头显示笔数与净额', (tester) async {
    await tester.pumpWidget(
      wrap(<Transaction>[
        txn(TxnType.income, 10000),
        txn(TxnType.expense, 3000),
      ]),
    );
    await tester.pumpAndSettle();

    expect(find.text('2笔'), findsOneWidget);
    expect(find.text('+¥70.00'), findsOneWidget);
  });

  testWidgets('纯转账分组只显示笔数，不显示金额', (tester) async {
    await tester.pumpWidget(
      wrap(<Transaction>[txn(TxnType.transfer, 5200)]),
    );
    await tester.pumpAndSettle();

    expect(find.text('1笔'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(DayGroupHeader),
        matching: find.textContaining('¥'),
      ),
      findsNothing,
      reason: '转账不改变总资产，日头不应出现统计金额',
    );
  });
}
