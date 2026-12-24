import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/block_rules.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/network_type.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/widgets/feed_list.dart';
import 'package:shared_preferences/shared_preferences.dart';

Status _status(
  String id, {
  String text = '正文',
  String html = '',
  Status? retweeted,
  int attitudes = 0,
}) => Status(
  id: id,
  mid: id,
  textHtml: html.isEmpty ? text : html,
  createdAt: '',
  source: '',
  retweeted: retweeted,
  attitudes: attitudes,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('首页栏目自定义排序', () {
    test('orderFeedTabs 按自定义顺序排，未出现的新栏目追加在末尾', () {
      final ordered = orderFeedTabs(
        ['follow', 'recommend', 'original', 'circle', 'group_1'],
        (x) => x,
        ['circle', 'follow', 'group_1'],
      );
      expect(ordered, ['circle', 'follow', 'group_1', 'recommend', 'original']);
    });

    test('Settings 持久化 feed_tabs_order', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final s1 = Settings(prefs);
      s1.applyFeedTabOrder(['nearby', 'original', 'follow']);
      final s2 = Settings(prefs);
      expect(s2.feedTabOrder, ['nearby', 'original', 'follow']);
    });
  });

  group('下拉刷新保留旧内容与分割线', () {
    test('有新增且有重叠时，新条目在前并把分割线锚在旧列表首条', () {
      final oldItems = [_status('2', attitudes: 1), _status('1')];
      final freshItems = [_status('4'), _status('3'), _status('2', attitudes: 9)];
      final merged = mergeRefreshedStatuses(oldItems, freshItems);
      expect(merged.items.map((e) => e.id).toList(), ['4', '3', '2', '1']);
      expect(merged.dividerBeforeId, '2');
      expect(merged.newCount, 2);
      // 旧条目复用新鲜互动数
      expect(merged.items[2].attitudes, 9);
    });

    test('无新增内容时不插分割线且保留旧列表', () {
      final oldItems = [_status('2', attitudes: 1), _status('1')];
      final freshItems = [_status('2', attitudes: 5), _status('1')];
      final merged = mergeRefreshedStatuses(oldItems, freshItems);
      expect(merged.items.map((e) => e.id).toList(), ['2', '1']);
      expect(merged.dividerBeforeId, isNull);
      expect(merged.newCount, 0);
      expect(merged.items[0].attitudes, 5);
    });

    test('刷新失败保留旧列表', () async {
      var fail = false;
      final controller = FeedController(
        (cursor, {required force}) async {
          if (fail) throw Exception('network down');
          return FeedPage([_status('2'), _status('1')], 'c1');
        },
        keepPreviousOnRefresh: true,
      );
      await controller.refresh();
      expect(controller.items.map((e) => e.id).toList(), ['2', '1']);
      fail = true;
      await controller.refresh();
      expect(controller.items.map((e) => e.id).toList(), ['2', '1']);
      expect(controller.error, contains('network down'));
      controller.dispose();
    });
  });

  group('屏蔽规则增强', () {
    late Directory dir;
    late Store store;
    late Settings settings;
    late BlockList blockList;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      dir = await Directory.systemTemp.createTemp('hobo_batch1_');
      store = await Store.open(dir);
      settings = Settings(await SharedPreferences.getInstance());
      blockList = BlockList(store, settings);
    });

    tearDown(() async {
      blockList.dispose();
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    test('屏蔽转发微博与推广外链（白名单优先）', () {
      settings.applyBlockRetweetStatus(true);
      settings.applyBlockPromoLinks(true);
      final rt = _status('10', retweeted: _status('9'));
      final promo = _status(
        '11',
        html: '好物推荐 <a href="https://s.click.taobao.com/abc">领券立减</a>',
      );
      final normal = _status('12', text: '今天天气不错');
      expect(blockList.matcher.shouldBlockStatus(rt), isTrue);
      expect(blockList.matcher.shouldBlockStatus(promo), isTrue);
      expect(blockList.matcher.shouldBlockStatus(normal), isFalse);

      blockList.addRule(
        type: BlockRuleType.keyword,
        value: '好物推荐',
        isWhitelist: true,
      );
      expect(blockList.matcher.shouldBlockStatus(promo), isFalse);
    });

    test('规则命中统计去重、清零及 JSON 导出导入', () {
      final rule = blockList.addRule(type: BlockRuleType.keyword, value: '广告');
      final hitStatus = _status('100', text: '这是广告内容');
      expect(blockList.matcher.matchedBlackRuleIdForStatus(hitStatus), rule.id);
      blockList.recordHit(rule.id, '100');
      blockList.recordHit(rule.id, '100'); // 同条目去重
      blockList.recordHit(rule.id, '101');
      expect(blockList.rules.first.hitCount, 2);

      final exported = blockList.exportRulesJson();
      final decoded = jsonDecode(exported) as Map<String, dynamic>;
      expect(decoded['schema'], 'hobo-block-rules');
      expect((decoded['rules'] as List).length, 1);

      blockList.resetHitCounts();
      expect(blockList.rules.first.hitCount, 0);

      final imported = blockList.importRulesJson(
        jsonEncode([
          {'type': 'topic', 'value': '抽奖'},
          {'type': 'keyword', 'value': '[invalid(', 'is_regex': true},
        ]),
      );
      expect(imported, 1);
      expect(blockList.rules.length, 2);
    });
  });

  group('移动网络省流策略', () {
    test('shouldApplyDataSaver 三档行为正确', () {
      expect(
        shouldApplyDataSaver(mode: DataSaverMode.off, isCellular: true),
        isFalse,
      );
      expect(
        shouldApplyDataSaver(mode: DataSaverMode.cellular, isCellular: false),
        isFalse,
      );
      expect(
        shouldApplyDataSaver(mode: DataSaverMode.cellular, isCellular: true),
        isTrue,
      );
      expect(
        shouldApplyDataSaver(mode: DataSaverMode.always, isCellular: false),
        isTrue,
      );
    });

    test('pickDataSaverUrl 降级 sinaimg 档位且不动外部链接', () {
      expect(
        pickDataSaverUrl(
          'https://wx1.sinaimg.cn/large/abc123.jpg',
          active: true,
        ),
        'https://wx1.sinaimg.cn/orj360/abc123.jpg',
      );
      expect(
        pickDataSaverUrl(
          'https://wx1.sinaimg.cn/mw2000/abc123.jpg',
          active: true,
        ),
        'https://wx1.sinaimg.cn/orj360/abc123.jpg',
      );
      expect(
        pickDataSaverUrl('https://example.com/large/a.jpg', active: true),
        'https://example.com/large/a.jpg',
      );
      expect(isGifImageUrl('https://wx1.sinaimg.cn/large/a.GIF?foo=1'), isTrue);
    });
  });
}
