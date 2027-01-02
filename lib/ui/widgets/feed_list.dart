import 'dart:async';

// ignore: unnecessary_import
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/block_rules.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../routes.dart' show openArticle;
import '../theme.dart';
import 'common.dart';
import 'image_actions.dart';
import 'refresh.dart';
import 'reply_sheet.dart';
import 'scroll_anchor.dart';
import 'status_card.dart';
import 'status_style_scope.dart';

/// 一条可以一直往下翻的微博流。分页游标就是接口回的那个 `since_id` / `max_id`；
/// 消息中心这类接口回的是页码，用 [FeedController.paged] 建。
class FeedController extends ChangeNotifier {
  FeedController(
    this._loader, {
    this.gapLoader,
    this.pageSize = 20,
    this.keepPreviousOnRefresh = false,
    this.supportsReverseBrowse = false,
    this.reverseBrowseEnabled,
    this.maxRetainedAfterRefresh = defaultMaxRetainedAfterRefresh,
  }) : _paged = null;

  /// 页码翻页的源：没有游标，到底没有由 [FeedPage.hasMore] 说明。
  FeedController.paged(
    this._paged, {
    this.pageSize = 20,
    this.keepPreviousOnRefresh = false,
    this.supportsReverseBrowse = false,
    this.reverseBrowseEnabled,
    this.maxRetainedAfterRefresh = defaultMaxRetainedAfterRefresh,
  }) : _loader = null,
       gapLoader = null;

  final Future<FeedPage> Function(String? cursor, {required bool force})?
  _loader;

  /// 断档补拉专用加载器（可选）：允许在补拉轮次放大 `count` 以减少串行 RTT 与电台唤醒。
  final Future<FeedPage> Function(
    String? cursor, {
    required bool force,
    required int count,
  })?
  gapLoader;
  final Future<FeedPage> Function(int page, {required bool force})? _paged;
  final int pageSize;

  /// 下拉刷新时是否保留原有内容并在新旧交界处插入分割条。
  final bool keepPreviousOnRefresh;

  /// 时间排序流才支持「逆序浏览」：刷新时把新微博插在当前列表上方，
  /// 保留当前正在看的位置，从下往上读新内容。推荐 / 收藏等非时间流不开。
  final bool supportsReverseBrowse;

  /// 读取用户当前的「逆序浏览」开关；每次刷新时现取，切换后无需重建控制器。
  final bool Function()? reverseBrowseEnabled;

  /// 非逆序模式下拉刷新后保留在内存中的最大条数软上限（<= 0 表示不裁剪）。
  final int maxRetainedAfterRefresh;

  static const int defaultMaxRetainedAfterRefresh = 200;
  static const int gapFillPageSize = 50;

  final List<Status> items = [];

  /// 每页的起始下标与拉取这一页时使用的游标。
  ///
  /// 保存「续看快照」时只存列表的一段切片；切片末尾所在页的起始游标才是
  /// 恢复后能重新取到剩余博文的游标。直接沿用整条列表底部的游标会跳过中间
  /// 一大段，表现为「关注流按时间刷不全」。
  final List<({int start, String? cursor})> _pageStarts = [];

  String? _cursor;
  String? _knownNewestId;
  int _page = 0;
  bool _started = false;
  bool _disposed = false;
  bool loading = false;
  bool loadingMore = false;
  bool refreshing = false;
  bool atEnd = false;
  String? error;

  /// 刷新保留旧内容后，插入「以下是上次看到的内容」分割线的目标微博 id。
  String? newItemsDividerBeforeId;
  int lastNewCount = 0;

  /// 最近一次 [refresh] 实际刷出的新微博数量（每次刷新重置，供首页按钮指示器展示）。
  int lastRefreshNewCount = 0;

  /// 最近一次刷新按逆序模式前插了多少条；界面据此决定是否恢复刷新前的锚点。
  int lastReversePrependCount = 0;

  /// 判断新页是否与旧块接上的头部样本窗口大小（容忍前几条偶发被删）。
  static const int reverseHeadWindow = 15;

  bool get reverseBrowseActive =>
      supportsReverseBrowse &&
      keepPreviousOnRefresh &&
      _loader != null &&
      (reverseBrowseEnabled?.call() ?? false);

  /// 当刷新与旧列表之间超过自动补齐页数上限仍无重叠（存在时间断档）时，
  /// 记录断档位置与独立游标，供用户点按「继续补齐」无缝衔接，避免中间博文丢失。
  String? gapBeforeId;
  String? gapCursor;
  int gapPage = 1;
  bool loadingGap = false;
  bool get hasGap =>
      gapBeforeId != null && (gapCursor?.isNotEmpty ?? false || _paged != null);

  void clearNewItemsDivider() {
    if (newItemsDividerBeforeId == null &&
        lastNewCount == 0 &&
        gapBeforeId == null) {
      return;
    }
    newItemsDividerBeforeId = null;
    lastNewCount = 0;
    gapBeforeId = null;
    gapCursor = null;
    gapPage = 1;
    _notify();
  }

  bool get started => _started;
  bool get isEmpty => items.isEmpty;
  String? get cursor => _cursor;

  /// 上次刷新/恢复时已知的最新一条微博 id；即使用户滚得很深、快照切片
  /// 不包含它，也仍以它为「自上次以来」的边界。
  String? get knownNewestId => _knownNewestId;

  int get page => _page;
  List<({int start, String? cursor})> get pageStarts =>
      List.unmodifiable(_pageStarts);

  ({int start, String? cursor})? _pageStartFor(int index) {
    if (index < 0) return null;
    ({int start, String? cursor})? hit;
    for (final page in _pageStarts) {
      if (page.start > index) break;
      hit = page;
    }
    return hit;
  }

  /// [index] 所在页的起始游标；没有页边界信息时返回 null。
  String? pageStartCursorOf(int index) => _pageStartFor(index)?.cursor;

  /// [index] 所在页在列表里的起始下标。
  int pageStartOf(int index) => _pageStartFor(index)?.start ?? 0;

  /// 页面在请求还没回来时被关掉是很常见的事，别让回来的那一帧再撞上去。
  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> ensureLoaded() async {
    if (_started) return;
    await refresh();
  }

  /// 用上次落盘的列表 / 游标恢复：不发起网络请求，用户下拉刷新才回源。
  ///
  /// 列表原样铺回来，所以上次刷到的那条、以及它前面的内容都还在；
  /// 续页接着上次的游标与页码走，不会从第一页重新拉一遍。
  void restore(
    List<Status> saved, {
    String? cursor,
    int page = 1,
    bool atEnd = false,
    List<({int start, String? cursor})> pageStarts = const [],
    String? headId,
  }) {
    items.clear();
    final seen = <String>{};
    for (final status in saved) {
      final id = status.id;
      if (id.isNotEmpty && !seen.add(id)) continue;
      items.add(status);
    }
    _cursor = cursor;
    _knownNewestId = (headId != null && headId.isNotEmpty)
        ? headId
        : (items.isNotEmpty && items.first.id.isNotEmpty
              ? items.first.id
              : null);
    _page = page < 1 ? 1 : page;
    this.atEnd = atEnd;
    _pageStarts
      ..clear()
      // 切片第一项所在页的起点可能在切片之外：用 null 表示「这一页不能直接
      // 续拉」，避免把切片上方已经看过的内容又追加到列表底部。
      ..add((start: 0, cursor: null));
    for (final pageStart in pageStarts) {
      if (pageStart.start > 0 && pageStart.start < items.length) {
        _pageStarts.add((start: pageStart.start, cursor: pageStart.cursor));
      }
    }
    _started = true;
    error = null;
    _notify();
  }

  Future<FeedPage> _loadGapPage(String? cursor) {
    final customGap = gapLoader;
    if (customGap != null) {
      return customGap(cursor, force: true, count: gapFillPageSize);
    }
    return _loader!(cursor, force: true);
  }

