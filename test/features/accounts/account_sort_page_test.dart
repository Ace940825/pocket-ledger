import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_ledger/database/app_database.dart';
import 'package:pocket_ledger/domain/enums.dart';
import 'package:pocket_ledger/features/accounts/presentation/account_sort_page.dart';

/// 资产排序页初始顺序还原测试。
///
/// 回归点：用户跨类别拖动（如把信用卡拖到现金前面）保存后，重进排序页时
/// 曾因「按类别 rank 重排」被打回默认分组序，表现为「排序后再次打开按类别重置」。
/// 初始顺序必须严格按全局 sortOrder 升序还原。
void main() {
  Account acc({
    required String id,
    required AccountType type,
    required int sortOrder,
  }) {
    return Account(
      id: id,
      bookId: 'default',
      name: id,
      type: type,
      balanceMinor: 10000,
      currency: 'CNY',
      isArchived: false,
      status: AccountStatus.active,
      includeInTotal: true,
      sortOrder: sortOrder,
      updatedAt: 0,
      deleted: false,
      dirty: false,
    );
  }

  group('sortAccountsForSortPage', () {
    test('严格按 sortOrder 升序，不被类别分组打乱', () {
      // 用户拖出的跨类别顺序：信用卡(负债)→现金(资金)→基金(投资)→微信(资金)
      final List<Account> input = <Account>[
        acc(id: 'wechat', type: AccountType.wechat, sortOrder: 3),
        acc(id: 'fund', type: AccountType.fund, sortOrder: 2),
        acc(id: 'cash', type: AccountType.cash, sortOrder: 1),
        acc(id: 'credit', type: AccountType.creditCard, sortOrder: 0),
      ];

      final List<Account> sorted = sortAccountsForSortPage(input);

      expect(
        sorted.map((Account a) => a.id).toList(),
        <String>['credit', 'cash', 'fund', 'wechat'],
      );
    });

    test('DAO 顺序已是 sortOrder 升序时保持不变', () {
      final List<Account> input = <Account>[
        acc(id: 'a', type: AccountType.cash, sortOrder: 0),
        acc(id: 'b', type: AccountType.creditCard, sortOrder: 1),
        acc(id: 'c', type: AccountType.fund, sortOrder: 2),
      ];

      expect(
        sortAccountsForSortPage(input).map((Account a) => a.id).toList(),
        <String>['a', 'b', 'c'],
      );
    });

    test('不修改入参列表，返回新列表', () {
      final List<Account> input = <Account>[
        acc(id: 'b', type: AccountType.cash, sortOrder: 1),
        acc(id: 'a', type: AccountType.cash, sortOrder: 0),
      ];
      final List<Account> sorted = sortAccountsForSortPage(input);

      expect(input.first.id, 'b');
      expect(sorted.first.id, 'a');
      expect(identical(input, sorted), isFalse);
    });
  });
}
