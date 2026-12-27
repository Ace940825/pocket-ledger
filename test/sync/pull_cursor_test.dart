import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_ledger/sync/sync_engine.dart';
import 'package:pocket_ledger/sync/sync_options.dart';

void main() {
  group('pullCursor：云端权威与增量游标口径', () {
    test('forceFullPull 强制从 0 全量拉取，忽略历史游标且不推进游标', () {
      final ({int since, String afterId, bool advanceCursor}) c = pullCursor(
        forceFullPull: true,
        advanceCursor: false,
        lastPulledAt: 1700000000000,
        lastPulledId: 'some-old-id',
      );
      expect(c.since, 0);
      expect(c.afterId, '');
      expect(c.advanceCursor, isFalse);
    });

    test('forceFullPull 即使调用方误传 advanceCursor=true 也不推进游标', () {
      final ({int since, String afterId, bool advanceCursor}) c = pullCursor(
        forceFullPull: true,
        advanceCursor: true,
        lastPulledAt: 1700000000000,
        lastPulledId: 'some-old-id',
      );
      expect(c.since, 0);
      expect(c.afterId, '');
      expect(c.advanceCursor, isFalse);
    });

    test('原生端增量同步沿用复合游标并推进', () {
      final ({int since, String afterId, bool advanceCursor}) c = pullCursor(
        forceFullPull: false,
        advanceCursor: true,
        lastPulledAt: 1700000000000,
        lastPulledId: 'row-42',
      );
      expect(c.since, 1700000000000);
      expect(c.afterId, 'row-42');
      expect(c.advanceCursor, isTrue);
    });

    test('手动定向同步从 scope.fromMs 起且不推进全局游标', () {
      final ({int since, String afterId, bool advanceCursor}) c = pullCursor(
        forceFullPull: false,
        advanceCursor: false,
        lastPulledAt: 1700000000000,
        lastPulledId: 'row-42',
        scope: const SyncScope(fromMs: 1600000000000),
      );
      expect(c.since, 1600000000000);
      expect(c.afterId, '');
      expect(c.advanceCursor, isFalse);
    });

    test('Web 缓存命中的全量对账：since=0 全量拉取并推进游标', () {
      final ({int since, String afterId, bool advanceCursor}) c = pullCursor(
        forceFullPull: true,
        advanceCursor: false,
        advanceCursorAfterFull: true,
        lastPulledAt: 1700000000000,
        lastPulledId: 'some-old-id',
      );
      expect(c.since, 0);
      expect(c.afterId, '');
      expect(c.advanceCursor, isTrue);
    });

    test('SyncOptions 默认 forceFullPull=false，保持原生行为零回归', () {
      expect(const SyncOptions().forceFullPull, isFalse);
      expect(const SyncOptions().advanceCursorAfterFull, isFalse);
      expect(SyncOptions.fullAuto.forceFullPull, isFalse);
      expect(
        const SyncOptions(
          forceFullPull: true,
          direction: SyncDirection.pullOnly,
        ).forceFullPull,
        isTrue,
      );
    });
  });
}
