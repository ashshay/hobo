import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../../data/store.dart';
import '../../data/update.dart';
import '../routes.dart';
import '../widgets/app_icon.dart';
import '../widgets/capsule.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';
import '../widgets/image_actions.dart';
import '../widgets/refresh.dart';
import '../widgets/remote_image.dart';
import '../widgets/status_card.dart';

/// 收藏夹：登录态下读微博收藏夹（网页版 / 官方客户端收藏过的都在），
/// 纯本地模式退回本机那份星标。
class FavoritesPage extends StatefulWidget {
  const FavoritesPage({super.key});

  @override
  State<FavoritesPage> createState() => _FavoritesPageState();
}

enum _LibraryMediaFilter {
  all('全部'),
  pics('图文'),
  video('视频'),
  original('原创');

  const _LibraryMediaFilter(this.label);

  final String label;
}

class _FavoritesPageState extends State<FavoritesPage> {
  final TextEditingController _search = TextEditingController();
  bool _searching = false;
  String _query = '';
  _LibraryMediaFilter _filter = _LibraryMediaFilter.all;

  /// 光标还在就说明后面还有一页，列表末尾给「加载更多」。
  List<Status> _items = const [];
  bool _online = false;
  bool _loading = false;
  String? _cursor;
  String? _error;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<Status> get _visibleItems {
    final q = _query.trim().toLowerCase();
    return [
      for (final s in _items)
        if (_matchesFilter(s) &&
            (q.isEmpty ||
                s.plainText.toLowerCase().contains(q) ||
                (s.user?.name.toLowerCase().contains(q) ?? false) ||
                (s.retweeted?.plainText.toLowerCase().contains(q) ?? false)))
          s,
    ];
  }

  bool _matchesFilter(Status s) => switch (_filter) {
    _LibraryMediaFilter.all => true,
    _LibraryMediaFilter.pics =>
      s.pics.isNotEmpty || s.retweeted?.pics.isNotEmpty == true,
    _LibraryMediaFilter.video =>
      s.videos.isNotEmpty || s.retweeted?.videos.isNotEmpty == true,
    _LibraryMediaFilter.original => s.retweeted == null,
  };

  /// 翻页停下来的原因：true = 服务端把同一页又回了一遍（深页被截断），
  /// false = 真的没有更旧的收藏了。两者的提示不能混着说。
  bool _repeated = false;

  /// 一路下来解析不出来的条目数：收藏的原微博被删、被设成仅粉丝可见时，
  /// 服务端还是算它一条，但拿不到 id 也就上不了屏。
  int _skipped = 0;

  /// [ _error ] 是刷新第一页失败（此时底下那份是本机镜像）还是翻某一页失败
  /// （此时底下那份是已经拉到的在线收藏）。两种说法不能混。
  bool _refreshFailed = false;

  @override
  void initState() {
    super.initState();
    _loadLocal();
    unawaited(_refresh());
  }

  /// 本机星标先铺一屏，联网那条回来了再换掉；纯本地模式到这里就结束。
  void _loadLocal() {
    setState(() => _items = context.read<Store>().favorites());
  }

  Future<void> _refresh() async {
    final repo = context.read<Repo>();
    final online = repo.session?.loggedIn == true;
    if (!online) {
      setState(() {
        _online = false;
        _error = null;
        _loading = false;
      });
      _loadLocal();
      return;
    }
    setState(() {
      _online = true;
      _loading = _items.isEmpty;
      _error = null;
    });
    try {
      final page = await repo.onlineFavorites(force: true);
      if (!mounted) return;
      setState(() {
        _items = page.items;
        _cursor = page.nextCursor;
        _repeated = page.repeated;
        _skipped = page.skipped;
        _refreshFailed = false;
        _loading = false;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
        _refreshFailed = true;
      });
    }
  }