  Future<void> refresh() async {
    if (loading || refreshing || loadingMore || loadingGap) return;
    _started = true;
    refreshing = loading = true;
    error = null;
    lastRefreshNewCount = 0;
    lastReversePrependCount = 0;
    _notify();
    try {
      final paged = _paged;
      final page = paged != null
          ? await paged(1, force: true)
          : await _loader!(null, force: true);
      final oldItems = List<Status>.of(items);
      final freshAll = _dedupeList(page.items);
      final knownHead = supportsReverseBrowse ? _knownNewestId : null;
      if (keepPreviousOnRefresh &&
          oldItems.isNotEmpty &&
          reverseBrowseActive) {
        await _mergeReverse(page);
      } else if (keepPreviousOnRefresh && oldItems.isNotEmpty) {
        final oldNonTopIds = _nonTopIdsOf(oldItems);
        final oldHeadTime = _firstNonTopTimeOf(oldItems);
        final collected = List<Status>.of(freshAll);
        final collectedIds = <String>{
          for (final s in collected)
            if (s.id.isNotEmpty) s.id,
        };
        var hasOverlap =
            _pageOverlapsOld(collected, oldNonTopIds, oldHeadTime) ||
            (knownHead != null &&
                knownHead.isNotEmpty &&
                collected.any((s) => s.id == knownHead));
        var nextCursor = page.sinceId;
        var currentPage = 1;
        var reachedEnd = paged != null
            ? page.hasMore == false || page.items.isEmpty
            : nextCursor == null || nextCursor.isEmpty;

        // 断档自动补齐：从最新一页沿游标一路往旧方向翻，直到与旧列表（排除置顶）重叠、
        // 命中已知头节点、跨过旧首条时间或到底；不设固定页数上限。
        while (!hasOverlap && !reachedEnd) {
          final prevCursor = nextCursor;
          FeedPage extra;
          try {
            extra = paged != null
                ? await paged(currentPage + 1, force: true)
                : await _loadGapPage(nextCursor);
          } on Object {
            break;
          }
          if (extra.items.isEmpty) {
            if (paged != null) {
              reachedEnd = true;
              break;
            }
            // 整页都是广告 / 被过滤时游标仍可能继续前进，不能因为本页没有
            // 可显示内容就把整条流判到底。
            final nextAfterEmpty = extra.sinceId;
            if (nextAfterEmpty == null ||
                nextAfterEmpty.isEmpty ||
                nextAfterEmpty == prevCursor) {
              reachedEnd = true;
              break;
            }
            nextCursor = nextAfterEmpty;
            continue;
          }
          var addedAny = false;
          for (final s in extra.items) {
            if (!s.isTop && s.id.isNotEmpty && oldNonTopIds.contains(s.id)) {
              hasOverlap = true;
            }
            if (s.id.isNotEmpty && s.id == knownHead) {
              hasOverlap = true;
            }
            if (s.id.isEmpty || collectedIds.add(s.id)) {
              collected.add(s);
              addedAny = true;
            }
          }
          if (!hasOverlap &&
              _crossedTimeBoundary(extra.items, oldHeadTime)) {
            hasOverlap = true;
          }
          if (paged != null) {
            currentPage += 1;
            if (extra.hasMore == false) reachedEnd = true;
          } else {
            nextCursor = extra.sinceId;
            if (nextCursor == null ||
                nextCursor.isEmpty ||
                (nextCursor == prevCursor && !addedAny)) {
              reachedEnd = true;
            }
          }
        }

        // 有「上次已知最新一条」时，以它为界：之前的才是新微博；它及其
        // 之后的旧微博只用于恢复连续内容，不能算进「新增」。
        final knownIndex = knownHead == null
            ? -1
            : collected.indexWhere((s) => s.id == knownHead);
        final freshPart = knownIndex >= 0
            ? collected.sublist(0, knownIndex)
            : collected;
        final knownPart = knownIndex >= 0
            ? collected.sublist(knownIndex)
            : const <Status>[];
        final merged = mergeRefreshedStatuses(
          oldItems,
          freshPart,
          knownOldItems: knownPart,
        );
        final insertedCount = merged.items.length - oldItems.length;
        items
          ..clear()
          ..addAll(merged.items);
        _shiftPageStartsAfterInsert(0, insertedCount);
        newItemsDividerBeforeId = merged.dividerBeforeId;
        lastNewCount = merged.newCount;
        lastRefreshNewCount = merged.newCount;

        if (!merged.hasOverlap &&
            !reachedEnd &&
            merged.dividerBeforeId != null) {
          gapBeforeId = merged.dividerBeforeId;
          gapCursor = paged != null ? '${currentPage + 1}' : nextCursor;
          gapPage = currentPage;
        } else {
          gapBeforeId = null;
          gapCursor = null;
          gapPage = 1;
        }

        // 旧列表还在时，底部游标必须保留：用第一页游标覆盖它会让续页把已经
        // 加载过的页重新拉一遍（看起来就是「刷不出更早的博文」）。
        if (_cursor == null && !atEnd) {
          _page = currentPage;
          _cursor = nextCursor;
          atEnd = reachedEnd;
        }
        // 有新内容时给底部游标一次重新试探的机会：上一次 atEnd 可能只是
        // 某一页为空 / 游标暂时没前进造成的误判。
        if (merged.newCount > 0 && _cursor != null) {
          atEnd = false;
        }
        // 非逆序刷新回到顶部后，按页边界裁剪超长尾部，控制内存占用与过滤/去重开销。
        _trimTailAfterRefresh(merged.newCount);
      } else {
        final prevIds = <String>{
          for (final s in oldItems)
            if (s.id.isNotEmpty) s.id,
        };
        items
          ..clear()
          ..addAll(freshAll);
        _pageStarts
          ..clear()
          ..add((start: 0, cursor: null));
        newItemsDividerBeforeId = null;
        lastNewCount = 0;
        lastRefreshNewCount = oldItems.isEmpty
            ? freshAll.length
            : freshAll
                  .where((s) => s.id.isEmpty || !prevIds.contains(s.id))
                  .length;
        gapBeforeId = null;
        gapCursor = null;
        gapPage = 1;
        _page = 1;
        _cursor = page.sinceId;
        atEnd = paged != null
            ? page.hasMore == false || page.items.isEmpty
            : page.sinceId == null || page.sinceId!.isEmpty;
      }
      if (items.isNotEmpty && items.first.id.isNotEmpty) {
        _knownNewestId = items.first.id;
      }
    } on Object catch (e) {
      error = e.toString();
    } finally {
      loading = false;
      refreshing = false;
      _notify();
    }
  }

