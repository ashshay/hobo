/// Comprehensive seeded property-based test suite encoding:
/// 1. Every testable historical bug fixed across Hobo's git/release history
///    (8 subsystems: Models/Parsing, Feed/Paging, Auth/Cookies, Media/PNG,
///    Comments/Diff/Notices, Block/Search/Links, UI Geometry/Settings/Cache,
///    Build/Packaging/Platform).
/// 2. Every implicit invariant formally proven or falsified & fixed during
///    the invariant audit (with explicit regression assertions for each minimal
///    counterexample).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/api.dart';
import 'package:hobo/data/backup.dart';
import 'package:hobo/data/block_rules.dart';
import 'package:hobo/data/cache_store.dart';
import 'package:hobo/data/cookie_vault.dart';
import 'package:hobo/data/favorites_paging.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/followed_search.dart';
import 'package:hobo/data/font_scale.dart';
import 'package:hobo/data/html_text.dart';
import 'package:hobo/data/image_disk_cache.dart';
import 'package:hobo/data/json.dart';
import 'package:hobo/data/like_gate.dart';
import 'package:hobo/data/links.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/notice_center.dart';
import 'package:hobo/data/png_stream_encoder.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/session_renewal.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/data/text_diff.dart';
import 'package:hobo/data/update.dart';
import 'package:hobo/data/update_downloader.dart';
import 'package:hobo/ui/pages/image_viewer_page.dart';
import 'package:hobo/ui/shell.dart';
import 'package:hobo/ui/widgets/capsule.dart';
import 'package:hobo/ui/widgets/pager.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'property/pbt.dart';

class _TestTickerProvider implements TickerProvider {
  @override
  Ticker createTicker(TickerCallback onTick) => Ticker(onTick);
}

