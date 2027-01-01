import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/feed_list.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Status _status(String id, {String text = 't'}) => Status(
  id: id,
  mid: id,
  textHtml: text,
  createdAt: '2026-12-14 10:00:00',
  source: '',
);

void main() {
  group('逆序浏览', () {
    test('重叠刷新只把新微博插到列表上方，底部游标保持不变', () async {
      final controller = FeedController(
        (cursor, {required force}) async => FeedPage([
          _status('12'),
          _status('11'),
          _status('10'),
          _status('9'),
        ], 'c_8'),
        keepPreviousOnRefresh: true,
        supportsReverseBrowse: true,
        reverseBrowseEnabled: () => true,
      );
      controller.restore([
        _status('10'),
        _status('9'),
        _status('8'),
      ], cursor: 'bottom_7');

      await controller.refresh();

      expect(
        controller.items.map((status) => status.id).toList(),
        ['12', '11', '10', '9', '8'],
      );
      expect(controller.cursor, 'bottom_7');
      expect(controller.lastReversePrependCount, 2);
      expect(controller.newItemsDividerBeforeId, '10');
      expect(controller.lastNewCount, 2);
      expect(controller.hasGap, isFalse);
      controller.dispose();
    });

    test('快照头标记之外的旧内容只恢复、不算新增', () async {
      final controller = FeedController(
        (cursor, {required force}) async => FeedPage([
          _status('n3'),
          _status('n2'),
          _status('head'),
          _status('old1'),
        ], 'c_more'),
        keepPreviousOnRefresh: true,
        supportsReverseBrowse: true,
        reverseBrowseEnabled: () => true,
      );
      controller.restore([
        _status('old2'),
        _status('old3'),
      ], cursor: 'bottom', headId: 'head');

      await controller.refresh();

      expect(
        controller.items.map((status) => status.id).toList(),
        ['n3', 'n2', 'head', 'old1', 'old2', 'old3'],
      );
      expect(controller.lastNewCount, 2);
      expect(controller.lastReversePrependCount, 4);
      expect(controller.newItemsDividerBeforeId, 'head');
      expect(controller.hasGap, isFalse);
      expect(controller.knownNewestId, 'n3');
      controller.dispose();
    });

    test('首屏接不上时自动补拉到衔接，不留下断档', () async {
      final pages = <String?, FeedPage>{
        null: FeedPage([_status('30'), _status('29')], 'c_28'),
        'c_28': FeedPage([_status('20'), _status('19')], 'c_18'),
        'c_18': FeedPage([_status('12'), _status('10')], 'c_9'),
      };
      final controller = FeedController(
        (cursor, {required force}) async =>
            pages[cursor] ?? const FeedPage([], null),
        keepPreviousOnRefresh: true,
        supportsReverseBrowse: true,
        reverseBrowseEnabled: () => true,
      );
      controller.restore([
        _status('10'),
        _status('9'),
      ], cursor: 'bottom_8');

      await controller.refresh();

      expect(
        controller.items.map((status) => status.id).toList(),
        ['30', '29', '20', '19', '12', '10', '9'],
      );
      expect(controller.hasGap, isFalse);
      expect(controller.cursor, 'bottom_8');
      expect(controller.lastReversePrependCount, 5);
      controller.dispose();
    });

    test('跨度超过旧的自动补齐上限时，逆序刷新也一次补齐', () async {
      final pages = <String?, FeedPage>{
        null: FeedPage([_status('50'), _status('49')], 'c_48'),
        'c_48': FeedPage([_status('40'), _status('39')], 'c_38'),
        'c_38': FeedPage([_status('30'), _status('29')], 'c_28'),
        'c_28': FeedPage([_status('20'), _status('19')], 'c_18'),
        'c_18': FeedPage([_status('12'), _status('10'), _status('9')], 'c_8'),
      };
      final controller = FeedController(
        (cursor, {required force}) async =>
            pages[cursor] ?? const FeedPage([], null),
        keepPreviousOnRefresh: true,
        supportsReverseBrowse: true,
        reverseBrowseEnabled: () => true,
      );
      controller.restore([
        _status('10'),
        _status('9'),
      ], cursor: 'bottom_8');

      await controller.refresh();

      expect(controller.hasGap, isFalse);
      expect(
        controller.items.map((status) => status.id).toList(),
        ['50', '49', '40', '39', '30', '29', '20', '19', '12', '10', '9'],
      );
      expect(controller.lastNewCount, 9);
      expect(controller.cursor, 'bottom_8');
      controller.dispose();
    });

    test('逆序补齐遇到空页但游标继续前进时，仍会继续翻到衔接', () async {
      final pages = <String?, FeedPage>{
        null: FeedPage([_status('50'), _status('49')], 'c_48'),
        'c_48': const FeedPage([], 'c_38'),
        'c_38': FeedPage([
          _status('30'),
          _status('29'),
          _status('10'),
          _status('9'),
        ], 'c_8'),
      };
      final controller = FeedController(
        (cursor, {required force}) async =>
            pages[cursor] ?? const FeedPage([], null),
        keepPreviousOnRefresh: true,
        supportsReverseBrowse: true,
        reverseBrowseEnabled: () => true,
      );
      controller.restore([
        _status('10'),
        _status('9'),
      ], cursor: 'bottom_8');

      await controller.refresh();

      expect(controller.hasGap, isFalse);
      expect(
        controller.items.map((status) => status.id).toList(),
        ['50', '49', '30', '29', '10', '9'],
      );
      expect(controller.lastNewCount, 4);
      expect(controller.cursor, 'bottom_8');
      controller.dispose();
    });

    test('新页首条是旧置顶微博时，跳过首条继续补拉直到衔接', () async {
      final pages = <String?, FeedPage>{
        null: FeedPage([_status('10'), _status('50'), _status('49')], 'c_48'),
        'c_48': FeedPage([_status('40')], 'c_39'),
        'c_39': FeedPage([_status('30')], 'c_29'),
        'c_29': FeedPage([_status('10')], 'c_8'),
      };
      final controller = FeedController(
        (cursor, {required force}) async =>
            pages[cursor] ?? const FeedPage([], null),
        keepPreviousOnRefresh: true,
        supportsReverseBrowse: true,
        reverseBrowseEnabled: () => true,
      );
      controller.restore([
        _status('10'),
        _status('9'),
      ], cursor: 'bottom_8');

      await controller.refresh();

      expect(
        controller.items.map((status) => status.id).toList(),
        ['50', '49', '40', '30', '10', '9'],
      );
      expect(controller.hasGap, isFalse);
      expect(controller.gapBeforeId, isNull);
      controller.dispose();
    });

    test('关闭开关后回到原有刷新行为，不记录逆序前插', () async {
      final controller = FeedController(
        (cursor, {required force}) async => FeedPage([
          _status('20'),
          _status('10'),
          _status('9'),
        ], 'c_18'),
        keepPreviousOnRefresh: true,
        supportsReverseBrowse: true,
        reverseBrowseEnabled: () => false,
      );
      controller.restore([
        _status('10'),
        _status('9'),
      ], cursor: 'bottom_8');

      await controller.refresh();

      expect(
        controller.items.map((status) => status.id).toList(),
        ['20', '10', '9'],
      );
      expect(controller.lastReversePrependCount, 0);
      expect(controller.cursor, 'bottom_8');
      controller.dispose();
    });

    test('非时间流不支持逆序浏览，仍按原有方式刷新', () async {
      var calls = 0;
      final controller = FeedController.paged(
        (page, {required force}) async {
          calls++;
          return FeedPage([_status('20'), _status('10')], null);
        },
        keepPreviousOnRefresh: true,
        supportsReverseBrowse: true,
        reverseBrowseEnabled: () => true,
      );
      controller.restore([
        _status('10'),
        _status('9'),
      ], cursor: 'old_bottom');

      expect(controller.reverseBrowseActive, isFalse);
      await controller.refresh();
      expect(calls, 1);
      expect(
        controller.items.map((status) => status.id).toList(),
        ['20', '10', '9'],
      );
      expect(controller.lastReversePrependCount, 0);
      controller.dispose();
    });

    test('设置开关写入本地偏好', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = Settings(prefs);
      expect(settings.reverseBrowse, isFalse);

      settings.applyReverseBrowse(true);

      expect(settings.reverseBrowse, isTrue);
      expect(prefs.getBool('reverse_browse'), isTrue);
    });
  });

  group('逆序浏览锚点', () {
    late Directory tmp;
    late Settings settings;
    late Store store;
    late FollowTags tags;
    late Repo repo;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      tmp = Directory.systemTemp.createTempSync('hobo_reverse_browse_');
      settings = Settings(prefs);
      store = await Store.open(tmp);
      tags = FollowTags(store);
      repo = Repo(store: store, settings: settings, followTags: tags);
    });

    tearDown(() {
      repo.dispose();
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    testWidgets('刷新后把当前微博放回原视口位置，新微博留在它上方', (tester) async {
      final old = [
        for (var i = 0; i < 30; i++) _status('s$i', text: '第 $i 条微博正文'),
      ];
      final controller = FeedController(
        (cursor, {required force}) async => FeedPage([
          _status('new2', text: '新微博二'),
          _status('new1', text: '新微博一'),
          old.first,
        ], 'c_new'),
        keepPreviousOnRefresh: true,
        supportsReverseBrowse: true,
        reverseBrowseEnabled: () => true,
      );
      controller.restore(old, cursor: 'old_bottom');
      final scroll = ScrollController();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: settings),
            Provider.value(value: store),
            ChangeNotifierProvider.value(value: tags),
            ChangeNotifierProvider.value(value: repo),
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
                scrollController: scroll,
                padding: const EdgeInsets.all(16),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      scroll.jumpTo(600);
      await tester.pump();
      final state = tester.state<StatusListState>(find.byType(StatusList));
      final anchor = state.capturePrependAnchor();
      expect(anchor, isNotNull);
      final before = tester.getTopLeft(find.byKey(ValueKey(anchor!.id)));

      await controller.refresh();
      await tester.pump();

      final restore = state.restorePrependAnchor(anchor);
      var done = false;
      unawaited(restore.whenComplete(() => done = true));
      for (var i = 0; i < 40 && !done; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await restore;

      final after = tester.getTopLeft(find.byKey(ValueKey(anchor.id)));
      expect((after.dy - before.dy).abs(), lessThan(2.0));
      expect(controller.items.first.id, 'new2');
      expect(controller.items[1].id, 'new1');
      expect(controller.lastReversePrependCount, 2);
      scroll.dispose();
      controller.dispose();
    });
  });
}