  /// 逆序浏览的增量刷新：只把新拉到的微博插在列表最上方，底部游标保持不动。
  ///
  /// 首屏与旧列表头部没有重叠时，顺着游标一直补拉到衔接或到底；
  /// 中途失败或游标异常时，才在新旧交界处留下断档游标交给「点击继续补齐」。
  Future<void> _mergeReverse(FeedPage firstPage) async {
    final loader = _loader;
    if (loader == null) return;
    final firstUnique = _dedupeList(firstPage.items);
    final existingIds = <String>{
      for (final status in items)
        if (status.id.isNotEmpty) status.id,
    };
    final knownHead = _knownNewestId;
    final useKnownBoundary =
        knownHead != null &&
        knownHead.isNotEmpty &&
        !existingIds.contains(knownHead);
    bool containsKnown(List<Status> pageItems) =>
        useKnownBoundary && pageItems.any((status) => status.id == knownHead);
    final gapIndex = gapBeforeId == null
        ? -1
        : items.indexWhere((status) => status.id == gapBeforeId);
    final headEnd = gapIndex >= 0 ? gapIndex : items.length;
    final headWindow = items.take(headEnd).take(reverseHeadWindow).toList();
    final headIds = _nonTopIdsOf(headWindow);
    final headTime = _firstNonTopTimeOf(headWindow);

    bool overlapsHead(List<Status> pageItems) {
      if (pageItems.isEmpty) return false;
      final candidates = pageItems.length == 1
          ? pageItems
          : pageItems.skip(1).toList();
      if (candidates.any(
        (status) =>
            !status.isTop &&
            status.id.isNotEmpty &&
            headIds.contains(status.id),
      )) {
        return true;
      }
      return _crossedTimeBoundary(candidates, headTime);
    }

    final collected = <Status>[];
    final seen = <String>{...existingIds};
    for (final status in firstUnique) {
      if (status.id.isEmpty || seen.add(status.id)) collected.add(status);
    }
    if (collected.isEmpty) {
      lastRefreshNewCount = 0;
      return;
    }

    var bridged = overlapsHead(firstUnique) || containsKnown(firstUnique);
    var cursor = firstPage.sinceId;
    while (!bridged && cursor != null && cursor.isNotEmpty) {
      final FeedPage next;
      try {
        next = await _loadGapPage(cursor);
      } on Object {
        break;
      }
      final unique = _dedupeList(next.items);
      if (unique.isNotEmpty) {
        for (final status in unique) {
          if (status.id.isEmpty || seen.add(status.id)) collected.add(status);
        }
        if (overlapsHead(unique) || containsKnown(unique)) bridged = true;
      }
      final nextCursor = next.sinceId;
      if (nextCursor == null ||
          nextCursor.isEmpty ||
          nextCursor == cursor) {
        cursor = null;
        break;
      }
      cursor = nextCursor;
    }

    // 快照只保存锚点附近的切片时，knownHead 可能不在当前列表里。以它为界
    // 拆出新微博与「以前看过、但切片没保留」的旧内容，避免把旧微博算新增。
    var newPart = collected;
    var knownPart = const <Status>[];
    if (useKnownBoundary) {
      final knownIndex = collected.indexWhere(
        (status) => status.id == knownHead,
      );
      if (knownIndex >= 0) {
        newPart = collected.sublist(0, knownIndex);
        knownPart = collected.sublist(knownIndex);
      }
    }
    final inserted = <Status>[...newPart, ...knownPart];
    if (inserted.isEmpty) {
      lastRefreshNewCount = 0;
      if (items.isNotEmpty && items.first.id.isNotEmpty) {
        _knownNewestId = items.first.id;
      }
      return;
    }
    final oldHeadAnchor = _firstNonEmptyIdStatus(items);
    final oldHeadId = oldHeadAnchor?.id ?? '';
    items.insertAll(0, inserted);
    _shiftPageStartsAfterInsert(0, inserted.length);
    final dividerAnchor =
        _firstNonEmptyIdStatus(knownPart)?.id ?? oldHeadId;
    newItemsDividerBeforeId = newPart.isEmpty || dividerAnchor.isEmpty
        ? null
        : dividerAnchor;
    lastNewCount = newPart.length;
    lastRefreshNewCount = newPart.length;
    lastReversePrependCount = inserted.length;
    if (_cursor == null && !atEnd) {
      _page = 1;
      _cursor = cursor;
      atEnd = cursor == null || cursor.isEmpty;
    }
    if (!bridged &&
        cursor != null &&
        cursor.isNotEmpty &&
        oldHeadId.isNotEmpty) {
      gapBeforeId = oldHeadId;
      gapCursor = cursor;
      gapPage = 1;
    }
    if (items.isNotEmpty && items.first.id.isNotEmpty) {
      _knownNewestId = items.first.id;
    }
  }

  /// 手动补齐断档：从 [gapCursor] 继续往旧方向拉取并插回 [gapBeforeId] 之前，直到与旧列表重叠。
  Future<void> loadGap() async {
    final anchorId = gapBeforeId;
    if (loading || refreshing || loadingMore || loadingGap || anchorId == null) {
      return;
    }
    final paged = _paged;
    var cursor = gapCursor;
    if (paged == null && (cursor == null || cursor.isEmpty)) return;
    loadingGap = true;
    error = null;
    _notify();
    try {
      final anchorIdx = items.indexWhere((s) => s.id == anchorId);
      final oldTail = anchorIdx >= 0
          ? items.skip(anchorIdx).toList()
          : const <Status>[];
      final oldNonTopIds = _nonTopIdsOf(oldTail);
      final oldAllIds = <String>{
        for (final s in oldTail)
          if (s.id.isNotEmpty) s.id,
      };
      final oldTailHeadTime = _firstNonTopTimeOf(oldTail);
      final existingHeadIds = <String>{
        if (anchorIdx >= 0)
          for (final s in items.take(anchorIdx))
            if (s.id.isNotEmpty) s.id,
      };
      final insertBatch = <Status>[];
      var hasOverlap = false;
      var currentPage = gapPage;
      var reachedEnd = false;

      while (!hasOverlap && !reachedEnd) {
        final prevCursor = cursor;
        final extra = paged != null
            ? await paged(currentPage + 1, force: true)
            : await _loadGapPage(cursor);
        if (extra.items.isEmpty) {
          if (paged != null) {
            reachedEnd = true;
            break;
          }
          final nextAfterEmpty = extra.sinceId;
          if (nextAfterEmpty == null ||
              nextAfterEmpty.isEmpty ||
              nextAfterEmpty == prevCursor) {
            reachedEnd = true;
            break;
          }
          cursor = nextAfterEmpty;
          continue;
        }
        var addedAny = false;
        for (final s in extra.items) {
          if (s.id.isNotEmpty && oldAllIds.contains(s.id)) {
            if (!s.isTop && oldNonTopIds.contains(s.id)) {
              hasOverlap = true;
            }
            continue;
          }
          if (s.id.isEmpty || existingHeadIds.add(s.id)) {
            insertBatch.add(s);
            addedAny = true;
          }
        }
        if (!hasOverlap &&
            _crossedTimeBoundary(extra.items, oldTailHeadTime)) {
          hasOverlap = true;
        }
        if (paged != null) {
          currentPage += 1;
          if (extra.hasMore == false) reachedEnd = true;
        } else {
          cursor = extra.sinceId;
          if (cursor == null ||
              cursor.isEmpty ||
              (cursor == prevCursor && !addedAny)) {
            reachedEnd = true;
          }
        }
      }

      if (insertBatch.isNotEmpty) {
        final insertAt = items.indexWhere((s) => s.id == anchorId);
        if (insertAt >= 0) {
          items.insertAll(insertAt, insertBatch);
          _shiftPageStartsAfterInsert(insertAt, insertBatch.length);
        } else {
          items.addAll(insertBatch);
        }
        lastNewCount += insertBatch.length;
      }
      if (hasOverlap || reachedEnd) {
        gapBeforeId = null;
        gapCursor = null;
        gapPage = 1;
      } else {
        gapCursor = paged != null ? '${currentPage + 1}' : cursor;
        gapPage = currentPage;
      }
    } on Object catch (e) {
      error = e.toString();
    } finally {
      loadingGap = false;
      _notify();
    }
  }

  Future<void> loadMore() async {
    if (loading || refreshing || loadingMore || loadingGap || atEnd) return;
    loadingMore = true;
    _notify();
    try {
      final paged = _paged;
      if (paged != null) {
        final page = await paged(_page + 1, force: false);
        final fresh = _dedupe(page.items);
        _recordPageStart(null);
        items.addAll(fresh);
        _page += 1;
        if (page.hasMore == false || page.items.isEmpty) atEnd = true;
      } else {
        // 整页都是广告 / 被过滤时游标仍在前进：继续翻，不要因为一页没有
        // 可显示内容就把整条流判到底。最多连续跳过 6 页，防止上游游标异常时空转。
        var cursor = _cursor;
        var rounds = 0;
        final seen = <String>{
          for (final s in items)
            if (s.id.isNotEmpty) s.id,
        };
        while (true) {
          _recordPageStart(cursor);
          final page = await _loader!(cursor, force: false);
          final fresh = <Status>[
            for (final status in page.items)
              if (status.id.isEmpty || seen.add(status.id)) status,
          ];
          items.addAll(fresh);
          final next = page.sinceId;
          if (next == null ||
              next.isEmpty ||
              (next == cursor && fresh.isEmpty)) {
            atEnd = true;
            _cursor = next ?? _cursor;
            break;
          }
          _cursor = next;
          cursor = next;
          rounds++;
          if (fresh.isNotEmpty || rounds >= 6) break;
        }
      }
    } on Object catch (e) {
      error = e.toString();
    } finally {
      loadingMore = false;
      _notify();
    }
  }