  Future<void> _loadMore() async {
    final cursor = _cursor;
    if (cursor == null || cursor.isEmpty || _loading) return;
    setState(() => _loading = true);
    try {
      final page = await context.read<Repo>().onlineFavorites(
        cursor: cursor,
        known: {for (final status in _items) status.id},
      );
      if (!mounted) return;
      final seen = {for (final status in _items) status.id};
      setState(() {
        _items = [
          ..._items,
          ...page.items.where((status) => seen.add(status.id)),
        ];
        _cursor = page.nextCursor;
        _repeated = page.repeated;
        _skipped += page.skipped;
        _error = null;
        _refreshFailed = false;
        _loading = false;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
        _refreshFailed = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return HoboPage(
      title: _searching ? '' : '收藏',
      titleWidget: _searching
          ? SearchField(
              controller: _search,
              autofocus: true,
              hintText: '搜索收藏的正文或博主',
              onChanged: (v) => setState(() => _query = v),
              onSubmitted: () => setState(() => _query = _search.text),
            )
          : null,
      leading: const HoboBackButton(),
      actions: _searching
          ? [
              TextButton(
                onPressed: () {
                  _search.clear();
                  setState(() {
                    _searching = false;
                    _query = '';
                  });
                },
                child: const Text('取消'),
              ),
            ]
          : [
              if (_items.isNotEmpty)
                IconButton(
                  tooltip: '导出离线归档',
                  onPressed: () => openBatchArchive(
                    context,
                    title: '导出收藏归档',
                    statuses: _visibleItems,
                  ),
                  icon: const GlyphIcon(HoboGlyphs.download, size: 19),
                ),
              if (_items.isNotEmpty)
                IconButton(
                  tooltip: '搜索收藏',
                  onPressed: () => setState(() => _searching = true),
                  icon: const GlyphIcon(Glyphs.search, size: 19),
                ),
              if (_online)
                HoboBarAction(
                  label: '刷新',
                  onPressed: () => unawaited(_refresh()),
                ),
            ],
      bottom: _items.isEmpty
          ? null
          : PreferredSize(
              preferredSize: const Size.fromHeight(48),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: HoboCapsule<_LibraryMediaFilter>(
                  value: _filter,
                  onChanged: (v) => setState(() => _filter = v),
                  segments: [
                    for (final f in _LibraryMediaFilter.values) (f, f.label),
                  ],
                ),
              ),
            ),
      body: Builder(builder: _buildBody),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_items.isEmpty) {
      if (_loading) return const HoboLoading(label: '正在读微博收藏…');
      return HoboEmpty(
        title: _error == null ? '还没有收藏' : '收藏没拉到',
        message: _error == null
            ? (_online ? '在微博里收藏的会出现在这里' : '在微博卡片的操作栏里点收藏')
            : '$_error\n下拉或点右上角「刷新」重试',
        icon: HoboGlyphs.star,
      );
    }
    final visible = _visibleItems;
    final topInset = pageTopInset(context);
    final side = statusSideOf(context);
    final hasError = _error != null;
    return HoboRefresh(
      onRefresh: _refresh,
      topInset: topInset,
      child: visible.isEmpty
          ? ListView(
              physics: const AlwaysScrollableScrollPhysics(
                parent: ClampingScrollPhysics(),
              ),
              padding: EdgeInsets.fromLTRB(
                side,
                topInset,
                side,
                pageBottomInset(context),
              ),
              children: [
                if (hasError) ...[
                  _noticeStrip(context),
                  const SizedBox(height: 12),
                ],
                const HoboEmpty(
                  title: '没有匹配的收藏',
                  message: '换个关键词或筛选类型试试',
                  icon: HoboGlyphs.star,
                ),
              ],
            )
          : ListView.separated(
              padding: EdgeInsets.fromLTRB(
                side,
                topInset,
                side,
                pageBottomInset(context),
              ),
              itemCount: visible.length + 1 + (hasError ? 1 : 0),
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                if (hasError && index == 0) return _noticeStrip(context);
                final itemIndex = index - (hasError ? 1 : 0);
                if (itemIndex >= visible.length) return _footer(context);
                final status = visible[itemIndex];
                return StatusCard(
                  status: status,
                  onOpen: () => openStatus(context, status),
                  onOpenQuoted: (quoted) => openStatus(context, quoted),
                  onUser: (user) => openUser(context, user),
                  onLink: (url) => handleLink(context, url),
                  onImage: (pics, i) =>
                      openImages(context, pics: pics, index: i),
                  onLongPressImage: (pics, i) =>
                      showImageActions(context, pics: pics, index: i),
                  onVideo: (videos, index) =>
                      openVideos(context, videos, index: index),
                  onEditHistory: () => openStatusEditHistory(context, status),
                  onQuotedEditHistory: (quoted) =>
                      openStatusEditHistory(context, quoted),
                  onLongPress: () => _remove(status),
                  onFavorite: () => _remove(status),
                );
              },
            ),
    );
  }

  /// 顶部提示条：刷新失败时不能再悄悄退回本机列表——之前正是这样，
  /// 用户看到的是「同步成功但只有最近这些」，实际是这一页根本没拉回来。
  Widget _noticeStrip(BuildContext context) {
    final scheme = context.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: ShapeDecoration(
          color: scheme.errorContainer.withValues(alpha: 0.55),
          shape: AppShape.md,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GlyphIcon(HoboGlyphs.info, size: 15, color: scheme.onErrorContainer),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _refreshFailed
                    ? '底下列表是本机已存的那份，微博收藏夹没拉到：$_error'
                    : '这一页没拉回来：$_error（已拉到的还在下面，点「加载更多」重试）',
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: scheme.onErrorContainer),
              ),
            ),
          ],
        ),
      );
  }

  /// 列表末尾：还有下一页就给「加载更多」，到底了就说清是哪种到底。
  Widget _footer(BuildContext context) {
    if (_cursor != null) {
      return Center(
        child: HoboBarAction(
          label: _loading ? '加载中…' : '加载更多',
          onPressed: _loading ? null : () => unawaited(_loadMore()),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Text(
        _endText(),
        textAlign: TextAlign.center,
        style: AppTextStyle.caption1
            .of(context)
            .copyWith(color: context.colorScheme.onSurfaceVariant),
      ),
    );
  }

  String _endText() {
    final total = _items.length;
    if (!_online) {
      return total == 0 ? '本机没有收藏' : '本机收藏就到这儿，共 $total 条';
    }
    if (_repeated) {
      return '微博把同一批收藏又回了一遍，后面拉不动了——不是全部读完，'
          '是服务端深页只给到这里';
    }
    if (total == 0) return '没有更多了';
    final skipped = _skipped == 0
        ? ''
        : '；另有 $_skipped 条原微博已不可见（被删 / 仅粉丝可见），没算进来';
    return '已到收藏夹最早一条，共 $total 条$skipped';
  }

  Future<void> _remove(Status status) async {
    final repo = context.read<Repo>();
    final store = context.read<Store>();
    final ok = await showHoboConfirm(
      context,
      title: '取消收藏？',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    String? error;
    // 在线收藏页里取消就得连服务器一起删；不然下次刷新它又回来了。
    if (_online) {
      try {
        await repo.setOnlineFavorite(status.id, favorited: false);
      } on Object catch (e) {
        error = e.toString();
      }
    }
    store.removeFavorite(status.id);
    repo.localFavoriteIds.remove(status.id);
    repo.favoritesVersion++;
    if (!mounted) return;
    setState(() {
      _items = [
        for (final item in _items)
          if (item.id != status.id) item,
      ];
    });
    showHoboToast(
      context,
      error == null ? '已移出收藏' : '本机已移出，微博收藏没删成：$error',
      level: error == null ? BannerLevel.info : BannerLevel.warning,
    );
  }
}

/// 浏览历史：本地记录，最多 100 条。

class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  final TextEditingController _search = TextEditingController();
  bool _searching = false;
  String _query = '';
  _LibraryMediaFilter _filter = _LibraryMediaFilter.all;
  List<HistoryItem> _items = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _load() {
    setState(() => _items = context.read<Store>().history());
  }

  List<HistoryItem> get _visibleItems {
    final q = _query.trim().toLowerCase();
    return [
      for (final item in _items)
        if (_matchesFilter(item) &&
            (q.isEmpty ||
                item.text.toLowerCase().contains(q) ||
                item.user.toLowerCase().contains(q)))
          item,
    ];
  }

  bool _matchesFilter(HistoryItem item) => switch (_filter) {
    _LibraryMediaFilter.all => true,
    _LibraryMediaFilter.pics => item.hasPics,
    _LibraryMediaFilter.video => item.hasVideo,
    _LibraryMediaFilter.original => !item.isRetweet,
  };

  @override
  Widget build(BuildContext context) {
    final visible = _visibleItems;
    return HoboPage(
      title: _searching ? '' : '浏览历史',
      titleWidget: _searching
          ? SearchField(
              controller: _search,
              autofocus: true,
              hintText: '搜索历史正文或博主',
              onChanged: (v) => setState(() => _query = v),
              onSubmitted: () => setState(() => _query = _search.text),
            )
          : null,
      leading: const HoboBackButton(),
      actions: _searching
          ? [
              TextButton(
                onPressed: () {
                  _search.clear();
                  setState(() {
                    _searching = false;
                    _query = '';
                  });
                },
                child: const Text('取消'),
              ),
            ]
          : [
              if (_items.isNotEmpty) ...[
                IconButton(
                  tooltip: '搜索历史',
                  onPressed: () => setState(() => _searching = true),
                  icon: const GlyphIcon(Glyphs.search, size: 19),
                ),
                HoboBarAction(
                  label: '清空',
                  onPressed: () async {
                    final ok = await showHoboConfirm(
                      context,
                      title: '清空浏览历史？',
                      destructive: true,
                    );
                    if (ok == true && context.mounted) {
                      context.read<Store>().clearHistory();
                      _load();
                    }
                  },
                ),
              ],
            ],
      bottom: _items.isEmpty
          ? null
          : PreferredSize(
              preferredSize: const Size.fromHeight(48),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: HoboCapsule<_LibraryMediaFilter>(
                  value: _filter,
                  onChanged: (v) => setState(() => _filter = v),
                  segments: [
                    for (final f in _LibraryMediaFilter.values) (f, f.label),
                  ],
                ),
              ),
            ),
      body: _items.isEmpty
          ? const HoboEmpty(
              title: '还没有浏览记录',
              message: '看过的微博会出现在这里',
              icon: HoboGlyphs.clock,
            )
          : visible.isEmpty
          ? const HoboEmpty(
              title: '没有匹配的历史记录',
              message: '换个关键词或筛选类型试试',
              icon: HoboGlyphs.clock,
            )
          : Builder(
              builder: (context) => ListView.separated(
                padding: EdgeInsets.fromLTRB(
                  16,
                  pageTopInset(context),
                  16,
                  pageBottomInset(context),
                ),
                itemCount: visible.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                            final item = visible[index];
                            return HoboCard(
                              onPressed: () =>
                                  openStatusById(context, item.id, item.mid),
                              onLongPress: () {
                                context.read<Store>().removeHistory(item.id);
                                _load();
                              },
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          item.user.isEmpty ? '微博' : item.user,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: AppTextStyle.subheadline
                                              .of(context)
                                              .copyWith(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w600,
                                                color: context
                                                    .colorScheme
                                                    .onSurface,
                                              ),
                                        ),
                                      ),
                                      if (item.hasPics)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            left: 6,
                                          ),
                                          child: Text(
                                            '图',
                                            style: AppTextStyle.caption2
                                                .of(context)
                                                .copyWith(
                                                  color: context
                                                      .colorScheme
                                                      .primary,
                                                ),
                                          ),
                                        ),
                                      if (item.hasVideo)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            left: 6,
                                          ),
                                          child: Text(
                                            '视频',
                                            style: AppTextStyle.caption2
                                                .of(context)
                                                .copyWith(
                                                  color: context
                                                      .colorScheme
                                                      .primary,
                                                ),
                                          ),
                                        ),
                                      if (item.time > 0) ...[
                                        const SizedBox(width: 8),
                                        Text(
                                          formatWeiboTime('${item.time}'),
                                          style: AppTextStyle.caption1
                                              .of(context)
                                              .copyWith(
                                                fontSize: 11,
                                                color: context
                                                    .colorScheme
                                                    .onSurfaceVariant,
                                              ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    item.text,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyle.footnote
                                        .of(context)
                                        .copyWith(
                                          fontSize: 12.5,
                                          color: context
                                              .colorScheme
                                              .onSurfaceVariant,
                                        ),
                                  ),
                                ],
                              ),
                            );
                          },
              ),
            ),
    );
  }
}