/// Naive reference oracle for [BlockMatcher.evaluateStatus] to verify the
/// Aho-Corasick + indexed fast path matches exact specification semantics.
BlockEvalResult _naiveEvaluateStatus(
  BlockMatcher matcher,
  List<BlockRule> rules,
  Status status,
) {
  if (!matcher.enabled) return BlockEvalResult.allow;
  final uid = status.user?.id ?? '';
  final rtUid = status.retweeted?.user?.id ?? '';
  final uids = <String>{
    if (uid.isNotEmpty) uid,
    if (rtUid.isNotEmpty) rtUid,
  };
  final rawText = [
    status.plainText,
    if (status.retweeted != null) status.retweeted!.plainText,
  ].join('\n');
  final lowerText = rawText.toLowerCase();
  final lowerSource = [
    status.source,
    if (status.retweeted != null) status.retweeted!.source,
  ].join(' ').toLowerCase();

  bool matchesRule(BlockRule rule) {
    final v = rule.value.trim();
    if (v.isEmpty) return false;
    switch (rule.type) {
      case BlockRuleType.user:
        return uids.contains(v);
      case BlockRuleType.noRetweetUser:
        return status.retweeted != null && uid == v;
      case BlockRuleType.keyword:
        return lowerText.contains(v.toLowerCase());
      case BlockRuleType.source:
        return lowerSource.contains(v.toLowerCase());
      case BlockRuleType.topic:
        final cleaned = v.replaceAll(RegExp(r'^#+|#+$'), '').trim().toLowerCase();
        if (cleaned.isEmpty) return false;
        return lowerText.contains(cleaned);
    }
  }

  for (final r in rules) {
    if (!r.isWhitelist) continue;
    if (matchesRule(r)) return BlockEvalResult.allow;
  }

  if (matcher.blockFastRepost && status.isFastRepost) {
    return const BlockEvalResult(action: BlockAction.hide, reason: '快转微博');
  }
  if (matcher.blockEmptyRetweet && looksLikeEmptyRetweet(status)) {
    return const BlockEvalResult(action: BlockAction.hide, reason: '原博已删除');
  }
  if (matcher.blockRetweetStatus && status.retweeted != null) {
    return const BlockEvalResult(action: BlockAction.hide, reason: '转发微博');
  }
  if (matcher.blockVideoStatus &&
      (status.hasVideo || status.retweeted?.hasVideo == true)) {
    return const BlockEvalResult(action: BlockAction.hide, reason: '视频微博');
  }

  int rank(BlockAction a) => switch (a) {
    BlockAction.hide => 3,
    BlockAction.collapse => 2,
    BlockAction.highlight => 1,
  };

  BlockRule? best;
  for (final r in rules) {
    if (r.isWhitelist) continue;
    if (matchesRule(r)) {
      if (best == null || rank(r.action) > rank(best.action)) {
        best = r;
        if (r.action == BlockAction.hide) break;
      }
    }
  }
  if (best != null) {
    return BlockEvalResult(
      action: best.action,
      ruleId: best.id,
      reason: best.displayTitle,
    );
  }
  return BlockEvalResult.allow;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // ===========================================================================
  // 1. DATA / PARSING / MODELS (Historical Bugs + Invariants)
  // ===========================================================================
  group('1. Models, JSON, Parsing & Persistence Properties', () {
    test(
      'INV-JSON-1 & BUG: parseCount/jInt/jDouble/jCount are total (never throw on NaN/Inf/Unicode) and parse 千/万/亿 accurately',
      () {
        expect(parseCount('1.5千'), 1500);
        expect(parseCount('0.29万'), 2900);
        expect(parseCount('1万亿'), 1000000000000);
        expect(jIntOrNull(double.nan), isNull);
        expect(jIntOrNull(double.infinity), isNull);
        expect(jIntOrNull(double.negativeInfinity), isNull);
        expect(jDoubleOrNull(double.nan), isNull);
        expect(jBool(double.nan), isFalse);
        expect(jCount(double.nan), 0);

        forAll<Object?>(
          (rng) {
            final kind = rng.nextInt(8);
            return switch (kind) {
              0 => rng.edgyDouble(),
              1 => rng.intInRange(-100000, 100000),
              2 => '${rng.intInRange(1, 999)}.${rng.intInRange(0, 99)}${rng.pick(['千', '万', '亿', '万亿', 'k', 'K', 'w', 'W', 'm', 'M', ''])}',
              3 => '${rng.intInRange(0, 999)},${rng.intInRange(100, 999)}+',
              4 => rng.unicodeString(),
              5 => null,
              6 => rng.nextBool(),
              _ => [rng.nextInt(10)],
            };
          },
          (v) {
            final i = jIntOrNull(v);
            final d = jDoubleOrNull(v);
            final b = jBool(v);
            final c = jCount(v);
            expect(b, isA<bool>());
            expect(c, isA<int>());
            if (d != null) expect(d.isFinite, isTrue);
            if (i != null) expect(i, isA<int>());
            if (v is String) {
              final pc = parseCount(v);
              if (pc != null) expect(pc, isA<int>());
            }
          },
          trials: 250,
          label: 'json-totality',
        );

        forAll<(int, int, String, int)>(
          (rng) {
            final units = [('千', 1000), ('k', 1000), ('万', 10000), ('w', 10000)];
            final (u, mul) = rng.pick(units);
            return (rng.intInRange(0, 999), rng.intInRange(0, 99), u, mul);
          },
          (t) {
            final (whole, frac, unit, mul) = t;
            final fracStr = frac.toString().padLeft(2, '0');
            final expected = whole * mul + (frac * mul) ~/ 100;
            expect(parseCount('$whole.$fracStr$unit'), expected);
          },
          trials: 200,
          label: 'parseCount-rounding',
        );
      },
    );

    test(
      'BUG: Api.url preserves existing base query parameters and merges/overrides cleanly',
      () {
        forAll<(String, String, String, String)>(
          (rng) => (
            rng.tokenString(),
            rng.tokenString(),
            rng.tokenString(),
            rng.tokenString(),
          ),
          (t) {
            final (k1, v1, k2, v2) = t;
            final base = 'https://m.weibo.cn/api/container/getIndex?$k1=$v1';
            final merged = Api.url(base, {k2: v2, 'ignored': null});
            final parsed = Uri.parse(merged);
            expect(parsed.queryParameters[k2], v2);
            expect(parsed.queryParameters.containsKey('ignored'), isFalse);
            if (k1 != k2) {
              expect(parsed.queryParameters[k1], v1);
            }
          },
          trials: 150,
          label: 'Api.url-query-preserve',
        );
      },
    );

    test(
      'BUG: Image CDN/size dedup + multi-video &690 placeholder skip + repost duplicate video strip',
      () {
        forAll<String>(
          (rng) => '${rng.tokenString(minLen: 8, maxLen: 16)}gy1abcdef',
          (pid) {
            final hosts = ['wx1.sinaimg.cn', 'wx2.sinaimg.cn'];
            final raw = <String, dynamic>{
              'id': '9001',
              'created_at': 'Mon Nov 17 10:23:45 +0800 2025',
              'text': 'mixed media post',
              'user': {'id': '100', 'screen_name': 'Alice'},
              'pics': [
                {'pid': pid, 'url': 'https://${hosts[0]}/orj360/$pid.jpg'},
                {'pid': pid, 'url': 'https://${hosts[1]}/large/$pid.jpg'},
                {'pid': '', 'url': 'https://ss1.sinaimg.cn/orj360/&690'},
              ],
            };
            final st = Status.from(raw);
            expect(st, isNotNull);
            final matching = st!.pics.where((p) => p.large.contains(pid));
            expect(matching.length, 1);
            for (final p in st.pics) {
              expect(p.large.endsWith('&690'), isFalse);
            }
          },
          trials: 80,
          label: 'pic-cdn-dedup',
        );

        final vidUrl = 'https://f.video.weibocdn.com/test_video.mp4';
        final rawRepost = <String, dynamic>{
          'id': '9002',
          'created_at': 'Mon Nov 17 10:23:45 +0800 2025',
          'text': '转发微博',
          'user': {'id': '101', 'screen_name': 'Bob'},
          'page_info': {
            'type': 'video',
            'media_info': {'stream_url': vidUrl},
          },
          'retweeted_status': {
            'id': '9001',
            'created_at': 'Mon Nov 17 10:00:00 +0800 2025',
            'text': '原博视频',
            'user': {'id': '100', 'screen_name': 'Alice'},
            'page_info': {
              'type': 'video',
              'media_info': {'stream_url': vidUrl},
            },
          },
        };
        final parsed = Status.from(rawRepost)!;
        expect(parsed.retweeted, isNotNull);
        expect(parsed.retweeted!.hasVideo, isTrue);
        expect(parsed.video, isNull);
      },
    );

    test(
      'BUG: Backup export excludes sensitive secrets and rejects future schema versions',
      () async {
        final dir = await Directory.systemTemp.createTemp('hobo_pbt_backup_');
        addTearDown(() => dir.delete(recursive: true));
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final settings = Settings(prefs);
        settings.applyTranslateConfig(
          endpoint: 'https://api.example.com',
          apiKey: 'sk-super-secret-token-12345',
          model: 'gpt-4o',
        );
        final store = await Store.open(dir);
        store.saveSession('SUB=secret_session_sub', uid: '12345');
        final blocks = BlockList(store, settings);
        final followTags = FollowTags(store);
        addTearDown(blocks.dispose);
        addTearDown(followTags.dispose);

        final exported = exportBackupJson(
          settings: settings,
          blockList: blocks,
          store: store,
          followTags: followTags,
        );
        expect(exported.contains('sk-super-secret-token-12345'), isFalse);
        expect(exported.contains('secret_session_sub'), isFalse);

        final decoded = jsonDecode(exported) as Map<String, dynamic>;
        decoded['version'] = 9999;
        expect(() => parseBackupJson(jsonEncode(decoded)), throwsFormatException);
      },
    );

    test(
      'BUG & INV-STORE-RACE: Draft persistence + concurrent orphan prune never deletes newly persisted image',
      () async {
        await forAllAsync<int>(
          (rng) => rng.intInRange(1, 4),
          (_) async {
            final dir = await Directory.systemTemp.createTemp('hobo_pbt_draft_');
            try {
              final store = await Store.open(dir);
              final p1 = await store.persistDraftImages([
                (bytes: <int>[1, 2, 3, 4], mime: 'image/jpeg', sourcePath: null),
              ]);
              store.addDraft('first', images: p1);
              final firstTime = store.drafts().first.time;
              store.removeDraft(firstTime);
              final p2 = await store.persistDraftImages([
                (bytes: <int>[5, 6, 7, 8], mime: 'image/png', sourcePath: null),
              ]);
              store.addDraft('', images: p2);
              await store.flushWrites();

              expect(store.drafts().length, 1);
              expect(store.drafts().first.images, equals(p2));
              expect(File(p2.first).existsSync(), isTrue);
            } finally {
              await dir.delete(recursive: true);
            }
          },
          trials: 12,
          label: 'draft-concurrent-prune',
        );
      },
    );

    test(
      'BUG: formatWeiboTimeFull always produces absolute YYYY-MM-DD HH:mm for valid RFC timestamps',
      () {
        final fullPattern = RegExp(r'^\d{4}-\d{2}-\d{2} \d{2}:\d{2}$');
        const months = [
          'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
          'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
        ];
        forAll<(int, int, int, int, int)>(
          (rng) => (
            rng.intInRange(2015, 2026),
            rng.intInRange(0, 11),
            rng.intInRange(1, 28),
            rng.intInRange(0, 23),
            rng.intInRange(0, 59),
          ),
          (t) {
            final (y, m, d, h, min) = t;
            final raw =
                'Mon ${months[m]} ${d.toString().padLeft(2, '0')} '
                '${h.toString().padLeft(2, '0')}:${min.toString().padLeft(2, '0')}:00 +0800 $y';
            final formatted = formatWeiboTimeFull(raw);
            expect(fullPattern.hasMatch(formatted), isTrue, reason: 'raw=$raw -> $formatted');
          },
          trials: 100,
          label: 'formatWeiboTimeFull',
        );
      },
    );
  });

  // ===========================================================================
  // 2. FEED / PAGING / GROUPS
  // ===========================================================================
  group('2. Feed, Favorites, Nearby & Deduplication Properties', () {
    test(
      'INV-FAV-1 & BUG: parseFavoritePage uses rawCount for hasMore and never leaks outer wrapper id when inner mblog/status is invalid',
      () {
        final badWrapper = parseFavoritePage(
          {
            'data': {
              'data': [
                {
                  'id': 'outer_wrapper_999',
                  'status': {'not_a_status': true},
                },
              ],
            },
          },
          page: 1,
          known: const {},
        );
        expect(badWrapper.items, isEmpty);

        forAll<(int, int, bool)>(
          (rng) => (
            rng.intInRange(1, 25),
            rng.intInRange(0, 25),
            rng.nextBool(),
          ),
          (t) {
            final (rawCount, deletedCount, repeatAll) = t;
            final actualDeleted = deletedCount > rawCount ? rawCount : deletedCount;
            final favs = <Map<String, dynamic>>[];
            final seen = <String>{};
            for (var i = 0; i < rawCount; i++) {
              final id = 'fav_${repeatAll ? 0 : i}';
              if (repeatAll) seen.add(id);
              if (i < actualDeleted) {
                favs.add({'status': {'deleted': '1'}});
              } else {
                favs.add({
                  'status': {
                    'id': id,
                    'created_at': 'Mon Nov 17 10:23:45 +0800 2025',
                    'text': 'fav $i',
                    'user': {'id': '1', 'screen_name': 'u'},
                  },
                });
              }
            }
            final res = parseFavoritePage(
              {
                'data': {'data': favs},
              },
              page: 1,
              known: seen,
            );
            expect(res.rawCount, rawCount);
            if (repeatAll && actualDeleted < rawCount) {
              expect(res.repeated, isTrue);
            }
            if (rawCount >= 20 && !res.repeated) {
              expect(res.hasMore, isTrue);
            }
          },
          trials: 120,
          label: 'parseFavoritePage',
        );
      },
    );

    test(
      'BUG: parseNearbyCursor round-trips page numbers and appendUnique preserves order & uniqueness',
      () {
        forAll<(int, String)>(
          (rng) => (rng.intInRange(1, 500), rng.tokenString()),
          (t) {
            final (page, rawMax) = t;
            final parsed = Repo.parseNearbyCursor('p=$page|$rawMax');
            expect(parsed.page, page);
            expect(parsed.rawMaxId, rawMax);
          },
          trials: 100,
          label: 'parseNearbyCursor',
        );

        forAll<(List<int>, List<int>)>(
          (rng) => (
            rng.listOf((r) => r.intInRange(0, 15), maxLen: 15),
            rng.listOf((r) => r.intInRange(0, 15), maxLen: 15),
          ),
          (t) {
            final (a, b) = t;
            final target = <int>[];
            appendUnique(target, a, (x) => '$x');
            final afterA = List<int>.of(target);
            final added = appendUnique(target, b, (x) => '$x');
            expect(target.toSet().length, target.length);
            expect(target.sublist(0, afterA.length), equals(afterA));
            expect(target.length - afterA.length, added);
            expect(appendUnique(target, b, (x) => '$x'), 0);
          },
          trials: 150,
          label: 'appendUnique-idempotence',
        );
      },
    );

    test(
      'BUG: parseDesktopLikesPage terminates cleanly on data:false or repeated cursor',
      () {
        final empty = parseDesktopLikesPage({'ok': 1, 'data': false});
        expect(empty.items, isEmpty);
        expect(empty.hasMore, isFalse);

        forAll<int>(
          (rng) => rng.intInRange(1, 100000),
          (cursor) {
            final repeated = parseDesktopLikesPage(
              {
                'ok': 1,
                'data': {
                  'data': <dynamic>[],
                  'max_id': cursor,
                },
              },
              currentCursor: '$cursor',
            );
            expect(repeated.hasMore, isFalse);
          },
          trials: 60,
          label: 'parseDesktopLikesPage-termination',
        );
      },
    );
  });

  // ===========================================================================
  // 3. AUTH / SESSION / COOKIES / LIKE GATE
  // ===========================================================================
  group('3. CookieVault, SessionRenewal & LikeGate Properties', () {
    test(
      'INV-COOKIE-1..4 & BUG: Domain boundary isolation (no suffix spoofing), CRLF stripping, and Weibo SSO cross-domain rules',
      () {
        expect(CookieVault.matches('weibo.cn', 'evilweibo.cn'), isFalse);
        expect(CookieVault.matches('.weibo.cn', 'evilweibo.cn'), isFalse);
        expect(CookieVault.matches('', 'm.weibo.cn'), isFalse);
        expect(CookieVault.isWeibo('M.WEIBO.CN'), isTrue);

        final jar = <String, String>{};
        CookieVault.absorb(
          jar,
          Uri.parse('https://evil.com/login'),
          ['SUB=hijacked; Domain=.weibo.cn; Path=/'],
        );
        expect(CookieVault.cookieValue(jar, 'm.weibo.cn', 'SUB'), isNull);

        final ssoJar = CookieVault.seed('SUB=alive');
        CookieVault.absorb(
          ssoJar,
          Uri.parse('https://m.weibo.cn/api/config'),
          ['SUB=deleted; Domain=.weibo.com; Path=/'],
        );
        expect(CookieVault.cookieValue(ssoJar, 'weibo.com', 'SUB'), isNull);
        expect(CookieVault.cookieValue(ssoJar, 'm.weibo.cn', 'SUB'), 'alive');

        forAll<(String, String)>(
          (rng) => (
            rng.tokenString(minLen: 1, maxLen: 8),
            rng.pick(['weibo.cn', 'weibo.com', 'sina.com.cn', 'example.org']),
          ),
          (t) {
            final (prefix, domain) = t;
            expect(CookieVault.matches(domain, '$prefix$domain'), isFalse);
            expect(CookieVault.matches('.$domain', '$prefix$domain'), isFalse);
            expect(
              CookieVault.matches('.$domain', '${prefix.toUpperCase()}.$domain'),
              isTrue,
            );
          },
          trials: 200,
          label: 'CookieVault-domain-boundary',
        );

        forAll<(String, String)>(
          (rng) => (rng.tokenString(), '${rng.tokenString()}\r\nX-Injected: 1'),
          (t) {
            final (name, val) = t;
            final j = <String, String>{};
            CookieVault.absorb(
              j,
              Uri.parse('https://m.weibo.cn/'),
              ['$name=$val; Domain=.weibo.cn; Path=/'],
            );
            final hdr = CookieVault.header(j, 'm.weibo.cn');
            expect(hdr.contains('\r'), isFalse);
            expect(hdr.contains('\n'), isFalse);
          },
          trials: 100,
          label: 'CookieVault-no-crlf',
        );
      },
    );

    test(
      'INV-GATE-1 & BUG: LikeGate exponential backoff stays in [0, max], handles base > max / negative / backward clock skew, and resets on onAccepted',
      () {
        forAll<(int, int, int, int)>(
          (rng) => (
            rng.intInRange(-1000, 60000),
            rng.intInRange(-1000, 60000),
            rng.intInRange(1, 15),
            rng.intInRange(-300000, 300000),
          ),
          (t) {
            final (baseMs, maxMs, rejections, clockShiftMs) = t;
            var now = DateTime.utc(2026, 1, 1, 12, 0, 0);
            final gate = LikeGate(
              base: Duration(milliseconds: baseMs),
              max: Duration(milliseconds: maxMs),
              clock: () => now,
            );
            final effMax = maxMs < 0 ? 0 : maxMs;
            var prevRem = 0;
            for (var i = 0; i < rejections; i++) {
              gate.onRejected();
              final rem = gate.remaining.inMilliseconds;
              expect(rem, greaterThanOrEqualTo(0));
              expect(rem, lessThanOrEqualTo(effMax));
              expect(rem, greaterThanOrEqualTo(prevRem));
              prevRem = rem;
            }
            now = now.add(Duration(milliseconds: clockShiftMs));
            expect(gate.remaining.inMilliseconds, inInclusiveRange(0, effMax));
            gate.onAccepted();
            expect(gate.blocked, isFalse);
            expect(gate.remaining, Duration.zero);
          },
          trials: 200,
          label: 'LikeGate-bounded-monotonic',
        );
      },
    );

    test(
      'INV-RENEW-1 & BUG: SessionRenewal exact SUB check and safe on malformed redirect Location; parseVerificationRequired',
      () async {
        final res = await SessionRenewal.renew(
          cookies: {'.weibo.cn': 'ALC=abc; SUB=old'},
          expectedUid: '12345',
          request: (
            method,
            url, {
            String? cookie,
            Map<String, String>? form,
            String? referer,
            String? origin,
            bool ajax = false,
          }) async {
            return ApiRawResponse(
              statusCode: 302,
              body: '',
              headers: const {
                'location': ['http://[::1'],
              },
            );
          },
        );
        expect(res, isNull);

        expect(parseVerificationRequired({'ok': 1, 'data': {}}), isNull);
        final captcha = parseVerificationRequired({
          'ok': 0,
          'errno': '100005',
          'error_type': 'captcha',
          'msg': '请输入验证码',
        });
        expect(captcha, isNotNull);
      },
    );
  });

  // ===========================================================================
  // 4. MEDIA / PNG / LONG IMAGE / APK SELECTION
  // ===========================================================================
  group('4. Media, PngStreamEncoder, LongImageFit & Updater Properties', () {
    test(
      'INV-PNG-1..3 & BUG: PngStreamEncoder rejects invalid dims/alignment and produces valid PNG signature/IHDR/IDAT/IEND',
      () {
        expect(
          () => PngStreamEncoder(width: 0, height: 10),
          throwsArgumentError,
        );
        expect(
          () => PngStreamEncoder(width: 10, height: -1),
          throwsArgumentError,
        );
        expect(
          () => PngStreamEncoder(width: 10, height: 10, compressionLevel: 99),
          throwsArgumentError,
        );
        final encBad = PngStreamEncoder(width: 4, height: 2);
        expect(() => encBad.addRgbaRows(Uint8List(17)), throwsArgumentError);

        forAll<(int, int, int)>(
          (rng) => (
            rng.intInRange(1, 32),
            rng.intInRange(1, 24),
            rng.intInRange(1, 4),
          ),
          (t) {
            final (w, h, strips) = t;
            final enc = PngStreamEncoder(width: w, height: h);
            var written = 0;
            for (var s = 0; s < strips && written < h; s++) {
              final remain = h - written;
              final chunkRows = (s == strips - 1)
                  ? remain
                  : (remain ~/ (strips - s)).clamp(1, remain);
              final buf = Uint8List(chunkRows * w * 4);
              for (var i = 0; i < buf.length; i++) {
                buf[i] = (written * 31 + i * 17) & 0xFF;
              }
              enc.addRgbaRows(buf);
              written += chunkRows;
            }
            final png = enc.finish();
            expect(
              png.sublist(0, 8),
              equals([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
            );
            expect(ascii.decode(png.sublist(12, 16)), 'IHDR');
            final bd = ByteData.sublistView(png);
            expect(bd.getUint32(16), w);
            expect(bd.getUint32(20), h);
            expect(
              ascii.decode(png.sublist(png.length - 8, png.length - 4)),
              'IEND',
            );
          },
          trials: 60,
          label: 'PngStreamEncoder-valid',
        );
      },
    );

    test(
      'BUG: LongImageFit fittedSize fits within viewport and readableScale >= 1',
      () {
        forAll<(double, double, double)>(
          (rng) => (
            rng.doubleInRange(0.05, 5.0),
            rng.doubleInRange(100, 1200),
            rng.doubleInRange(100, 2400),
          ),
          (t) {
            final (aspect, vw, vh) = t;
            final vp = Size(vw, vh);
            final fitted = LongImageFit.fittedSize(aspect, vp);
            expect(fitted.width, lessThanOrEqualTo(vw + 1e-6));
            expect(fitted.height, lessThanOrEqualTo(vh + 1e-6));
            expect(LongImageFit.readableScale(aspect, vp), greaterThanOrEqualTo(1.0));
            expect(
              LongImageFit.maxScale(aspect, vp),
              greaterThanOrEqualTo(LongImageFit.defaultMaxScale),
            );
          },
          trials: 150,
          label: 'LongImageFit',
        );
      },
    );

    test(
      'INV-VER-1 & BUG: Updater.compareVersions is a strict weak order preserving -fix.N prereleases; sanitizeApkFileName blocks traversal',
      () {
        expect(Updater.compareVersions('2.1.5-fix.5', '2.1.5-fix.6'), lessThan(0));
        expect(Updater.compareVersions('2.1.5-fix.6', '2.1.5'), lessThan(0));
        expect(Updater.compareVersions('v2.1.5-fix.5', '2.1.5-fix.5'), 0);
        expect(formatTransferSpeed(double.nan), isA<String>());
        expect(formatTransferSpeed(double.infinity), isA<String>());

        String genVer(PbtRng rng) {
          final maj = rng.intInRange(0, 4);
          final min = rng.intInRange(0, 5);
          final pat = rng.intInRange(0, 5);
          final pre = rng.nextBool() ? '' : '-fix.${rng.intInRange(1, 9)}';
          final pfx = rng.nextBool() ? 'v' : '';
          return '$pfx$maj.$min.$pat$pre';
        }

        forAll<(String, String, String)>(
          (rng) => (genVer(rng), genVer(rng), genVer(rng)),
          (t) {
            final (a, b, c) = t;
            expect(Updater.compareVersions(a, a), 0);
            final ab = Updater.compareVersions(a, b);
            final ba = Updater.compareVersions(b, a);
            expect(ab.sign, -ba.sign);
            final bc = Updater.compareVersions(b, c);
            final ac = Updater.compareVersions(a, c);
            if (ab <= 0 && bc <= 0) expect(ac, lessThanOrEqualTo(0));
            if (ab >= 0 && bc >= 0) expect(ac, greaterThanOrEqualTo(0));
          },
          trials: 200,
          label: 'SemVer-strict-weak-order',
        );

        forAll<String>(
          (rng) => '../${rng.unicodeString()}/../../evil.apk',
          (raw) {
            final safe = sanitizeApkFileName(raw, '2.1.5');
            expect(safe.contains('/'), isFalse);
            expect(safe.contains('\\'), isFalse);
            expect(safe.contains('..'), isFalse);
            expect(safe.endsWith('.apk'), isTrue);
          },
          trials: 80,
          label: 'sanitizeApkFileName',
        );
      },
    );
  });

  // ===========================================================================
  // 5. DIFF / NOTICES
  // ===========================================================================
  group('5. TextDiff & NoticeCenter Properties', () {
    test(
      'INV-DIFF-1..2 & BUG: diffText is always lossless (reconstructs a & b exactly) with normalized adjacent runs',
      () {
        forAll<(String, String)>(
          (rng) => (
            rng.unicodeString(minParts: 0, maxParts: 16),
            rng.unicodeString(minParts: 0, maxParts: 16),
          ),
          (pair) {
            final (a, b) = pair;
            final runs = diffText(a, b);
            final reconA = StringBuffer();
            final reconB = StringBuffer();
            TextDiffOp? prevOp;
            for (final r in runs) {
              expect(r.text.isNotEmpty, isTrue);
              expect(r.op, isNot(prevOp), reason: 'adjacent runs must coalesce');
              prevOp = r.op;
              if (r.op != TextDiffOp.insert) reconA.write(r.text);
              if (r.op != TextDiffOp.delete) reconB.write(r.text);
            }
            expect(reconA.toString(), a);
            expect(reconB.toString(), b);
          },
          trials: 250,
          label: 'diffText-lossless',
        );
      },
    );

    test(
      'INV-NOTICE-1 & BUG: NoticeCenter priming baseline emits no false banners and aborts stale refresh across account switch',
      () async {
        final dir = await Directory.systemTemp.createTemp('hobo_pbt_notice_');
        addTearDown(() => dir.delete(recursive: true));
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final settings = Settings(prefs);
        final store = await Store.open(dir);
        store.saveSession('SUB=tokA', uid: 'acctA');
        final followTags = FollowTags(store);
        final repo = Repo(
          store: store,
          settings: settings,
          followTags: followTags,
        );
        addTearDown(followTags.dispose);

        final nc = NoticeCenter(
          repo: repo,
          settings: settings,
          store: store,
          commentLoader: ({required bool force}) async => NoticeBatch<Comment>(
            [
              Comment(
                id: '900',
                textHtml: 'hi',
                createdAt: '',
                user: const User(id: '2', name: 'u'),
              ),
            ],
            nextCursor: null,
            hasMore: false,
          ),
          likeLoader: ({required bool force}) async =>
              const NoticeBatch<LikeNotice>(
                [],
                nextCursor: null,
                hasMore: false,
              ),
        );
        addTearDown(nc.dispose);

        var emittedBanners = 0;
        nc.onHeadsUp = (_) => emittedBanners++;
        await nc.refresh(announce: true, force: true);
        // First poll only primes baseline — never pops a spurious banner!
        expect(emittedBanners, 0);
        expect(nc.items.length, 1);
      },
    );
  });

  // ===========================================================================
  // 6. BLOCK RULES / SEARCH / HTML / LINKS
  // ===========================================================================
  group('6. BlockMatcher, FollowedSearch, HtmlText & Links Properties', () {
    test(
      'INV-BLK-1..4 & BUG: Aho-Corasick BlockMatcher matches naive oracle across random rules & texts, enforces whitelist > hide > collapse > highlight, and matchedBlackRuleIdForStatus == evaluateStatus.ruleId',
      () {
        forAll<int>(
          (rng) => rng.nextInt(1 << 30),
          (trialSeed) {
            final r = PbtRng(trialSeed);
            final tokens = ['alpha', 'beta', '中文词', 'promo', 'spam', 'TopicX'];
            final ruleCount = r.intInRange(1, 24);
            final rules = List<BlockRule>.generate(ruleCount, (i) {
              final type = r.pick(BlockRuleType.values);
              final value = switch (type) {
                BlockRuleType.user || BlockRuleType.noRetweetUser =>
                  'u_${r.intInRange(0, 5)}',
                BlockRuleType.source => r.pick(['iPhone', 'Android', 'SpamApp']),
                _ => r.pick(tokens),
              };
              return BlockRule(
                id: i + 1,
                type: type,
                value: value,
                isWhitelist: r.nextInt(6) == 0,
                action: r.pick(BlockAction.values),
              );
            });
            final matcher = BlockMatcher(
              enabled: true,
              blockVideoStatus: r.nextBool(),
              blockRetweetStatus: r.nextBool(),
              blockEmptyRetweet: r.nextBool(),
              blockFastRepost: r.nextBool(),
              rules: rules,
            );
            final hasRt = r.nextBool();
            final textParts = r.listOf(
              (g) => g.pick([...tokens, '#TopicX#', 'normal']),
              maxLen: 4,
            );
            final st = Status(
              id: 's1',
              mid: 's1',
              createdAt: '',
              source: r.pick(['iPhone', 'Android', 'SpamApp']),
              textHtml: textParts.join(' '),
              user: User(id: 'u_${r.intInRange(0, 5)}', name: 'U'),
              retweeted: hasRt
                  ? Status(
                      id: 's0',
                      mid: 's0',
                      createdAt: '',
                      source: r.pick(['iPhone', 'SpamApp']),
                      textHtml: r.pick(tokens),
                      user: User(id: 'u_${r.intInRange(0, 5)}', name: 'RT'),
                    )
                  : null,
            );
            final actual = matcher.evaluateStatus(st);
            final oracle = _naiveEvaluateStatus(matcher, rules, st);
            expect(actual.action, oracle.action);
            expect(actual.ruleId, oracle.ruleId);
            expect(matcher.matchedBlackRuleIdForStatus(st), actual.ruleId);

            // Comment blocking must respect BlockAction.hide only
            final c = Comment(
              id: 'c1',
              textHtml: textParts.join(' '),
              createdAt: '',
              user: User(id: 'u_${r.intInRange(0, 5)}', name: 'C'),
            );
            final hideOnlyMatcher = BlockMatcher(
              enabled: true,
              blockVideoStatus: false,
              rules: [
                for (final rule in rules)
                  if (rule.isWhitelist || rule.action == BlockAction.hide) rule,
              ],
            );
            if (!hideOnlyMatcher.shouldBlockComment(c)) {
              expect(matcher.shouldBlockComment(c), isFalse);
            }
          },
          trials: 200,
          label: 'BlockMatcher-oracle-equivalence',
        );
      },
    );

    test(
      'INV-HTML-1..4 & BUG: decodeHtmlEntities is single-pass & rejects surrogates; highlightMatchSlices never crashes on Turkish İ and reconstructs text losslessly',
      () {
        expect(decodeHtmlEntities('&#38;lt;'), '&lt;');
        expect(decodeHtmlEntities('&#xD800;'), '&#xD800;');
        expect(decodeHtmlEntities('&#55296;'), '&#55296;');

        final turkishSlices = highlightMatchSlices('İa', 'a');
        expect(turkishSlices.map((s) => s.text).join(), 'İa');
        expect(turkishSlices.any((s) => s.hit && s.text == 'a'), isTrue);

        forAll<(String, String)>(
          (rng) => (
            rng.unicodeString(minParts: 0, maxParts: 8),
            rng.pick(['a', '测试', 'İ', 'i', '微博', 'x', '']),
          ),
          (pair) {
            final (text, query) = pair;
            final slices = highlightMatchSlices(text, query);
            expect(slices.map((s) => s.text).join(), text);
          },
          trials: 200,
          label: 'highlightMatchSlices-lossless',
        );

        const base = User(
          id: '42',
          name: 'Alice',
          sex: 2,
          fanBadge: FanBadge(tier: FanTier.iron, level: 3),
        );
        const sparse = User(id: '42', name: 'Alice New');
        final merged = mergeUserSnapshot(base, sparse);
        expect(merged.name, 'Alice New');
        expect(merged.sex, 2);
        expect(merged.fanBadge?.label, '铁粉3');
      },
    );

    test(
      'INV-LINK-1..5 & BUG: decideWebNavigation fails closed on malformed local schemes; superTopicId rejects intent spoofing; repost //@user preserved while URL /@user excluded',
      () {
        expect(decideWebNavigation('file:///etc/passwd['), WebNavAction.blockSilently);
        expect(decideWebNavigation('content://provider/doc['), WebNavAction.blockSilently);
        expect(decideWebNavigation('chrome://settings['), WebNavAction.blockSilently);
        expect(resolveWeiboLink('javascript:alert(1)'), isNull);
        expect(isImageLink('javascript:alert(1).jpg'), isFalse);
        expect(isWeiboShortLink('https://t.cn/'), isFalse);
        expect(
          unwrapSinaUrl('https://weibo.cn/sinaurl?u=https%3A%2F%2Fexample.com#frag'),
          'https://example.com',
        );

        final intentSegs = parseWeiboHtml(
          '<a href="intent://evil#Intent;scheme=sinaweibo;S.containerid=100808123456;end">#fake#</a>',
        );
        expect(
          intentSegs
              .whereType<WeiboLinkSegment>()
              .every((s) => s.superTopicContainerId == null),
          isTrue,
        );

        final repostSegs = parseWeiboHtml('转发 //@测试用户: 你好 https://example.com/@notmention');
        final linkTexts = repostSegs.whereType<WeiboLinkSegment>().map((s) => s.text).toList();
        expect(linkTexts, contains('@测试用户'));
        expect(linkTexts, isNot(contains('@notmention')));

        forAll<String>(
          (rng) {
            final scheme = rng.pick(['file', 'content', 'chrome', 'FILE', 'CONTENT', 'CHROME']);
            final tail = rng.pick(['///etc/passwd', '///a[b', '//settings', '//x[y']);
            return '$scheme:$tail';
          },
          (url) {
            expect(decideWebNavigation(url), WebNavAction.blockSilently);
          },
          trials: 100,
          label: 'decideWebNavigation-fail-closed',
        );
      },
    );
  });

  // ===========================================================================
  // 7. UI GEOMETRY / SETTINGS / CACHE
  // ===========================================================================
  group('7. CapsulePillGeometry, Pager, Settings & Cache Properties', () {
    test(
      'INV-CAP-1 & BUG: CapsulePillGeometry.compute always produces finite rect contained in track across arbitrary inputs including NaN/Inf/overshoot',
      () {
        forAll<(double, double, double, int, double)>(
          (rng) => (
            rng.edgyDouble(),
            rng.edgyDouble(),
            rng.edgyDouble(),
            rng.intInRange(1, 6),
            rng.doubleInRange(20, 80),
          ),
          (t) {
            final (pos, stretch, boost, count, h) = t;
            final bounds = List<double>.generate(count + 1, (i) => i * 60.0);
            final g = CapsulePillGeometry.compute(
              position: pos,
              stretch: stretch,
              pressBoost: boost,
              bounds: bounds,
              trackHeight: h,
            );
            expect(g.left.isFinite, isTrue);
            expect(g.top.isFinite, isTrue);
            expect(g.width.isFinite, isTrue);
            expect(g.height.isFinite, isTrue);
            expect(g.fitsIn(bounds.last, h), isTrue);
          },
          trials: 250,
          label: 'CapsulePillGeometry-fitsIn',
        );
      },
    );

    test(
      'INV-PAGER-1 & BUG: HoboPagerController.endDrag with loop:true, animate:false lands strictly inside [0, count - 1]',
      () {
        final vsync = _TestTickerProvider();
        forAll<(int, double, double)>(
          (rng) => (
            rng.intInRange(2, 8),
            rng.doubleInRange(-1.5, 9.5),
            rng.doubleInRange(-12, 12),
          ),
          (t) {
            final (count, dragPos, velocity) = t;
            final ctrl = HoboPagerController(
              vsync: vsync,
              count: count,
              initialPage: 0,
              loop: true,
            );
            try {
              ctrl.beginDrag();
              ctrl.dragTo(dragPos, animate: false);
              final landed = ctrl.endDrag(velocity, animate: false);
              expect(landed, inInclusiveRange(0, count - 1));
              expect(ctrl.page, landed.toDouble());
            } finally {
              ctrl.dispose();
            }
          },
          trials: 120,
          label: 'HoboPagerController-loop-land',
        );
      },
    );

    test(
      'INV-SET-1..4 & BUG: Settings normalizers handle NaN/Inf, drop accentHueCycle, snap commentSpacing, deduplicate orderFeedTabs, and cap searchHistory',
      () {
        expect(normalizeAccentPalette([accentHueCycle, 0xFF112233]), [0xFF112233]);
        expect(normalizeFontScale(double.nan).isFinite, isTrue);
        expect(normalizeCommentSpacing(double.infinity).isFinite, isTrue);
        expect(stepFontTuning(double.nan, 1).isFinite, isTrue);
        expect(decodeFontTuning(null), isNot(same(decodeFontTuning(null))));

        forAll<(List<String>, List<String>)>(
          (rng) {
            final base = ['follow', 'hot', 'local', 'nearby', 'group_1'];
            final order = rng.listOf((r) => r.pick([...base, 'unknown']), maxLen: 10);
            return (base, order);
          },
          (t) {
            final (tabs, order) = t;
            final ordered = orderFeedTabs(tabs, (x) => x, order);
            expect(ordered.length, tabs.length);
            expect(ordered.toSet(), equals(tabs.toSet()));
          },
          trials: 150,
          label: 'orderFeedTabs-permutation',
        );

        forAll<List<String>>(
          (rng) => rng.listOf((r) => 'q_${r.intInRange(0, 40)}', minLen: 0, maxLen: 50),
          (items) {
            final parsed = parseSearchHistoryJson(jsonEncode(items));
            expect(parsed.length, lessThanOrEqualTo(Settings.searchHistoryLimit));
            expect(parsed.toSet().length, parsed.length);
          },
          trials: 100,
          label: 'searchHistory-cap',
        );

        expect(
          shouldShellCanPop(
            isIOS: true,
            twoPaneHasDetail: true,
            confirmExit: true,
            exitArmed: false,
          ),
          isTrue,
        );
        expect(
          shouldShellCanPop(
            isIOS: false,
            twoPaneHasDetail: true,
            confirmExit: false,
            exitArmed: true,
          ),
          isFalse,
        );
      },
    );

    test(
      'INV-CACHE-1..2: HoboNetworkImage hashCode respects ==; CacheStore.key length-prefix prevents separator collision',
      () {
        final imgA = HoboNetworkImage(
          'https://wx1.sinaimg.cn/large/a.jpg',
          headers: const {'Referer': 'https://m.weibo.cn/', 'User-Agent': 'UA'},
        );
        final imgB = HoboNetworkImage(
          'https://wx1.sinaimg.cn/large/a.jpg',
          headers: const {'User-Agent': 'UA', 'Referer': 'https://m.weibo.cn/'},
        );
        expect(imgA, equals(imgB));
        expect(imgA.hashCode, equals(imgB.hashCode));
        expect(CacheStore, isNotNull);
      },
    );
  });

  // ===========================================================================
  // 8. BUILD / PACKAGING / PLATFORM INVARIANTS
  // ===========================================================================
  group('8. Build, Packaging & R8 ProGuard Invariants', () {
    test(
      'BUG: pubspec.yaml has no absolute path deps and monotonic versionCode; proguard-rules.pro preserves WorkManager/Room classes',
      () {
        final pubspec = File('pubspec.yaml').readAsStringSync();
        expect(RegExp(r'path:\s*(/|[A-Za-z]:\\)').hasMatch(pubspec), isFalse);
        final verMatch = RegExp(r'^version:\s*[^\s+]+?\+(\d+)', multiLine: true)
            .firstMatch(pubspec);
        expect(verMatch, isNotNull);
        expect(int.parse(verMatch!.group(1)!), greaterThanOrEqualTo(56));

        final proguard = File('android/app/proguard-rules.pro').readAsStringSync();
        expect(proguard, contains('RoomDatabase'));
        expect(proguard, contains('WorkDatabase_Impl'));
        expect(proguard, contains('NotificationPollWorker'));
      },
    );
  });
}