  /// 在 [insertAt] 插入 [addedCount] 条后同步后移受影响的页边界下标。
  void _shiftPageStartsAfterInsert(int insertAt, int addedCount) {
    if (addedCount <= 0) return;
    final oldStarts = List<({int start, String? cursor})>.of(_pageStarts);
    _pageStarts.clear();
    if (insertAt <= 0) {
      _pageStarts.add((start: 0, cursor: null));
      for (final pageStart in oldStarts) {
        if (pageStart.cursor == null || pageStart.cursor!.isEmpty) continue;
        final shifted = pageStart.start + addedCount;
        if (shifted > 0 &&
            shifted < items.length &&
            _pageStarts.last.start != shifted) {
          _pageStarts.add((start: shifted, cursor: pageStart.cursor));
        }
      }
      return;
    }
    for (final pageStart in oldStarts) {
      final nextStart = pageStart.start >= insertAt
          ? pageStart.start + addedCount
          : pageStart.start;
      if (nextStart >= 0 &&
          nextStart < items.length &&
          (_pageStarts.isEmpty || _pageStarts.last.start != nextStart)) {
        _pageStarts.add((start: nextStart, cursor: pageStart.cursor));
      }
    }
    if (_pageStarts.isEmpty && items.isNotEmpty) {
      _pageStarts.add((start: 0, cursor: null));
    }
  }

  /// 非逆序刷新回到顶部后按页边界裁剪超长尾部，避免 `items` 随多次刷新无限膨胀。
  void _trimTailAfterRefresh(int newCount) {
    if (reverseBrowseActive ||
        !keepPreviousOnRefresh ||
        _paged != null ||
        maxRetainedAfterRefresh <= 0 ||
        newCount <= 0) {
      return;
    }

    var minCut = newCount + 1;
    if (newItemsDividerBeforeId != null) {
      final idx = items.indexWhere((s) => s.id == newItemsDividerBeforeId);
      if (idx >= 0 && idx + 1 > minCut) minCut = idx + 1;
    }
    if (gapBeforeId != null) {
      final idx = items.indexWhere((s) => s.id == gapBeforeId);
      if (idx >= 0 && idx + 1 > minCut) minCut = idx + 1;
    }
    final targetKeep = maxRetainedAfterRefresh > minCut
        ? maxRetainedAfterRefresh
        : minCut;
    if (items.length <= targetKeep) return;

    ({int start, String? cursor})? cut;
    ({int start, String? cursor})? fallbackCut;
    for (final pageStart in _pageStarts) {
      if (pageStart.start < minCut || pageStart.start >= items.length) {
        continue;
      }
      if (pageStart.cursor == null || pageStart.cursor!.isEmpty) continue;
      if (pageStart.start <= targetKeep) {
        cut = pageStart;
      } else {
        fallbackCut ??= pageStart;
        break;
      }
    }
    final chosen = cut ?? fallbackCut;
    if (chosen == null || chosen.start >= items.length) return;
    items.removeRange(chosen.start, items.length);
    _cursor = chosen.cursor;
    atEnd = false;
    _pageStarts.removeWhere((p) => p.start >= chosen.start);
  }

  /// 记录即将拉取的一页在列表中的起始下标与使用的游标。
  void _recordPageStart(String? cursor) {
    if (items.isEmpty) {
      if (_pageStarts.isEmpty) {
        _pageStarts.add((start: 0, cursor: cursor));
      } else {
        _pageStarts[0] = (start: 0, cursor: cursor);
      }
      return;
    }
    if (_pageStarts.isEmpty) {
      _pageStarts.add((start: 0, cursor: null));
    }
    if (_pageStarts.last.start == items.length) {
      _pageStarts[_pageStarts.length - 1] = (
        start: items.length,
        cursor: cursor,
      );
    } else {
      _pageStarts.add((start: items.length, cursor: cursor));
    }
  }

  List<Status> _dedupe(List<Status> page) {
    final seen = items.map((s) => s.id).toSet();
    return [
      for (final status in page)
        if (!seen.contains(status.id)) status,
    ];
  }

  List<Status> _dedupeList(List<Status> page) {
    final seen = <String>{};
    return [
      for (final status in page)
        if (status.id.isEmpty || seen.add(status.id)) status,
    ];
  }

  void replace(Status status) {
    final index = items.indexWhere((s) => s.id == status.id);
    if (index < 0) return;
    items[index] = status;
    _notify();
  }

  void remove(String id) {
    items.removeWhere((s) => s.id == id || s.mid == id);
    _notify();
  }
}

/// 点赞：先改本地卡片，失败再撤回。列表本身没有独立状态，乐观更新最顺手。
///
/// 个人主页的几个栏目各有自己的 [FeedController]，但行为要跟信息流一致，
/// 所以抽成顶层函数共用。
Future<void> toggleStatusLike(
  BuildContext context,
  FeedController controller,
  Status status,
) async {
  final repo = context.read<Repo>();
  final settings = context.read<Settings>();
  // 刚被微博限流过就别再「先点亮再回弹」了，直接说清楚。
  if (repo.likeBlocked) {
    showHoboToast(context, '点赞太频繁，稍后再试', level: BannerLevel.warning);
    return;
  }
  if (settings.confirmLike && !status.liked) {
    final ok = await showHoboConfirm(
      context,
      title: '给 @${status.user?.name ?? '这条'} 点个赞？',
      confirmText: '点赞',
    );
    if (ok != true || !context.mounted) return;
  }
  final next = !status.liked;
  controller.replace(
    status.copyWith(
      liked: next,
      attitudes: (status.attitudes + (next ? 1 : -1)).clamp(0, 1 << 30),
    ),
  );
  try {
    await repo.like(status.id, liked: status.liked);
  } on Object catch (e) {
    if (!context.mounted) return;
    controller.replace(status);
    showHoboToast(
      context,
      e.toString(),
      level: repo.likeBlocked ? BannerLevel.warning : BannerLevel.error,
    );
  }
}

/// 转发：打开半屏转发面板，成功后把卡片上的转发数 +1。
Future<void> repostStatus(
  BuildContext context,
  FeedController controller,
  Status status,
) async {
  final result = await showReplySheet(
    context,
    mode: ReplySheetMode.repost,
    status: status,
  );
  if (result == null || !context.mounted) return;
  controller.replace(status.copyWith(reposts: status.reposts + 1));
  showHoboToast(context, result.alsoCommented ? '已转发并评论' : '已转发');
}

/// 微博列表：滚动到底自动翻页，空态与错误态统一。
class StatusList extends StatefulWidget {
  const StatusList({
    super.key,
    required this.controller,
    this.scrollController,
    this.onScroll,
    this.leading = const [],
    this.headerSliver,
    this.header,
    this.padding,
    this.onOpenStatus,
    this.onOpenComments,
    this.onOpenUser,
    this.onOpenImage,
    this.onOpenVideo,
    this.onLongPressStatus,
    this.onEditHistory,
    this.onOpenArticle,
    this.onLink,
    this.emptyTitle = '这里还没有内容',
    this.emptyMessage,
    this.emptyAction,
    this.dockInset = true,
    this.onRefresh,
    this.onAfterLoadGap,
    this.refreshInset,
    this.lastReadBeforeId,
    this.applyBlockFilter = true,
    this.hiddenSuperTopicId,
  });

  final FeedController controller;

  /// 外层注入的滚动控制器（保存 / 恢复位置、刷新后回顶）；不传则内部自建。
  final ScrollController? scrollController;

  /// 每次滚动回报 `(delta, atTop)`：delta > 0 是往下翻。
  final void Function(double delta, bool atTop)? onScroll;
  final List<Widget> leading;

  /// 钉在列表顶部的 sliver（个人页的折叠头）。给了它就用 CustomScrollView，
  /// 其余页面仍然是 ListView，行为不变。
  final Widget? headerSliver;
  final Widget? header;
  final EdgeInsets? padding;
  final ValueChanged<Status>? onOpenStatus;

  /// 点操作栏「评论」：打开详情并直接落到评论区；不传则退回 [onOpenStatus]。
  final ValueChanged<Status>? onOpenComments;
  final ValueChanged<User>? onOpenUser;
  final void Function(List<Pic> pics, int index)? onOpenImage;