/// 草稿箱。统一收纳发微博、评论、回复、转发与私信草稿，支持分类筛选、点按续写与单删/清空。

class DraftsPage extends StatefulWidget {
  const DraftsPage({super.key});

  @override
  State<DraftsPage> createState() => _DraftsPageState();
}

enum _DraftFilter {
  all('全部'),
  compose('微博'),
  commentReply('评论·回复'),
  repost('转发'),
  chat('私信');

  const _DraftFilter(this.label);

  final String label;
}

class _DraftsPageState extends State<DraftsPage> {
  List<Draft> _items = const [];
  _DraftFilter _filter = _DraftFilter.all;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    setState(() => _items = context.read<Store>().drafts());
  }

  List<Draft> get _visibleItems => [
    for (final d in _items)
      if (switch (_filter) {
        _DraftFilter.all => true,
        _DraftFilter.compose => d.kind == DraftKind.compose,
        _DraftFilter.commentReply =>
          d.kind == DraftKind.comment || d.kind == DraftKind.reply,
        _DraftFilter.repost => d.kind == DraftKind.repost,
        _DraftFilter.chat => d.kind == DraftKind.chat,
      })
        d,
  ];

  Future<void> _resume(Draft draft) async {
    switch (draft.kind) {
      case DraftKind.compose:
        await openCompose(
          context,
          initialText: draft.text,
          initialImages: draft.images,
          draftTime: draft.time,
        );
      case DraftKind.chat:
        if (draft.targetId.isEmpty && draft.targetGid.isEmpty) return;
        openChat(
          context,
          uid: draft.targetId,
          gid: draft.targetGid,
          name: draft.targetName.isEmpty ? '私信' : draft.targetName,
          avatar: draft.targetAvatar,
          initialDraft: draft.text,
        );
      case DraftKind.comment:
      case DraftKind.reply:
      case DraftKind.repost:
        if (draft.targetId.isEmpty) return;
        openStatusById(
          context,
          draft.targetId,
          draft.targetMid,
          initialDraft: draft,
        );
    }
    if (mounted) _load();
  }

  String _targetLabel(Draft draft) => switch (draft.kind) {
    DraftKind.compose => '发微博草稿',
    DraftKind.comment =>
      draft.targetName.isNotEmpty
          ? '评论 @${draft.targetName}'
          : '评论草稿',
    DraftKind.reply =>
      draft.targetName.isNotEmpty
          ? '回复 @${draft.targetName}'
          : '回复草稿',
    DraftKind.repost =>
      draft.targetName.isNotEmpty
          ? '转发 @${draft.targetName}'
          : '转发草稿',
    DraftKind.chat =>
      draft.targetName.isNotEmpty ? '私信 · ${draft.targetName}' : '私信草稿',
  };

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final visible = _visibleItems;
    return HoboPage(
      title: '草稿箱',
      leading: const HoboBackButton(),
      actions: [
        if (_items.isNotEmpty)
          HoboBarAction(
            label: '清空',
            onPressed: () async {
              final ok = await showHoboConfirm(
                context,
                title: '清空全部草稿？',
                message: '共 ${_items.length} 条草稿将被删除',
                destructive: true,
              );
              if (ok == true && context.mounted) {
                context.read<Store>().clearDrafts();
                _load();
              }
            },
          ),
      ],
      bottom: _items.isEmpty
          ? null
          : PreferredSize(
              preferredSize: const Size.fromHeight(48),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: HoboCapsule<_DraftFilter>(
                  value: _filter,
                  onChanged: (v) => setState(() => _filter = v),
                  segments: [
                    for (final f in _DraftFilter.values) (f, f.label),
                  ],
                ),
              ),
            ),
      body: _items.isEmpty
          ? HoboEmpty(
              title: '还没有草稿',
              message: '发博、评论、回复、转发或私信退出时会自动暂存',
              icon: HoboGlyphs.edit,
              action: TextButton(
                onPressed: () async {
                  await openCompose(context);
                  if (mounted) _load();
                },
                child: const Text('去发微博'),
              ),
            )
          : visible.isEmpty
          ? const HoboEmpty(
              title: '该分类下暂无草稿',
              message: '切换其他分类查看',
              icon: HoboGlyphs.edit,
            )
          : Builder(
              builder: (context) => ListView.separated(
                padding: EdgeInsets.fromLTRB(
                  16,
                  pageTopInset(context),
                  16,
                  pageBottomInset(context),
                ),
                itemCount: visible.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                            final draft = visible[index];
                            final hasText = draft.text.trim().isNotEmpty;
                            final hasImages = draft.images.isNotEmpty;
                            return HoboCard(
                              padding: const EdgeInsets.all(14),
                              onPressed: () => unawaited(_resume(draft)),
                              onLongPress: () async {
                                final ok = await showHoboConfirm(
                                  context,
                                  title: '删除这条草稿？',
                                  destructive: true,
                                );
                                if (ok == true && context.mounted) {
                                  context.read<Store>().removeDraft(draft.time);
                                  _load();
                                }
                              },
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 2,
                                        ),
                                        decoration: ShapeDecoration(
                                          color: scheme.primary.withValues(
                                            alpha: 0.14,
                                          ),
                                          shape: AppShape.full,
                                        ),
                                        child: Text(
                                          draft.kind.label,
                                          style: AppTextStyle.caption2
                                              .of(context)
                                              .copyWith(
                                                color: scheme.primary,
                                                fontWeight: FontWeight.w600,
                                              ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          _targetLabel(draft),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: AppTextStyle.caption1
                                              .of(context)
                                              .copyWith(
                                                color: scheme.onSurfaceVariant,
                                              ),
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: '删除',
                                        onPressed: () {
                                          context.read<Store>().removeDraft(
                                            draft.time,
                                          );
                                          _load();
                                        },
                                        icon: GlyphIcon(
                                          HoboGlyphs.delete,
                                          size: 16,
                                          color: scheme.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (hasText) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      draft.text,
                                      maxLines: 4,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyle.body
                                          .of(context)
                                          .copyWith(
                                            fontSize: 14,
                                            height: 1.4,
                                            color: scheme.onSurface,
                                          ),
                                    ),
                                  ] else if (hasImages) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      '图片草稿（${draft.images.length} 张）',
                                      style: AppTextStyle.body
                                          .of(context)
                                          .copyWith(
                                            fontSize: 14,
                                            color: scheme.onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                  if (draft.targetSnippet.isNotEmpty) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      '原内容：${draft.targetSnippet}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyle.caption2
                                          .of(context)
                                          .copyWith(
                                            color: scheme.onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                  if (hasImages) ...[
                                    const SizedBox(height: 8),
                                    _DraftThumbs(paths: draft.images),
                                  ],
                                  if (draft.time > 0) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      [
                                        formatWeiboTime('${draft.time}'),
                                        if (hasText && hasImages)
                                          '${draft.images.length} 张图片',
                                      ].join(' · '),
                                      style: AppTextStyle.caption1
                                          .of(context)
                                          .copyWith(
                                            fontSize: 11,
                                            color: scheme.onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                ],
                              ),
                            );
                          },
              ),
            ),
    );
  }
}

