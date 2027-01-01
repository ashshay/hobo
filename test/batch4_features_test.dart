import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/backup.dart';
import 'package:hobo/data/block_rules.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/launch_action.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('backup JSON', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('hobo_backup_test_');
      SharedPreferences.setMockInitialValues({});
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('round-trips settings, remarks, rules, tags, favorites, drafts without cookies', () async {
      final prefsA = await SharedPreferences.getInstance();
      final settingsA = Settings(prefsA);
      final storeA = await Store.open(Directory('${tempDir.path}/a'));
      final blockA = BlockList(storeA, settingsA);
      final tagsA = FollowTags(storeA);

      settingsA
        ..applyDarkMode(2)
        ..applyFontScale(1.15)
        ..applyClipboardDetect(true)
        ..applyMonetColorEnabled(false)
        ..applyDataSaverMode(DataSaverMode.cellular)
        ..applyDefaultCommentSort(CommentSort.time)
        ..applyUserRemark('1001', '老友');
      blockA.addRule(type: BlockRuleType.keyword, value: '抽奖');
      tagsA.set('1001', FollowTag.special);
      storeA.saveSession('SUB=secret_cookie; SUBP=top_secret', uid: '9999');
      storeA.addFavorite(
        const Status(
          id: '5001',
          mid: '5001',
          textHtml: '收藏测试',
          createdAt: '',
          source: '',
          region: '',
          reposts: 0,
          comments: 0,
          attitudes: 0,
          liked: false,
          favorited: true,
        ),
      );
      storeA.addDraft('草稿内容', draftKey: 'k1');

      final raw = exportBackupJson(
        settings: settingsA,
        blockList: blockA,
        store: storeA,
        followTags: tagsA,
      );
      expect(raw.contains('secret_cookie'), isFalse);
      expect(raw.contains('SUB='), isFalse);
      expect(raw.contains('session'), isFalse);

      SharedPreferences.setMockInitialValues({});
      final prefsB = await SharedPreferences.getInstance();
      final settingsB = Settings(prefsB);
      final storeB = await Store.open(Directory('${tempDir.path}/b'));
      final blockB = BlockList(storeB, settingsB);
      final tagsB = FollowTags(storeB);

      // Existing data in B to confirm merge preserves existing items.
      settingsB.applyUserRemark('2002', '保留备注');
      blockB.addRule(type: BlockRuleType.keyword, value: '广告');

      final mergedSummary = applyBackupJson(
        raw,
        settings: settingsB,
        blockList: blockB,
        store: storeB,
        followTags: tagsB,
        overwrite: false,
      );
      expect(mergedSummary.blockRulesCount, 1);
      expect(mergedSummary.favoritesCount, 1);
      expect(mergedSummary.draftsCount, 1);
      expect(settingsB.darkMode, 2);
      expect(settingsB.clipboardDetect, isTrue);
      expect(settingsB.monetColorEnabled, isFalse);
      expect(settingsB.dataSaverMode, DataSaverMode.cellular);
      expect(settingsB.defaultCommentSort, CommentSort.time);
      expect(settingsB.remarkForUser('1001'), '老友');
      expect(settingsB.remarkForUser('2002'), '保留备注');
      expect(blockB.rules.length, 2);
      expect(tagsB.tagOf('1001'), FollowTag.special);
      expect(storeB.favorites().map((s) => s.id), ['5001']);
      expect(storeB.drafts().map((d) => d.text), ['草稿内容']);

      // Overwrite mode drops non-backup entries.
      applyBackupJson(
        raw,
        settings: settingsB,
        blockList: blockB,
        store: storeB,
        followTags: tagsB,
        overwrite: true,
      );
      expect(settingsB.remarkForUser('2002'), '');
      expect(settingsB.remarkForUser('1001'), '老友');
      expect(blockB.rules.map((r) => r.value), ['抽奖']);

      await storeA.flushWrites();
      await storeB.flushWrites();
      blockA.dispose();
      blockB.dispose();
    });

    test('rejects corrupted JSON, wrong schema, and future version', () {
      expect(() => parseBackupJson('{bad'), throwsA(isA<FormatException>()));
      expect(
        () => parseBackupJson(jsonEncode({'schema': 'other', 'version': 1})),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => parseBackupJson(
          jsonEncode({'schema': backupSchemaId, 'version': backupSchemaVersion + 1}),
        ),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('launch actions and clipboard detection', () {
    test('parseLaunchAction parses valid deep links and shortcuts', () {
      expect(
        parseLaunchAction({'type': 'shortcut', 'id': 'compose'}),
        const LaunchAction(LaunchActionKind.compose),
      );
      expect(
        parseLaunchAction({'type': 'shortcut', 'id': 'hot_search'}),
        const LaunchAction(LaunchActionKind.hotSearch),
      );
      expect(
        parseLaunchAction({'type': 'shortcut', 'id': 'search'}),
        const LaunchAction(LaunchActionKind.search),
      );
      expect(
        parseLaunchAction({'type': 'shortcut', 'id': 'unknown'}),
        isNull,
      );
      expect(
        parseLaunchAction({
          'type': 'link',
          'url': 'https://m.weibo.cn/detail/5000001',
        }),
        const LaunchAction(
          LaunchActionKind.link,
          'https://m.weibo.cn/detail/5000001',
        ),
      );
      expect(
        parseLaunchAction({'type': 'link', 'url': 'https://example.com/foo'}),
        isNull,
      );
    });

    test('extractWeiboLinkFromClipboard extracts Weibo URLs and strips punctuation', () {
      expect(
        extractWeiboLinkFromClipboard('看看这条 https://weibo.com/1234/AbcDef，挺有趣！'),
        'https://weibo.com/1234/AbcDef',
      );
      expect(
        extractWeiboLinkFromClipboard('短链：https://t.cn/A6test123)。'),
        'https://t.cn/A6test123',
      );
      expect(
        extractWeiboLinkFromClipboard('sinaweibo://detail?mblogid=123456'),
        'sinaweibo://detail?mblogid=123456',
      );
      expect(
        extractWeiboLinkFromClipboard('普通网址 https://example.com/weibo.com'),
        isNull,
      );
    });

    test('ClipboardLinkTracker deduplicates repeated links', () {
      final tracker = ClipboardLinkTracker();
      expect(tracker.shouldPrompt('https://m.weibo.cn/detail/1'), isTrue);
      expect(tracker.shouldPrompt('https://m.weibo.cn/detail/1'), isFalse);
      expect(tracker.shouldPrompt('https://m.weibo.cn/detail/2'), isTrue);
      expect(tracker.shouldPrompt(null), isFalse);
    });
  });
}