  /// 点视频封面：`(这条微博的全部视频, 当前第几个)`，多视频微博靠它从任意一段进播放页。
  final void Function(List<VideoInfo> videos, int index)? onOpenVideo;
  /// 长按一条微博：可以返回一个 Future，列表会保持通栏高亮直到动作面板关闭。
  final FutureOr<void> Function(Status)? onLongPressStatus;
  final ValueChanged<Status>? onEditHistory;
  final ValueChanged<ArticleCardInfo>? onOpenArticle;

  /// 正文里的链接（`@`、话题、网页、「查看图片」）。
  final ValueChanged<String>? onLink;
  final String emptyTitle;
  final String? emptyMessage;
  final Widget? emptyAction;
  final bool dockInset;

  /// 下拉刷新；不传就刷这个列表自己的控制器。
  final Future<void> Function()? onRefresh;

  /// 手动点击「补齐断档」成功后的回调（便于外层及时更新续看快照）。
  final VoidCallback? onAfterLoadGap;

  /// 刷新指示器的落点；不传按内容留白算。折叠头这种「顶部被固定占住」的
  /// 页面要显式给，否则药丸会压在封面上。
  final double? refreshInset;

  /// 在指定微博前面插一行「上次刷到这里」。值为那条微博的 id；
  /// 刷新到最新后由列表页清空。
  final String? lastReadBeforeId;

  /// 是否应用屏蔽与白名单过滤（自己的主页等场景可关闭）。
  final bool applyBlockFilter;

  /// 当前正在浏览的超话容器 ID（透传给卡片避免重复显示同名超话眉标）。
  final String? hiddenSuperTopicId;

  @override
  State<StatusList> createState() => StatusListState();
}

class StatusListState extends State<StatusList> {
  ScrollController? _ownedScroll;
  double _lastPixels = 0;
  bool _loadMoreQueued = false;
  final Set<String> _expandedCollapsedIds = {};
  List<Status> _lastVisibleItems = const [];
  int _controllerRev = 0;
  int _cachedRev = -1;
  BlockMatcher? _cachedMatcher;
  FeedController? _cachedController;
  List<Status> _cachedVisibleItems = const [];
  Set<String> _cachedVisibleIds = const {};
  Map<String, BlockEvalResult> _cachedEvalMap = const {};

  /// 扁平列表的长按高亮：按下约 120ms 才亮，滑动超过 10px 立刻取消。
  /// 用 [ValueNotifier] 局部刷新高亮层，避免按压 / 抬手时重建整张列表。
  Timer? _pressDelay;
  int? _pressPointer;
  Offset? _pressOrigin;
  String? _pressCandidateId;
  final ValueNotifier<String?> _highlightedStatusId = ValueNotifier<String?>(
    null,
  );
  bool _keepPressForActions = false;

  ScrollController get _scroll =>
      widget.scrollController ?? (_ownedScroll ??= ScrollController());

  /// 刷新前记下当前视口最上面那条微博，以及它的顶部已经滚出视口多少像素。
  /// 逆序刷新把新微博插到列表上方后，用它把这条微博放回原来的位置。
  ({String id, double offset})? capturePrependAnchor() {
    if (!_scroll.hasClients) return null;
    final anchor = firstVisibleAnchor(_scroll);
    if (anchor == null) return null;
    final itemIndex = anchor.index - widget.leading.length;
    final items = _lastVisibleItems;
    if (itemIndex < 0 || itemIndex >= items.length) return null;
    final id = items[itemIndex].id;
    if (id.isEmpty) return null;
    return (id: id, offset: anchor.offset);
  }

  /// 新列表铺好后，把 [capturePrependAnchor] 记下的微博滚回刷新前的视口位置。
  Future<void> restorePrependAnchor(({String id, double offset})? anchor) async {
    if (anchor == null || !mounted) return;
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final itemIndex = _lastVisibleItems.indexWhere(
      (status) => status.id == anchor.id,
    );
    if (itemIndex < 0) return;
    await restoreScrollTo(
      _scroll,
      widget.leading.length + itemIndex,
      anchor.offset,
    );
  }

  /// 点赞：先改本地卡片，失败再撤回。列表页没有独立状态，乐观更新最顺手。
  Future<void> _toggleLike(Status status) =>
      toggleStatusLike(context, widget.controller, status);

  /// 转发：弹输入框，成功后把卡片上的转发数 +1。
  Future<void> _repost(Status status) =>
      repostStatus(context, widget.controller, status);

  void _openComments(Status status) =>
      (widget.onOpenComments ?? widget.onOpenStatus)?.call(status);