class _DraftThumbs extends StatelessWidget {
  const _DraftThumbs({required this.paths});

  final List<String> paths;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final shown = paths.take(4).toList();
    final extra = paths.length - shown.length;
    return Row(
      children: [
        for (var i = 0; i < shown.length; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          ClipRSuperellipse(
            borderRadius: BorderRadius.circular(context.corner(AppCorner.sm)),
            child: SizedBox(
              width: 52,
              height: 52,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image.file(
                    File(shown[i]),
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => ColoredBox(
                      color: scheme.surfaceContainerHighest,
                      child: Center(
                        child: GlyphIcon(
                          HoboGlyphs.image,
                          size: 18,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                  if (i == shown.length - 1 && extra > 0)
                    ColoredBox(
                      color: const Color(0x88000000),
                      child: Center(
                        child: Text(
                          '+$extra',
                          style: AppTextStyle.caption1.of(context).copyWith(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: const Color(0xFFFFFFFF),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// 账号管理：切换、添加、移除。

class AccountsPage extends StatefulWidget {
  const AccountsPage({super.key});

  @override
  State<AccountsPage> createState() => _AccountsPageState();
}

class _AccountsPageState extends State<AccountsPage> {
  @override
  Widget build(BuildContext context) {
    final repo = context.watch<Repo>();
    final accounts = repo.store.accounts();
    final current = repo.session?.uid ?? '';
    return HoboPage(
      title: '账号',
      leading: const HoboBackButton(),
      actions: [
        HoboBarAction(
          label: '添加',
          onPressed: () => openLogin(context, addAccount: true),
        ),
      ],
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          pageTopInset(context),
          16,
          pageBottomInset(context),
        ),
        children: [
          if (accounts.isEmpty)
            const HoboEmpty(
              title: '还没有保存的账号',
              message: '登录一次就会记在这里',
              icon: HoboGlyphs.person,
            )
          else
            HoboCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  for (final account in accounts)
                    HoboRow(
                      title: account.name.isEmpty ? account.uid : account.name,
                      subtitle: account.uid == current ? '当前账号' : null,
                      leading: Avatar(url: account.avatar, size: 32),
                      trailing: account.uid == current
                          ? GlyphIcon(
                              HoboGlyphs.check,
                              size: 18,
                              color: context.colorScheme.primary,
                            )
                          : null,
                      onPressed: () async {
                        await repo.switchAccount(account);
                        if (context.mounted) {
                          showHoboToast(context, '已切换账号');
                          Navigator.of(context).maybePop();
                        }
                      },
                    ),
                ],
              ),
            ),
          const SizedBox(height: 16),
          HoboSection(
            title: '本地模式',
            footer: '纯本地模式不写入任何账号 cookie，只领取访客身份用于浏览。',
            children: [
              HoboRow(
                title: '纯本地浏览',
                subtitle: context.watch<Settings>().localMode && !repo.hasSession()
                    ? '已开启（无登录态只读）'
                    : '未开启',
                leading: const GlyphIcon(HoboGlyphs.link, size: 20),
                onPressed: () async {
                  await repo.enterLocalMode();
                  if (context.mounted) showHoboToast(context, '已进入本地模式');
                },
              ),
            ],
          ),
          if (repo.session != null) ...[
            const SizedBox(height: 16),
            HoboCard(
              onPressed: () async {
                final ok = await showHoboConfirm(
                  context,
                  title: '退出登录？',
                  message: '收藏、草稿与浏览历史会保留',
                  destructive: true,
                  confirmText: '退出',
                );
                if (ok != true || !context.mounted) return;
                final settings = context.read<Settings>();
                await repo.logout();
                if (!context.mounted) return;
                settings.applyLocalMode(true);
                await repo.enterLocalMode();
                if (context.mounted) showHoboToast(context, '已退出登录');
              },
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  GlyphIcon(
                    HoboGlyphs.logout,
                    size: 18,
                    color: context.colorScheme.error,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '退出登录',
                    style: AppTextStyle.body
                        .of(context)
                        .copyWith(color: context.colorScheme.error),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 关于页。

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    final isM3 = context.isM3;
    final items = <Widget>[
          const SizedBox(height: 12),
          Center(
            child: Column(
              children: [
                HoboAppIcon(size: 76, shape: settings.iconShape),
                const SizedBox(height: 14),
                Text(
                  'Hobo',
                  style: AppTextStyle.title1.of(context).copyWith(
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                    color: context.colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '版本 ${Updater.versionLabel}',
                  style: AppTextStyle.footnote.of(context).copyWith(
                    fontSize: 12,
                    color: context.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Text(
                    'Hobo 是一个第三方微博客户端。界面采用 MD Glass 设计体系'
                    '（Prism 液态玻璃 × Material 3 Expressive），底层基于 FlClash 的 prism_ui。',
                    textAlign: TextAlign.center,
                    style: AppTextStyle.footnote.of(context).copyWith(
                      fontSize: 13,
                      height: 1.5,
                      color: context.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          HoboSection(
            title: 'MD Glass 2.0',
            children: [
              HoboRow(
                title: '重温 2.0 欢迎页与使用指南',
                subtitle: '双风格实时对比与首次使用效率贴士',
                leading: const GlyphIcon(Glyphs.sparkles, size: 20),
                showChevron: true,
                onPressed: () => openV2Onboarding(context),
              ),
            ],
          ),
          HoboSection(
            title: '信息',
            children: [
              HoboRow(
                title: '开源组件',
                subtitle: 'MD Glass (prism_ui) · dio · provider · video_player',
                leading: const GlyphIcon(SettingsGlyphs.about, size: 20),
                onPressed: () {
                  Clipboard.setData(
                    const ClipboardData(
                      text: 'prism_ui, dio, provider, video_player, webview_flutter',
                    ),
                  );
                  showHoboToast(context, '已复制组件列表');
                },
              ),
              HoboRow(
                title: '项目主页（GitHub Pages）',
                subtitle: Updater.homepage,
                leading: const GlyphIcon(SettingsGlyphs.network, size: 20),
                showChevron: true,
                onPressed: () =>
                    openWeb(context, Updater.homepage, title: 'Hobo 主页'),
              ),
              HoboRow(
                title: '隐私说明',
                subtitle: '登录 Cookie 只存放在本机应用私有目录',
                leading: const GlyphIcon(SettingsGlyphs.about, size: 20),
                onPressed: () => showHoboAlert(
                  context,
                  title: '隐私说明',
                  message:
                      'Hobo 不收集任何账号数据。Cookie、草稿、收藏与浏览历史都保存在本机，'
                      '卸载应用即删除。所有请求直接发往微博接口。',
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Center(
            child: Text(
              'Made with MD Glass',
              style: AppTextStyle.caption1.of(context).copyWith(
                fontSize: 11,
                color: context.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ];

    if (isM3) {
      return PrismScaffold(
        bar: const _AboutZeroAppBar(),
        body: CustomScrollView(
          slivers: [
            const M3CollapsingAppBarSliver(
              title: '关于',
              leading: HoboBackButton(),
              size: M3AppBarSize.large,
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(0, 8, 0, pageBottomInset(context)),
              sliver: SliverList.list(children: items),
            ),
          ],
        ),
      );
    }

    return HoboPage(
      title: '关于',
      leading: const HoboBackButton(),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          0,
          pageTopInset(context),
          0,
          pageBottomInset(context),
        ),
        children: items,
      ),
    );
  }
}

class _AboutZeroAppBar extends StatelessWidget implements PreferredSizeWidget {
  const _AboutZeroAppBar();

  @override
  Size get preferredSize => Size.zero;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
