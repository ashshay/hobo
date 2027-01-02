// Reproducible micro-benchmark suite for Hobo core hot paths.
// Run with: dart run tool/bench.dart  (or flutter test test/bench_runner_test.dart)
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/block_rules.dart';
import 'package:hobo/data/cookie_vault.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/html_text.dart';
import 'package:hobo/data/json.dart';
import 'package:hobo/data/links.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/png_stream_encoder.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/data/text_diff.dart';
import 'package:shared_preferences/shared_preferences.dart';

double _measureMs(void Function() fn, {int warmup = 2, int runs = 5}) {
  for (var i = 0; i < warmup; i++) {
    fn();
  }
  final times = <double>[];
  for (var i = 0; i < runs; i++) {
    final sw = Stopwatch()..start();
    fn();
    sw.stop();
    times.add(sw.elapsedMicroseconds / 1000.0);
  }
  times.sort();
  return times[times.length ~/ 2];
}

void main() {
  test('Hobo Core Performance Benchmarks', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = Settings(prefs);
    final tmpDir = Directory.systemTemp.createTempSync('hobo_bench_');
    final store = await Store.open(tmpDir);

    try {
      // 1. Store lookups (isFavorite, hasFollowTag, chatSeen, isChatMuted)
      final favStatuses = List.generate(
        500,
        (i) => Status(
          id: 'fav_$i',
          mid: 'fav_$i',
          createdAt: '1700000000000',
          source: 'iPhone',
          textHtml: '收藏内容 #$i <a href="/n/user$i">@user$i</a>',
          user: User(id: 'u$i', name: '博主$i'),
        ),
      );
      store.replaceFavorites(favStatuses);
      final tagMap = <String, FollowTag>{
        for (var i = 0; i < 1000; i++)
          'uid_$i': i.isEven ? FollowTag.special : FollowTag.secret,
      };
      store.replaceFollowTags(tagMap);
      for (var i = 0; i < 300; i++) {
        store.markChatSeen('chat_$i', 'msg_$i');
        if (i % 3 == 0) store.setChatMuted('chat_$i', true);
      }

      final storeFavMs = _measureMs(() {
        var hits = 0;
        for (var i = 0; i < 2000; i++) {
          if (store.isFavorite(i.isEven ? 'fav_${i % 500}' : 'missing_$i')) {
            hits++;
          }
        }
        if (hits < 0) throw StateError('unreachable');
      });

      final storeTagMs = _measureMs(() {
        var hits = 0;
        for (var i = 0; i < 2000; i++) {
          if (store.hasFollowTag('uid_${i % 1500}')) hits++;
          if (store.chatSeen('chat_${i % 400}').isNotEmpty) hits++;
          if (store.isChatMuted('chat_${i % 400}')) hits++;
        }
        if (hits < 0) throw StateError('unreachable');
      });

      // 2. BlockMatcher.evaluateStatus (500 statuses x 500 rules)
      final rules = <BlockRule>[
        for (var i = 0; i < 200; i++)
          BlockRule(id: i + 1, type: BlockRuleType.user, value: 'blocked_u_$i'),
        for (var i = 0; i < 200; i++)
          BlockRule(
            id: 201 + i,
            type: BlockRuleType.keyword,
            value: 'forbidden_kw_$i',
          ),
        for (var i = 0; i < 80; i++)
          BlockRule(
            id: 401 + i,
            type: BlockRuleType.topic,
            value: 'banned_topic_$i',
          ),
        for (var i = 0; i < 20; i++)
          BlockRule(
            id: 481 + i,
            type: BlockRuleType.source,
            value: 'SpamClient$i',
          ),
      ];
      final matcher = BlockMatcher(
        enabled: true,
        blockVideoStatus: false,
        rules: rules,
      );
      final statuses = List.generate(
        500,
        (i) => Status(
          id: 'st_$i',
          mid: 'st_$i',
          createdAt: '1700000000000',
          source: 'iPhone 16 Pro Max',
          textHtml:
              '今天天气真不错，分享一条普通微博 #$i 包含一些中文和英文内容 Hello World '
              '${i == 499 ? "forbidden_kw_199" : "normal_post_$i"}',
          user: User(
            id: i == 250 ? 'blocked_u_199' : 'normal_u_$i',
            name: '普通用户$i',
          ),
        ),
      );

      final blockEvalMs = _measureMs(() {
        var blocked = 0;
        for (final s in statuses) {
          if (matcher.evaluateStatus(s).shouldHide) blocked++;
        }
        if (blocked != 2) throw StateError('expected 2 blocked, got $blocked');
      });

      // 3. BlockList.importRulesJson (1000 rules)
      final importPayload = jsonEncode([
        for (var i = 0; i < 1000; i++)
          BlockRule(
            id: i + 1,
            type: i.isEven ? BlockRuleType.keyword : BlockRuleType.user,
            value: 'import_rule_val_$i',
          ).toJson(),
      ]);
      final blockImportMs = _measureMs(() {
        final bl = BlockList(store, settings);
        bl.importRulesJson(importPayload, replace: true);
        bl.dispose();
      }, warmup: 1, runs: 3);

      // 4. Myers text_diff (1800 runes each, n+m=3600 <= 4000, ~160 edits)
      final rng = math.Random(42);
      final baseChars = List.generate(
        1800,
        (i) => String.fromCharCode(0x4E00 + (i % 500)),
      );
      final oldStr = baseChars.join();
      final modChars = List<String>.of(baseChars);
      for (var i = 15; i < 1785; i += 22) {
        modChars[i] = String.fromCharCode(0x5200 + rng.nextInt(100));
      }
      final newStr = modChars.join();

      final diffMs = _measureMs(() {
        final runs = diffText(oldStr, newStr);
        if (runs.length <= 2) throw StateError('hit fallback instead of Myers');
      });

      // 5. HTML / super-topic / plainText hot path (500 cards x 10 rebuilds)
      final htmlSamples = List.generate(
        200,
        (i) =>
            '<a href="https://m.weibo.cn/p/index?containerid=100808abcdef0123456789abcdef01234567">#超话$i#</a> '
            '这是一条带<a href="/n/测试用户$i">@测试用户$i</a>和表情<img alt="[可爱]" src="//wx1.sinaimg.cn/e.png">的微博 #$i &amp; 测试',
      );
      final htmlHotMs = _measureMs(() {
        var total = 0;
        for (var r = 0; r < 10; r++) {
          for (final h in htmlSamples) {
            final edge = splitEdgeSuperTopics(h);
            total += edge.segments.length + stripHtml(h).length;
          }
        }
        if (total < 0) throw StateError('unreachable');
      });

      // 6. Model/Date/Count/Link/Cookie parsing batch (500 raw JSON statuses)
      final rawStatuses = List.generate(
        500,
        (i) => <String, dynamic>{
          'id': '${5000000000 + i}',
          'created_at': 'Mon Nov 17 10:23:45 +0800 2025',
          'text': '测试文本 #$i <a href="https://weibo.com/u/123456">@作者</a>',
          'source': '<a href="https://weibo.com">iPhone 16</a>',
          'reposts_count': '${(i % 90) + 1}万',
          'comments_count': '${(i % 50) + 1}k',
          'attitudes_count': '${i + 100}',
          'user': {
            'id': '${10000 + i}',
            'screen_name': '用户$i',
            'followers_count': '12.3万',
          },
        },
      );
      final parseMs = _measureMs(() {
        var count = 0;
        for (final raw in rawStatuses) {
          final st = Status.from(raw);
          if (st != null) count++;
          parseCount('72.3万');
          weiboStatusId('https://m.weibo.cn/detail/5000000001');
          CookieVault.matches('.weibo.cn', 'm.weibo.cn');
        }
        if (count != 500) throw StateError('parse mismatch');
      });

      // 7. PngStreamEncoder (1080 x 1200 RGBA poster)
      final rgba = Uint8List(1080 * 1200 * 4);
      for (var i = 0; i < rgba.length; i += 4) {
        rgba[i] = (i >> 4) & 0xFF;
        rgba[i + 1] = 240;
        rgba[i + 2] = 245;
        rgba[i + 3] = 255;
      }
      final pngMs = _measureMs(() {
        final enc = PngStreamEncoder(width: 1080, height: 1200);
        enc.addRgbaRows(rgba);
        final out = enc.finish();
        if (out.length < 100) throw StateError('bad png');
      }, warmup: 1, runs: 3);

      // Print machine-readable benchmark summary.
      // ignore: avoid_print
      print('=== HOBO BENCHMARK RESULTS (median ms) ===');
      // ignore: avoid_print
      print('1. store.isFavorite (2000 lookups / 500 favs):   ${storeFavMs.toStringAsFixed(3)} ms');
      // ignore: avoid_print
      print('2. store.followTag+chat (6000 lookups):          ${storeTagMs.toStringAsFixed(3)} ms');
      // ignore: avoid_print
      print('3. BlockMatcher.evaluateStatus (500x500):        ${blockEvalMs.toStringAsFixed(3)} ms');
      // ignore: avoid_print
      print('4. BlockList.importRulesJson (1000 rules):       ${blockImportMs.toStringAsFixed(3)} ms');
      // ignore: avoid_print
      print('5. diffText Myers (2500 runes, ~100 edits):      ${diffMs.toStringAsFixed(3)} ms');
      // ignore: avoid_print
      print('6. splitEdgeSuperTopics+stripHtml (2000 calls):  ${htmlHotMs.toStringAsFixed(3)} ms');
      // ignore: avoid_print
      print('7. Status.from+parseCount+links+cookie (500x):   ${parseMs.toStringAsFixed(3)} ms');
      // ignore: avoid_print
      print('8. PngStreamEncoder (1080x1200 RGBA):            ${pngMs.toStringAsFixed(3)} ms');
    } finally {
      await store.flushWrites();
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    }
  });
}