  void _longPressImage(List<Pic> pics, int index) =>
      showImageActions(context, pics: pics, index: index);

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
  }

  @override
  void didUpdateWidget(covariant StatusList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onChanged);
      widget.controller.addListener(_onChanged);
    }
  }

  @override
  void dispose() {
    _pressDelay?.cancel();
    _highlightedStatusId.dispose();
    widget.controller.removeListener(_onChanged);
    _ownedScroll?.dispose();
    super.dispose();
  }

  void _cancelPressHighlight() {
    _pressDelay?.cancel();
    _pressDelay = null;
    _pressPointer = null;
    _pressOrigin = null;
    _pressCandidateId = null;
    if (_highlightedStatusId.value == null) return;
    _highlightedStatusId.value = null;
  }

  void _onPressDown(Status status, PointerDownEvent event) {
    if (_pressPointer != null) return;
    _pressPointer = event.pointer;
    _pressOrigin = event.position;
    _pressCandidateId = status.id;
    _pressDelay?.cancel();
    _pressDelay = Timer(const Duration(milliseconds: 120), () {
      _pressDelay = null;
      if (!mounted ||
          _pressPointer != event.pointer ||
          _pressCandidateId != status.id) {
        return;
      }
      _highlightedStatusId.value = status.id;
    });
  }

  void _onPressMove(PointerMoveEvent event) {
    if (event.pointer != _pressPointer || _keepPressForActions) return;
    final origin = _pressOrigin;
    if (origin != null && (event.position - origin).distance > 10) {
      _cancelPressHighlight();
    }
  }

  void _onPressUp(PointerUpEvent event) {
    if (event.pointer != _pressPointer) return;
    _pressDelay?.cancel();
    _pressDelay = null;
    _pressPointer = null;
    _pressOrigin = null;
    _pressCandidateId = null;
    if (_keepPressForActions) return;
    if (_highlightedStatusId.value != null) {
      _highlightedStatusId.value = null;
    }
  }

  void _onPressCancel(PointerCancelEvent event) {
    if (event.pointer != _pressPointer) return;
    _pressDelay?.cancel();
    _pressDelay = null;
    _pressPointer = null;
    _pressOrigin = null;
    _pressCandidateId = null;
    if (_keepPressForActions) return;
    if (_highlightedStatusId.value != null) {
      _highlightedStatusId.value = null;
    }
  }

  /// 动作面板打开期间保持高亮，回调的 Future 结束后才收起。
  Future<void> _openStatusActions(Status status) async {
    final callback = widget.onLongPressStatus;
    if (callback == null) return;
    _pressDelay?.cancel();
    _pressDelay = null;
    _keepPressForActions = true;
    if (mounted) _highlightedStatusId.value = status.id;
    try {
      await Future<void>.sync(() => callback(status));
    } finally {
      _keepPressForActions = false;
      _pressPointer = null;
      _pressOrigin = null;
      _pressCandidateId = null;
      if (mounted && _highlightedStatusId.value == status.id) {
        _highlightedStatusId.value = null;
      }
    }
  }

  void _onChanged() {
    _controllerRev++;
    if (mounted) setState(() {});
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    if (notification is ScrollUpdateNotification) {
      final pixels = notification.metrics.pixels;
      final delta = pixels - _lastPixels;
      _lastPixels = pixels;
      if (delta.abs() > 0.5) {
        widget.onScroll?.call(delta, pixels <= 8);
      }
    } else if (notification is ScrollEndNotification) {
      widget.onScroll?.call(0, notification.metrics.pixels <= 8);
    }
    final controller = widget.controller;
    if (notification.metrics.extentAfter < 600 &&
        !controller.loading &&
        !controller.refreshing &&
        !controller.loadingMore &&
        !controller.loadingGap &&
        !controller.atEnd) {
      _scheduleLoadMore(controller);
    }
    return false;
  }

  /// 滚动通知有时是在布局里派发的（列表刚变长就起了一次轮），那期间
  /// 控制器一 notify 就是「帧内调度重建」，所以把续页推到帧末。
  void _scheduleLoadMore(FeedController controller) {
    if (_loadMoreQueued) return;
    _loadMoreQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadMoreQueued = false;
      if (mounted) controller.loadMore();
    });
  }

  Future<void> _handleLoadGap(FeedController controller) async {
    await controller.loadGap();
    if (!mounted) return;
    if (controller.error != null) {
      showHoboToast(
        context,
        '补齐失败：${controller.error}',
        level: BannerLevel.error,
      );
      return;
    }
    widget.onAfterLoadGap?.call();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final hasHeader = widget.headerSliver != null;
    BlockMatcher matcher = BlockMatcher.empty;
    BlockList? blockList;
    if (widget.applyBlockFilter) {
      try {
        blockList = context.watch<BlockList>();
        matcher = blockList.matcher;
      } on Object {
        blockList = null;
        matcher = BlockMatcher.empty;
      }
    }
    final List<Status> visibleItems;
    final Set<String>? visibleIds;
    final Map<String, BlockEvalResult> evalMap;
    if (!matcher.isActive) {
      visibleItems = controller.items;
      visibleIds = null;
      evalMap = const {};
    } else if (identical(_cachedController, controller) &&
        identical(_cachedMatcher, matcher) &&
        _cachedRev == _controllerRev) {
      visibleItems = _cachedVisibleItems;
      visibleIds = _cachedVisibleIds;
      evalMap = _cachedEvalMap;
    } else {
      final filtered = <Status>[];
      final nextVisibleIds = <String>{};
      final nextEvalMap = <String, BlockEvalResult>{};
      for (final status in controller.items) {
        final eval = matcher.evaluateStatus(status);
        if (eval.shouldHide) {
          if (eval.ruleId != null && blockList != null) {
            blockList.recordHit(eval.ruleId!, status.id);
          }
          continue;
        }
        if (eval.ruleId != null && blockList != null) {
          blockList.recordHit(eval.ruleId!, status.id);
        }
        if (status.id.isNotEmpty) {
          nextVisibleIds.add(status.id);
          if (eval.action != null) {
            nextEvalMap[status.id] = eval;
          }
        }
        filtered.add(status);
      }
      _cachedController = controller;
      _cachedMatcher = matcher;
      _cachedRev = _controllerRev;
      _cachedVisibleItems = filtered;
      _cachedVisibleIds = nextVisibleIds;
      _cachedEvalMap = nextEvalMap;
      visibleItems = filtered;
      visibleIds = nextVisibleIds;
      evalMap = nextEvalMap;
    }
    _lastVisibleItems = visibleItems;
    // 屏蔽规则藏掉锚点微博时，把分割条 / 断档补齐按钮向后顺延到下一条可见微博，避免提示消失。
    final anchors = (
      gapBeforeId: visibleIds == null
          ? controller.gapBeforeId
          : _resolveVisibleAnchorId(
              controller.items,
              visibleIds,
              controller.gapBeforeId,
            ),
      newDividerBeforeId: visibleIds == null
          ? controller.newItemsDividerBeforeId
          : _resolveVisibleAnchorId(
              controller.items,
              visibleIds,
              controller.newItemsDividerBeforeId,
            ),
      lastReadBeforeId: visibleIds == null
          ? widget.lastReadBeforeId
          : _resolveVisibleAnchorId(
              controller.items,
              visibleIds,
              widget.lastReadBeforeId,
            ),
    );
    if (controller.loading && controller.items.isEmpty && !hasHeader) {
      return const HoboLoading(label: '正在加载…');
    }
    // 平板双栏：右栏正在显示哪一条。手机上没有 [DetailPaneScope]，恒为 null。
    final selection = DetailPaneScope.maybeOf(context)?.selection;
    final listSettings = context.select<
      Settings,
      ({StatusStyleData style, bool monetColors})
    >(
      (s) => (
        style: StatusStyleData.fromSettings(s),
        monetColors: s.statusColorsMonetActive,
      ),
    );
    final styleData = listSettings.style;
    final flat = styleData.flatStatusStyle;
    final monetColors = listSettings.monetColors;
    // 所有微博列表共用同一个左右边距设置；调用方只决定上下留白。
    final side = statusSideOf(context);
    final padding =
        (widget.padding ??
                EdgeInsets.fromLTRB(
                  side,
                  pageTopInset(context),
                  side,
                  (widget.dockInset ? pageBottomInset(context) : 24),
                ))
            .copyWith(left: side, right: side);
    final content = StatusStyleScope(
      data: styleData,
      child: HoboRefresh(
        onRefresh: widget.onRefresh ?? controller.refresh,
        refreshing: controller.refreshing && controller.items.isNotEmpty,
        // 指示器别落在浮动顶栏底下：列表自己的留白不够时按顶栏高度兜底。
        topInset:
            widget.refreshInset ??
            (padding.top < pageTopInset(context)
                ? pageTopInset(context)
                : padding.top),
        child: hasHeader
            ? _buildWithHeader(
                controller,
                visibleItems,
                padding,
                selection,
                matcher,
                evalMap,
                anchors,
                flat,
                side,
              )
            : visibleItems.isEmpty
            ? _EmptyScrollable(padding: padding, child: _empty(controller))
            : _buildList(
                controller,
                visibleItems,
                padding,
                selection,
                matcher,
                evalMap,
                anchors,
                flat,
                side,
              ),
      ),
    );
    // 卡片与扁平两种展示风格共用同一层 Monet 底色：卡片模式此前只有中性
    // 页面底，切到卡片后就看不出壁纸取色；扁平模式则靠它承接主题色。
    // 设置里关掉「微博底色跟随 Monet」后恢复中性页面底，不再额外铺层。
    final base = SurfaceLevel.page.colorOf(
      context.colorScheme,
      m3: context.isM3,
    );
    final surface = monetColors
        ? statusSurface(context.colorScheme, isM3: context.isM3)
        : base;
    // 纯黑 / 单色主题与背景图半透明模式不额外铺层，避免多实一层盖住底图。
    if (surface == base) return content;
    return ColoredBox(
      color: surface,
      child: content,
    );
  }

  Widget _empty(FeedController controller) {
    return HoboEmpty(
      title: controller.error ?? widget.emptyTitle,
      message: controller.error == null ? widget.emptyMessage : '下拉或点刷新再试一次',
      action: widget.emptyAction,
    );
  }

  /// 折叠头是 pinned sliver，头部之外的内容全走 sliver，空态也要能下拉。
  Widget _buildWithHeader(
    FeedController controller,
    List<Status> visibleItems,
    EdgeInsets padding,
    Object? selection,
    BlockMatcher matcher,
    Map<String, BlockEvalResult> evalMap,
    ({
      String? gapBeforeId,
      String? newDividerBeforeId,
      String? lastReadBeforeId,
    })
    anchors,
    bool flat,
    double side,
  ) {
    final header = widget.headerSliver!;
    final sliver = controller.loading && controller.items.isEmpty
        ? const SliverFillRemaining(
            hasScrollBody: false,
            child: HoboLoading(label: '正在加载…'),
          )
        : visibleItems.isEmpty
        ? SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(padding: padding, child: _empty(controller)),
          )
        : SliverPadding(
            padding: padding,
            sliver: SliverList.builder(
              addAutomaticKeepAlives: false,
              itemCount: widget.leading.length + visibleItems.length + 1,
              itemBuilder: (context, index) => _itemAt(
                controller,
                visibleItems,
                index,
                selection,
                matcher,
                evalMap,
                anchors,
                flat,
                side,
              ),
            ),
          );
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: CustomScrollView(
        controller: _scroll,
        scrollCacheExtent: const ScrollCacheExtent.pixels(600),
        physics: const AlwaysScrollableScrollPhysics(
          parent: ClampingScrollPhysics(),
        ),
        slivers: [header, sliver],
      ),
    );
  }

  /// 下标 → 列表项：先是 [StatusList.leading]，再是微博，最后是底部状态。
  Widget _itemAt(
    FeedController controller,
    List<Status> visibleItems,
    int index,
    Object? selection,
    BlockMatcher matcher,
    Map<String, BlockEvalResult> evalMap,
    ({
      String? gapBeforeId,
      String? newDividerBeforeId,
      String? lastReadBeforeId,
    })
    anchors,
    bool flat,
    double side,
  ) {
    final leadingCount = widget.leading.length;
    if (index < leadingCount) return widget.leading[index];
    final itemIndex = index - leadingCount;
    if (itemIndex >= visibleItems.length) {
      return HoboListFooter(
        loading: controller.loadingMore,
        atEnd: controller.atEnd,
      );
    }
    final status = visibleItems[itemIndex];
    final showGap =
        anchors.gapBeforeId != null && anchors.gapBeforeId == status.id;
    final showNewDivider =
        anchors.newDividerBeforeId != null &&
        anchors.newDividerBeforeId == status.id;
    final showLastRead =
        !showNewDivider &&
        anchors.lastReadBeforeId != null &&
        anchors.lastReadBeforeId == status.id;
    final quotedBlocked =
        status.retweeted != null && matcher.shouldBlockQuoted(status.retweeted!);
    // 下一条前面会插「新增 X 条」/「上次刷到这里」横线提示时，本条底部的
    // 细分隔线就重复了，交给提示行去分隔。
    final nextStatus = itemIndex + 1 < visibleItems.length
        ? visibleItems[itemIndex + 1]
        : null;
    final nextHasDivider =
        nextStatus != null &&
        (anchors.newDividerBeforeId == nextStatus.id ||
            anchors.lastReadBeforeId == nextStatus.id ||
            anchors.gapBeforeId == nextStatus.id);
    final eval = evalMap[status.id];
    final isCollapsed =
        (eval?.shouldCollapse ?? false) &&
        !_expandedCollapsedIds.contains(status.id);
    final isHighlighted = eval?.shouldHighlight ?? false;
    final item = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showGap)
            GapLoadDivider(
              loading: controller.loadingGap,
              onTap: () => _handleLoadGap(controller),
            ),
          if (showNewDivider)
            NewContentDivider(
              newCount: controller.lastNewCount,
              hasGap: showGap,
              onTap: controller.clearNewItemsDivider,
            )
          else if (showLastRead)
            const LastReadDivider(),
          if (isCollapsed)
            HoboCard(
              padding: flat
                  ? const EdgeInsets.symmetric(vertical: 10)
                  : const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              fill: flat ? const Color(0x00000000) : null,
              border: flat ? BorderSide.none : null,
              pressScale: flat ? 1 : hoboCardPressScale,
              onPressed: () =>
                  setState(() => _expandedCollapsedIds.add(status.id)),
              child: Text(
                '已折叠（${eval?.reason ?? '命中过滤规则'}）· 点按临时展开',
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: context.colorScheme.onSurfaceVariant),
              ),
            )
          else
            StatusCard(
              status: status,
              showFlatDivider: !nextHasDivider,
              selected: selection != null && selection == status.id,
              highlighted: isHighlighted,
              quotedBlocked: quotedBlocked,
              hiddenSuperTopicId: widget.hiddenSuperTopicId,
              onOpen: () => widget.onOpenStatus?.call(status),
              onOpenQuoted: quotedBlocked ? null : widget.onOpenStatus,
              onOpenArticle:
                  widget.onOpenArticle ??
                  (article) => openArticle(context, article),
              onUser: widget.onOpenUser,
              onImage: widget.onOpenImage,
              onLongPressImage: _longPressImage,
              onVideo: widget.onOpenVideo,
              onLink: widget.onLink,
              onLike: () => _toggleLike(status),
              onRepost: () => _repost(status),
              onComment: () => _openComments(status),
              onEditHistory: widget.onEditHistory == null
                  ? null
                  : () => widget.onEditHistory!(status),
              onQuotedEditHistory: widget.onEditHistory,
              onLongPress: widget.onLongPressStatus == null
                  ? null
                  : () => _openStatusActions(status),
            ),
        ],
    );
    if (flat) {
      // 扁平列表的长按高亮：Stack 结构恒定（不随按下切换 Padding ↔ Stack），
      // 避免亮起时重建整棵子树、把正在识别长按的手势识别器销毁。
      // 高亮层用 Stack 的负边距出血到屏幕边缘，宽度跟随正文左右边距设置。
      final key = ValueKey(status.id.isEmpty ? 'i$itemIndex' : status.id);
      final bleed = side;
      final line = context.colorScheme.primary.withValues(alpha: 0.55);
      final motion = context.disableAnimations
          ? Duration.zero
          : const Duration(milliseconds: 120);
      final highlightBox = DecoratedBox(
        decoration: BoxDecoration(
          color: context.colorScheme.primary.withValues(alpha: 0.18),
          border: Border(
            top: BorderSide(color: line, width: 1),
            bottom: BorderSide(color: line, width: 1),
          ),
        ),
      );
      return Listener(
        key: key,
        behavior: HitTestBehavior.translucent,
        onPointerDown: (event) => _onPressDown(status, event),
        onPointerMove: _onPressMove,
        onPointerUp: _onPressUp,
        onPointerCancel: _onPressCancel,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: -bleed,
              right: -bleed,
              // 相邻条目之间留 2dp；上一条的细分隔线在当前条目上方 2dp，
              // 当前条目的细分隔线在上方 2dp，高亮要正好夹在两条线之间。
              top: -2,
              bottom: 2,
              child: IgnorePointer(
                child: ValueListenableBuilder<String?>(
                  valueListenable: _highlightedStatusId,
                  child: highlightBox,
                  builder: (context, highlightedId, child) => AnimatedOpacity(
                    key: ValueKey('flat-press-${status.id}'),
                    opacity: highlightedId == status.id ? 1 : 0,
                    duration: motion,
                    curve: Curves.easeOutCubic,
                    child: child,
                  ),
                ),
              ),
            ),
            Padding(
              // 扁平风格的细分隔线画在条目内部的操作栏下方，这里只补一点线后留白。
              padding: const EdgeInsets.only(bottom: 2),
              child: item,
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      // 按 id 复用 State：刷新后按位置复用会把按压态、图片、动画串到别的微博上。
      key: ValueKey(status.id.isEmpty ? 'i$itemIndex' : status.id),
      child: item,
    );
  }

  Widget _buildList(
    FeedController controller,
    List<Status> visibleItems,
    EdgeInsets padding,
    Object? selection,
    BlockMatcher matcher,
    Map<String, BlockEvalResult> evalMap,
    ({
      String? gapBeforeId,
      String? newDividerBeforeId,
      String? lastReadBeforeId,
    })
    anchors,
    bool flat,
    double side,
  ) {
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: ListView.builder(
        controller: _scroll,
        addAutomaticKeepAlives: false,
        scrollCacheExtent: const ScrollCacheExtent.pixels(600),
        padding: padding,
        // 内容不满一屏时也要能下拉，否则空列表刷不了。
        physics: const AlwaysScrollableScrollPhysics(
          parent: ClampingScrollPhysics(),
        ),
        itemCount: widget.leading.length + visibleItems.length + 1,
        itemBuilder: (context, index) => _itemAt(
          controller,
          visibleItems,
          index,
          selection,
          matcher,
          evalMap,
          anchors,
          flat,
          side,
        ),
      ),
    );
  }
}

