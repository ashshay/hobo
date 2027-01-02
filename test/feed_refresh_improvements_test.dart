import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/block_rules.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/feed_list.dart';
import 'package:hobo/ui/widgets/status_card.dart';
import 'package:path/path.dart' as p;
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Status _status(
  String id, {
  String text = '',
  String createdAt = '2026-12-14 10:00:00',
  bool isTop = false,
}) => Status(
  id: id,
  mid: id,
  textHtml: text.isEmpty ? '微博 $id' : text,
  createdAt: createdAt,
  source: '',
  isTop: isTop,
);

void main() {
  group('P0 断档补齐页边界、互斥锁与置顶/时间边界判定', () {
    test('loadGap 在中间插入条目后同步后移 pageStarts，不破坏后续快照续页游标', () async {
      var failGapOnce = true;
      final controller = FeedController(
        (cursor, {required force}) async {
          if (cursor == null) {
            return FeedPage([_status('n0')], 'gap-c1');
          }
          if (cursor == 'gap-c1') {
            return FeedPage([_status('n1')], 'gap-c2');
          }
          if (cursor == 'gap-c2') {
            if (failGapOnce) {
              failGapOnce = false;
              throw Exception('transient gap network error');
            }
            // 手动补齐触发这一页，插入 gap-mid 并与 old1 重叠。
            return FeedPage([_status('gap-mid'), _status('old1')], 'gap-end');
          }
          return const FeedPage([], null);
        },
        keepPreviousOnRefresh: true,
      );

      // 恢复两页旧数据：[old1, old2] (start=0, null) 与 [old3, old4] (start=2, 'c-page2')。
      controller.restore(
        [_status('old1'), _status('old2'), _status('old3'), _status('old4')],
        cursor: 'c-page3',
        pageStarts: const [(start: 2, cursor: 'c-page2')],
      );

      // 刷新拉 1 页首屏 + 1 页补齐后中途失败，产生断档（共前插 2 条）。
      await controller.refresh();
      const autoCount = 2;
      expect(controller.hasGap, isTrue);
      expect(controller.gapBeforeId, 'old1');
      expect(controller.items.length, autoCount + 4);
      // 旧页边界原在 index 2，前插 autoCount 条后应移到 index 2 + autoCount（old3）。
      expect(controller.pageStarts, [
        (start: 0, cursor: null),
        (start: 2 + autoCount, cursor: 'c-page2'),
      ]);

      // 手动补齐再在 old1 之前插入 gap-mid，并与 old1 重叠。
      await controller.loadGap();
      expect(controller.hasGap, isFalse);
      expect(controller.items.length, autoCount + 5);
      // 再插入 1 条后，old3 的页边界应同步后移到 index 3 + autoCount。
      const expectedOld3Index = 3 + autoCount;
      expect(controller.items[expectedOld3Index].id, 'old3');
      expect(controller.pageStarts, [
        (start: 0, cursor: null),
        (start: expectedOld3Index, cursor: 'c-page2'),
      ]);
      expect(controller.pageStartOf(expectedOld3Index), expectedOld3Index);
      expect(controller.pageStartCursorOf(expectedOld3Index), 'c-page2');
      controller.dispose();
    });

    test('loadGap 与 loadMore 严格互斥，refresh 与 loadMore 也互斥', () async {
      final gapCompleter = Completer<FeedPage>();
      final moreCompleter = Completer<FeedPage>();
      var gapCalls = 0;
      var moreCalls = 0;
      var refreshCalls = 0;

      final controller = FeedController(
        (cursor, {required force}) {
          if (cursor == 'gap-1') {
            gapCalls++;
            return gapCompleter.future;
          }
          if (cursor == 'tail-1') {
            moreCalls++;
            return moreCompleter.future;
          }
          refreshCalls++;
          return Future.value(FeedPage([_status('top')], 'next-top'));
        },
        keepPreviousOnRefresh: true,
      );

      controller.restore([_status('n1'), _status('old1')], cursor: 'tail-1');
      controller.gapBeforeId = 'old1';
      controller.gapCursor = 'gap-1';

      // loadGap 进行中时，loadMore 与 refresh 均应被直接忽略。
      final gapFuture = controller.loadGap();
      expect(controller.loadingGap, isTrue);
      await controller.loadMore();
      await controller.refresh();
      expect(moreCalls, 0);
      expect(refreshCalls, 0);

      gapCompleter.complete(FeedPage([_status('old1')], null));
      await gapFuture;
      expect(gapCalls, 1);
      expect(controller.loadingGap, isFalse);

      // loadMore 进行中时，refresh 应被直接忽略。
      final moreFuture = controller.loadMore();
      expect(controller.loadingMore, isTrue);
      await controller.refresh();
      expect(refreshCalls, 0);

      moreCompleter.complete(FeedPage([_status('old2')], 'tail-2'));
      await moreFuture;
      expect(moreCalls, 1);
      controller.dispose();
    });

    test('置顶微博重复出现不会误判为新旧已衔接，会继续补齐真实断档', () async {
      final pinned = _status(
        'pin-1',
        createdAt: '2026-01-01 08:00:00',
        isTop: true,
      );
      final oldNormal = _status('old-1', createdAt: '2026-12-14 09:00:00');
      final newNormal = _status('new-1', createdAt: '2026-12-14 12:00:00');

      // 1) mergeRefreshedStatuses 单独校验：仅有置顶 ID 重复，hasOverlap 应为 false。
      final merged = mergeRefreshedStatuses(
        [pinned, oldNormal],
        [pinned, newNormal],
      );
      expect(merged.hasOverlap, isFalse);
      expect(merged.newCount, 1);

      // 2) FeedController.refresh 端到端：应跳过置顶假重叠，继续向后补拉直到命中 old-1。
      final cursors = <String?>[];
      final controller = FeedController(
        (cursor, {required force}) async {
          cursors.add(cursor);
          if (cursor == null) {
            return FeedPage([pinned, newNormal], 'c1');
          }
          if (cursor == 'c1') {
            return FeedPage(
              [
                _status('mid-1', createdAt: '2026-12-14 10:30:00'),
                oldNormal,
              ],
              'c2',
            );
          }
          return const FeedPage([], null);
        },
        keepPreviousOnRefresh: true,
      );

      controller.restore([pinned, oldNormal], cursor: 'old-tail');
      await controller.refresh();

      expect(cursors, [null, 'c1']);
      expect(controller.hasGap, isFalse);
      expect(controller.items.map((s) => s.id).toList(), [
        'new-1',
        'mid-1',
        'pin-1',
        'old-1',
      ]);
      controller.dispose();
    });

    test('旧列表首条被删但新页最老时间严格早于旧首条时，提前终止补拉不空耗网络', () async {
      final cursors = <String?>[];
      final controller = FeedController(
        (cursor, {required force}) async {
          cursors.add(cursor);
          if (cursor == null) {
            return FeedPage(
              [
                _status('new-2', createdAt: '2026-12-14 12:00:00'),
                _status('new-1', createdAt: '2026-12-14 08:30:00'),
              ],
              'c1',
            );
          }
          return FeedPage([_status('should-not-fetch')], 'c2');
        },
        keepPreviousOnRefresh: true,
      );

      // 旧首条时间是 09:00，新页最老条已是 08:30（严格更早，说明旧首条被删但时间线已覆盖）。
      controller.restore(
        [_status('deleted-old-head', createdAt: '2026-12-14 09:00:00')],
        cursor: 'tail',
      );
      await controller.refresh();

      expect(cursors, [null], reason: '跨过旧首条时间后不应再发额外补拉请求');
      expect(controller.hasGap, isFalse);
      expect(controller.lastRefreshNewCount, 2);
      controller.dispose();
    });
  });

  group('P1 尾部裁剪、大页补拉与分片快照', () {
    test('非逆序刷新后按页边界裁剪超长尾部并回退游标，逆序模式不裁剪', () async {
      final controller = FeedController(
        (cursor, {required force}) async {
          if (cursor == null) {
            return FeedPage(
              [_status('new1'), _status('new2'), _status('p1_0')],
              'c-fresh',
            );
          }
          return const FeedPage([], null);
        },
        keepPreviousOnRefresh: true,
        maxRetainedAfterRefresh: 6,
      );

      // 旧列表 3 页共 9 条，且已到末尾（atEnd = true）。
      controller.restore(
        [
          _status('p1_0'),
          _status('p1_1'),
          _status('p1_2'),
          _status('p2_0'),
          _status('p2_1'),
          _status('p2_2'),
          _status('p3_0'),
          _status('p3_1'),
          _status('p3_2'),
        ],
        cursor: 'c-end',
        atEnd: true,
        pageStarts: const [
          (start: 3, cursor: 'c-p2'),
          (start: 6, cursor: 'c-p3'),
        ],
      );

      await controller.refresh();

      // 前插 2 条后原为 11 条，页边界移到 [0, 5(c-p2), 8(c-p3)]；
      // maxRetainedAfterRefresh = 6 选中 start=5 (c-p2)，裁掉后 6 条并恢复游标 c-p2。
      expect(controller.items.map((s) => s.id).toList(), [
        'new1',
        'new2',
        'p1_0',
        'p1_1',
        'p1_2',
      ]);
      expect(controller.cursor, 'c-p2');
      expect(controller.atEnd, isFalse);
      expect(controller.pageStarts, const [(start: 0, cursor: null)]);
      controller.dispose();

      // 逆序模式下绝不裁剪旧尾部（用户仍在底部阅读）。
      final reverseController = FeedController(
        (cursor, {required force}) async =>
            FeedPage([_status('new1'), _status('p1_0')], 'c-fresh'),
        keepPreviousOnRefresh: true,
        supportsReverseBrowse: true,
        reverseBrowseEnabled: () => true,
        maxRetainedAfterRefresh: 4,
      );
      reverseController.restore(
        [for (var i = 0; i < 8; i++) _status('p1_$i')],
        cursor: 'c-tail',
        pageStarts: const [(start: 4, cursor: 'c-p2')],
      );
      await reverseController.refresh();
      expect(reverseController.items.length, 9);
      expect(reverseController.cursor, 'c-tail');
      reverseController.dispose();
    });

    test('断档补拉走 gapLoader 并传入放大后的 count 与 force=true', () async {
      final gapCalls = <({String? cursor, bool force, int count})>[];
      final controller = FeedController(
        (cursor, {required force}) async => FeedPage(
          [_status('n1', createdAt: '2026-12-14 12:00:00')],
          'c1',
        ),
        gapLoader: (cursor, {required force, required count}) async {
          gapCalls.add((cursor: cursor, force: force, count: count));
          return FeedPage(
            [
              _status('n2', createdAt: '2026-12-14 11:00:00'),
              _status('old1', createdAt: '2026-12-14 10:00:00'),
            ],
            'c2',
          );
        },
        keepPreviousOnRefresh: true,
      );

      controller.restore(
        [_status('old1', createdAt: '2026-12-14 10:00:00')],
        cursor: 'tail',
      );
      await controller.refresh();

      expect(gapCalls, hasLength(1));
      expect(gapCalls.single.cursor, 'c1');
      expect(gapCalls.single.force, isTrue);
      expect(gapCalls.single.count, FeedController.gapFillPageSize);
      expect(controller.hasGap, isFalse);
      controller.dispose();
    });

    test('Store 按栏目分片落盘、兼容旧合并文件并在 clearFeedSnapshots 后无残留竞态', () async {
      final dir = await Directory.systemTemp.createTemp('hobo_shard_snap_');
      try {
        // 先放一个旧版 feed_snapshots.json，验证无缝兼容读取。
        final legacyFile = File(p.join(dir.path, 'feed_snapshots.json'));
        legacyFile.writeAsStringSync(
          jsonEncode({
            'u1': {
              'legacy_tab': {
                'anchorId': 'leg1',
                'index': 0,
                'offset': 12,
                'cursor': 'leg-c',
                'page': 1,
                'atEnd': false,
                'pageStarts': [],
                'items': [_status('leg1', text: '旧版快照').toJson()],
              },
            },
          }),
        );

        final store = await Store.open(dir);
        final legacy = store.feedSnapshot('u1', 'legacy_tab');
        expect(legacy, isNotNull);
        expect(legacy!.anchorId, 'leg1');
        expect(legacy.cursor, 'leg-c');

        // 保存两个不同栏目，应各自落独立分片文件，不重写 feed_snapshots.json。
        store.saveFeedSnapshot(
          'u1',
          'follow',
          FeedSnapshot(
            items: [_status('f1')],
            anchorId: 'f1',
            index: 0,
            offset: 0,
            cursor: 'fc1',
          ),
        );
        store.saveFeedSnapshot(
          'u1',
          'group:123',
          FeedSnapshot(
            items: [_status('g1')],
            anchorId: 'g1',
            index: 0,
            offset: 8,
            cursor: 'gc1',
          ),
        );
        await store.flushWrites();

        final shardsDir = Directory(p.join(dir.path, 'feed_snapshots'));
        expect(shardsDir.existsSync(), isTrue);
        final shardFiles = shardsDir
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.json'))
            .toList();
        expect(shardFiles.length, 2);

        // 重开一个干净的 Store 实例，验证两个分片都能从磁盘准确恢复。
        final reopened = await Store.open(dir);
        expect(reopened.feedSnapshot('u1', 'follow')!.items.single.id, 'f1');
        expect(reopened.feedSnapshot('u1', 'group:123')!.items.single.id, 'g1');

        // 测试 save -> clear -> save 连续竞态：旧分片清干净，新分片保留。
        store.saveFeedSnapshot(
          'u1',
          'follow',
          FeedSnapshot(items: [_status('stale')], anchorId: 'stale', index: 0, offset: 0),
        );
        store.clearFeedSnapshots();
        store.saveFeedSnapshot(
          'u2',
          'follow',
          FeedSnapshot(items: [_status('fresh')], anchorId: 'fresh', index: 0, offset: 0),
        );
        await store.flushWrites();

        final afterClear = await Store.open(dir);
        expect(legacyFile.existsSync(), isFalse);
        expect(afterClear.feedSnapshot('u1', 'follow'), isNull);
        expect(afterClear.feedSnapshot('u1', 'legacy_tab'), isNull);
        expect(afterClear.feedSnapshot('u2', 'follow')!.items.single.id, 'fresh');
      } finally {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      }
    });
  });

  group('P0 屏蔽规则隐藏锚点时的分割条/断档按钮顺延渲染', () {
    late Directory tmp;
    late Settings settings;
    late Store store;
    late FollowTags tags;
    late Repo repo;
    late BlockList blockList;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      tmp = Directory.systemTemp.createTempSync('hobo_block_anchor_');
      settings = Settings(prefs);
      store = await Store.open(tmp);
      tags = FollowTags(store);
      repo = Repo(store: store, settings: settings, followTags: tags);
      blockList = BlockList(store, settings);
    });

    tearDown(() {
      blockList.dispose();
      repo.dispose();
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    testWidgets('锚点微博命中隐藏屏蔽规则时，补齐按钮与分割条顺延到下一条可见微博上方', (
      tester,
    ) async {
      blockList.addRule(
        type: BlockRuleType.keyword,
        value: '屏蔽关键词',
        action: BlockAction.hide,
      );
      final controller = FeedController(
        (cursor, {required force}) async => const FeedPage([], null),
        keepPreviousOnRefresh: true,
      );
      controller.restore([
        _status('new1', text: '新微博一'),
        _status('old1', text: '包含屏蔽关键词的旧首条'),
        _status('old2', text: '可见的旧微博二'),
      ]);
      controller.newItemsDividerBeforeId = 'old1';
      controller.gapBeforeId = 'old1';
      controller.gapCursor = 'gap-c1';
      controller.lastNewCount = 1;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: settings),
            Provider.value(value: store),
            ChangeNotifierProvider.value(value: tags),
            ChangeNotifierProvider.value(value: repo),
            ChangeNotifierProvider.value(value: blockList),
          ],
          child: PrismApp(
            theme: hoboTheme(brightness: Brightness.light, accentArgb: 0),
            localizationsDelegates: HoboUiLocalizations.delegates,
            supportedLocales: const [Locale('zh', 'CN')],
            locale: const Locale('zh', 'CN'),
            builder: (context, inner) => ViewScope(
              size: MediaQuery.sizeOf(context),
              isMobile: true,
              child: inner ?? const SizedBox.shrink(),
            ),
            home: SizedBox(
              height: 700,
              child: StatusList(
                controller: controller,
                padding: const EdgeInsets.all(16),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // old1 已被屏蔽隐藏，但补齐按钮与新旧分割条仍应顺延显示在 old2 上方。
      expect(find.byType(StatusCard), findsNWidgets(2));
      expect(find.byType(GapLoadDivider), findsOneWidget);
      expect(find.byType(NewContentDivider), findsOneWidget);
      final gapTop = tester.getTopLeft(find.byType(GapLoadDivider)).dy;
      final firstCardTop = tester.getTopLeft(find.byType(StatusCard).at(0)).dy;
      final secondCardTop = tester.getTopLeft(find.byType(StatusCard).at(1)).dy;
      expect(gapTop, greaterThan(firstCardTop));
      expect(gapTop, lessThan(secondCardTop));

      // 等 BlockList.recordHit 的 2s 落盘防抖定时器触发完毕。
      await tester.pump(const Duration(seconds: 3));
      controller.dispose();
    });
  });
}