/// 下拉刷新保留旧内容后的新旧合并算法（供 [FeedController] 与单测共用）。
///
/// - 新鲜条目中未在旧列表出现的放在最前面；
/// - [knownOldItems] 是「上次已知最新一条」之后补拉到的旧内容：它们排在
///   新微博之后、旧列表之前，只用于恢复连续内容，不计入 `newCount`；
/// - 旧列表全部保留，并用新鲜数据同步同一条微博的互动计数/点赞态；
/// - 返回 `hasOverlap` 标识新旧列表是否已衔接（排除置顶帖，同时兼顾旧首条被删时的时间边界判断）；
/// - 若存在新增条目，返回第一条旧内容的有效 id 作为「以下是上次看到的内容」分割锚点。
({List<Status> items, String? dividerBeforeId, int newCount, bool hasOverlap})
mergeRefreshedStatuses(
  List<Status> oldItems,
  List<Status> freshItems, {
  List<Status> knownOldItems = const [],
}) {
  if (oldItems.isEmpty) {
    return (
      items: freshItems,
      dividerBeforeId: null,
      newCount: 0,
      hasOverlap: true,
    );
  }
  if (freshItems.isEmpty && knownOldItems.isEmpty) {
    return (
      items: oldItems,
      dividerBeforeId: null,
      newCount: 0,
      hasOverlap: true,
    );
  }
  final freshById = <String, Status>{
    for (final s in [...freshItems, ...knownOldItems])
      if (s.id.isNotEmpty) s.id: s,
  };
  final oldIds = <String>{
    for (final s in oldItems)
      if (s.id.isNotEmpty) s.id,
  };
  final oldNonTopIds = _nonTopIdsOf(oldItems);
  final oldHeadTime = _firstNonTopTimeOf(oldItems);
  final knownIds = <String>{
    for (final s in knownOldItems)
      if (s.id.isNotEmpty) s.id,
  };
  final hasOverlap =
      knownOldItems.isNotEmpty ||
      _pageOverlapsOld(freshItems, oldNonTopIds, oldHeadTime);
  final newHead = <Status>[
    for (final s in freshItems)
      if (s.id.isEmpty || (!oldIds.contains(s.id) && !knownIds.contains(s.id)))
        s,
  ];
  final knownPrefix = <Status>[];
  final knownPrefixIds = <String>{...oldIds};
  for (final s in knownOldItems) {
    if (s.id.isEmpty || knownPrefixIds.add(s.id)) knownPrefix.add(s);
  }
  final refreshedOld = <Status>[for (final s in oldItems) freshById[s.id] ?? s];
  if (newHead.isEmpty && knownPrefix.isEmpty) {
    return (
      items: refreshedOld,
      dividerBeforeId: null,
      newCount: 0,
      hasOverlap: true,
    );
  }
  final anchorId =
      _firstNonEmptyIdStatus(knownPrefix)?.id ??
      _firstNonEmptyIdStatus(refreshedOld)?.id ??
      '';
  return (
    items: [...newHead, ...knownPrefix, ...refreshedOld],
    dividerBeforeId: newHead.isEmpty || anchorId.isEmpty ? null : anchorId,
    newCount: newHead.length,
    hasOverlap: hasOverlap,
  );
}

/// 抽取非置顶条目的 ID 集合用于断档重叠判定；若整段都是置顶则退回全部 ID。
Set<String> _nonTopIdsOf(Iterable<Status> list) {
  final nonTop = <String>{};
  final all = <String>{};
  for (final s in list) {
    if (s.id.isEmpty) continue;
    all.add(s.id);
    if (!s.isTop) nonTop.add(s.id);
  }
  return nonTop.isNotEmpty ? nonTop : all;
}

/// 返回列表中首条非置顶微博的发布时间戳（毫秒）。
int? _firstNonTopTimeOf(Iterable<Status> list) {
  for (final s in list) {
    if (s.isTop) continue;
    final t = weiboTimeMillis(s.createdAt);
    if (t != null) return t;
  }
  return null;
}

/// 返回一页中最早的非置顶微博发布时间戳（毫秒）。
int? _oldestNonTopTimeOf(Iterable<Status> list) {
  int? oldest;
  for (final s in list) {
    if (s.isTop) continue;
    final t = weiboTimeMillis(s.createdAt);
    if (t != null && (oldest == null || t < oldest)) {
      oldest = t;
    }
  }
  return oldest;
}

/// 新拉的一页最老的非置顶微博已严格早于旧列表首条时间，说明时间线已衔接（旧首条可能已被删）。
bool _crossedTimeBoundary(List<Status> pageItems, int? oldHeadTime) {
  if (oldHeadTime == null) return false;
  final oldest = _oldestNonTopTimeOf(pageItems);
  return oldest != null && oldest < oldHeadTime;
}

/// 判断一页新鲜数据是否已经与旧列表衔接（排除置顶帖的假重叠，并兼顾时间边界）。
bool _pageOverlapsOld(
  List<Status> pageItems,
  Set<String> oldNonTopIds,
  int? oldHeadTime,
) {
  if (pageItems.any(
    (s) => !s.isTop && s.id.isNotEmpty && oldNonTopIds.contains(s.id),
  )) {
    return true;
  }
  return _crossedTimeBoundary(pageItems, oldHeadTime);
}

/// 返回列表中第一条带非空 ID 的微博（用于新旧交界处的分割 / 补齐锚点）。
Status? _firstNonEmptyIdStatus(List<Status> list) {
  for (final s in list) {
    if (s.id.isNotEmpty) return s;
  }
  return list.isEmpty ? null : list.first;
}

/// 屏蔽规则隐藏了目标锚点时，在原始列表里向后顺延到第一条仍可见的微博 ID。
String? _resolveVisibleAnchorId(
  List<Status> allItems,
  Set<String> visibleIds,
  String? targetId,
) {
  if (targetId == null || targetId.isEmpty) return null;
  if (visibleIds.contains(targetId)) return targetId;
  final start = allItems.indexWhere((s) => s.id == targetId);
  if (start < 0) return null;
  for (var i = start + 1; i < allItems.length; i++) {
    final id = allItems[i].id;
    if (id.isNotEmpty && visibleIds.contains(id)) return id;
  }
  return null;
}

/// 当刷新与旧内容之间跨度较大、仍有未加载的中间微博时显示的补齐按钮。
class GapLoadDivider extends StatelessWidget {
  const GapLoadDivider({super.key, this.loading = false, this.onTap});

  final bool loading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return GestureDetector(
      onTap: loading ? null : onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        margin: const EdgeInsets.only(top: 2, bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: ShapeDecoration(
          color: scheme.primaryContainer.withValues(alpha: 0.45),
          shape: AppShape.all(context.corner(AppCorner.md)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (loading) ...[
              ActivityIndicator(size: 14, color: scheme.primary),
              const SizedBox(width: 8),
            ],
            Text(
              loading ? '正在补齐中间未读的微博…' : '中间还有未加载的微博，点击继续补齐',
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(
                    fontSize: 12.5,
                    color: scheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 「以下是上次看到的内容」分隔条：下拉刷新保留旧内容时插在新旧交界处。
class NewContentDivider extends StatelessWidget {
  const NewContentDivider({
    super.key,
    this.newCount = 0,
    this.hasGap = false,
    this.onTap,
  });

  final int newCount;
  final bool hasGap;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final line = scheme.primary.withValues(alpha: 0.35);
    final label = hasGap
        ? '已拉取 $newCount 条新微博 · 以下是上次看到的内容'
        : (newCount > 0 ? '新增 $newCount 条 · 以下是上次看到的内容' : '以下是上次看到的内容');
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.only(top: 2, bottom: 10),
        child: Row(
          children: [
            Expanded(child: Container(height: 1, color: line)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Text(
                label,
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(
                      fontSize: 12,
                      color: scheme.primary,
                      fontWeight: FontWeight.w500,
                    ),
              ),
            ),
            Expanded(child: Container(height: 1, color: line)),
          ],
        ),
      ),
    );
  }
}

/// 「上次刷到这里」分隔条：贴在恢复位置那条微博的上面。
class LastReadDivider extends StatelessWidget {
  const LastReadDivider({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final line = scheme.outlineVariant.withValues(alpha: 0.55);
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 10),
      child: Row(
        children: [
          Expanded(child: Container(height: 1, color: line)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              '上次刷到这里',
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ),
          Expanded(child: Container(height: 1, color: line)),
        ],
      ),
    );
  }
}

/// 空态 / 错误态也要能下拉：套一层撑满一屏的滚动容器。
class _EmptyScrollable extends StatelessWidget {
  const _EmptyScrollable({required this.padding, required this.child});

  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: ClampingScrollPhysics(),
        ),
        padding: padding,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: (constraints.maxHeight - padding.vertical).clamp(
              0.0,
              double.infinity,
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}
