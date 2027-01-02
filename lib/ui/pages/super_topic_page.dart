import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/store.dart';
import '../../data/super_topic.dart';
import '../routes.dart';
import '../widgets/capsule.dart';
import '../widgets/common.dart';
import '../widgets/feed_list.dart';
import '../widgets/glyphs.dart';
import '../widgets/pager.dart';
import '../widgets/remote_image.dart';
import '../widgets/super_topic_checkin_button.dart';

/// 超话：资料头 + 栏目胶囊 + 微博流。栏目跟着胶囊一起横滑切换。
class SuperTopicScreen extends StatefulWidget {
  const SuperTopicScreen({super.key, required this.containerId});

  final String containerId;

  @override
  State<SuperTopicScreen> createState() => _SuperTopicScreenState();
}

class _SuperTopicScreenState extends State<SuperTopicScreen>
    with TickerProviderStateMixin {
  SuperTopicInfo? _info;
  List<SuperTopicTab> _tabs = const [];
  bool _loading = true;
  bool _checkingIn = false;
  bool _following = false;
  bool _followBusy = false;
  String? _error;

  /// 每个栏目一条流：切回来时已加载的内容和滚动位置都还在。
  final Map<String, FeedController> _feeds = {};
  final Set<String> _mounted = {};
  int _index = 0;

  /// 胶囊与各栏目页共用的一条弹簧。
  late final HoboPagerController _pager = HoboPagerController(vsync: this);

  SuperTopicTab? get _current =>
      _index >= 0 && _index < _tabs.length ? _tabs[_index] : null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _pager.dispose();
    for (final feed in _feeds.values) {
      feed.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final repo = context.read<Repo>();
    if (!repo.hasSession()) {
      setState(() {
        _loading = false;
        _error = '超话需要登录后查看';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await repo.superTopic(widget.containerId);
      if (!mounted) return;
      context.read<Store>().addRecentSuperTopic(
        SuperTopicSummary(
          containerId: page.info.containerId,
          title: page.info.title,
          avatar: page.info.avatar,
          desc1: page.info.description,
          desc2: [
            if (page.info.readCount.isNotEmpty) '阅读 ${page.info.readCount}',
            if (page.info.postCount.isNotEmpty) '帖子 ${page.info.postCount}',
            if (page.info.fanCount.isNotEmpty) '粉丝 ${page.info.fanCount}',
          ].join(' · '),
        ),
      );
      var tabs = page.tabs;
      if (tabs.isEmpty) {
        tabs = defaultSuperTopicTabs(widget.containerId);
      }
      final feed = tabs.firstWhere(
        (tab) => tab.kind == SuperTopicTabKind.feed,
        orElse: () => tabs.first,
      );
      setState(() {
        _info = page.info;
        _following = page.info.following;
        _tabs = tabs;
        _loading = false;
      });
      _pager
        ..setCount(tabs.length)
        ..jumpToPage(0);
      _index = 0;
      _select(tabs.indexOf(feed));
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  FeedController _feedFor(SuperTopicTab tab) {
    return _feeds.putIfAbsent(tab.containerId, () {
      final controller = FeedController(
        (cursor, {required force}) async {
          final page = await context.read<Repo>().superTopicTab(
            widget.containerId,
            tab.containerId,
            cursor: cursor,
          );
          return FeedPage(page.items, page.nextCursor);
        },
      );
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (mounted) await controller.ensureLoaded();
      });
      return controller;
    });
  }

  void _select(int index) {
    if (index < 0 || index >= _tabs.length) return;
    final tab = _tabs[index];
    setState(() {
      _index = index;
      _mounted.add(tab.containerId);
    });
  }

  /// 横滑经过哪一栏就先挂上哪一栏，松手落格时内容已经在了。
  void _mount(int index) {
    if (index < 0 || index >= _tabs.length) return;
    final tab = _tabs[index];
    if (_mounted.contains(tab.containerId)) return;
    setState(() => _mounted.add(tab.containerId));
  }

  void _refreshCurrent() {
    final tab = _current;
    if (tab == null) {
      _load();
      return;
    }
    _feedFor(tab).refresh();
    unawaited(_refreshInfoSilently());
  }

  Future<void> _refreshInfoSilently() async {
    try {
      final page = await context.read<Repo>().superTopic(widget.containerId);
      if (!mounted) return;
      setState(() {
        _info = page.info;
        _following = page.info.following;
      });
    } on Object {
      // 头部信息静默刷新失败不影响当前浏览。
    }
  }

  Future<void> _checkIn() async {
    final info = _info;
    if (info == null || _checkingIn) return;
    final repo = context.read<Repo>();
    if (!repo.hasSession()) {
      showHoboToast(context, '请先登录后再签到', level: BannerLevel.warning);
      return;
    }
    setState(() => _checkingIn = true);
    try {
      final result = await repo.checkInSuperTopic(info.containerId);
      if (!mounted) return;
      setState(() {
        _checkingIn = false;
        _info = (_info ?? info).copyWith(checkedIn: true);
      });
      showHoboToast(
        context,
        result.message,
        level: result.alreadyCheckedIn
            ? BannerLevel.info
            : BannerLevel.success,
      );
      unawaited(_refreshInfoSilently());
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _checkingIn = false);
      showHoboToast(
        context,
        e.toString().trim().isEmpty ? '签到失败' : e.toString(),
        level: BannerLevel.error,
      );
    }
  }

  Future<void> _toggleFollow() async {
    final info = _info;
    if (info == null || _followBusy) return;
    final repo = context.read<Repo>();
    if (!repo.hasSession()) {
      showHoboToast(context, '请先登录后再关注超话', level: BannerLevel.warning);
      return;
    }
    final target = !_following;
    if (!target) {
      final ok = await showHoboConfirm(
        context,
        title: '取消关注超话',
        message: '不再关注「${info.title}」？',
        confirmText: '取消关注',
        destructive: true,
      );
      if (ok != true || !mounted) return;
    }
    setState(() => _followBusy = true);
    try {
      await repo.setSuperTopicFollow(info.containerId, follow: target);
      if (!mounted) return;
      setState(() {
        _followBusy = false;
        _following = target;
        _info = (_info ?? info).copyWith(following: target);
      });
      showHoboToast(context, target ? '已关注超话' : '已取消关注超话');
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _followBusy = false);
      showHoboToast(context, e.toString(), level: BannerLevel.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    // 监听全局当日签到版本号：在列表页或本页签完后立即同步按钮态。
    context.select<Repo, int>((r) => r.superTopicCheckInVersion);
    final info = _info;
    final tabs = _tabs;
    final titleText = info?.title.isNotEmpty == true ? info!.title : '超话';
    final isM3 = context.isM3;
    final showPrismTabBar =
        !isM3 && !(_loading && tabs.isEmpty) && !(_error != null && tabs.isEmpty);
    final body = _loading && tabs.isEmpty
        ? const HoboLoading(label: '正在加载超话…')
        : _error != null && tabs.isEmpty
        ? HoboEmpty(
            title: _error!,
            message: '登录后可以查看超话内容',
            action: TextButton(
              onPressed: () => openLogin(context),
              child: const Text('去登录'),
            ),
          )
        : isM3
        ? Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: tabs.isNotEmpty
                    ? SizedBox(
                        height: 36,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: tabs.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 8),
                          itemBuilder: (context, i) {
                            final selected = i == _index;
                            return FilterChip(
                              label: tabs[i].label,
                              selected: selected,
                              onSelected: (_) => _select(i),
                            );
                          },
                        ),
                      )
                    : const SizedBox(height: 40),
              ),
              Expanded(
                child: HoboPager(
                  controller: _pager,
                  index: _index,
                  onIndexChanged: _select,
                  onNeedsPage: _mount,
                  children: [
                    for (var i = 0; i < tabs.length; i++)
                      _mounted.contains(tabs[i].containerId)
                          ? Builder(
                              builder: (bodyContext) =>
                                  _pageFor(bodyContext, tabs[i], isM3: true),
                            )
                          : const SizedBox.shrink(),
                  ],
                ),
              ),
            ],
          )
        : HoboPager(
            controller: _pager,
            index: _index,
            onIndexChanged: _select,
            onNeedsPage: _mount,
            children: [
              for (var i = 0; i < tabs.length; i++)
                _mounted.contains(tabs[i].containerId)
                    ? Builder(
                        builder: (bodyContext) =>
                            _pageFor(bodyContext, tabs[i], isM3: false),
                      )
                    : const SizedBox.shrink(),
            ],
          );

    if (isM3) {
      return PrismScaffold(
        bar: const _SuperTopicZeroAppBar(),
        body: NestedScrollView(
          headerSliverBuilder: (_, _) => [
            M3CollapsingAppBarSliver(
              title: titleText,
              leading: const HoboBackButton(),
              size: M3AppBarSize.medium,
              actions: [
                if (info != null)
                  IconButton(
                    onPressed: () => openSuperTopicSearch(
                      context,
                      containerId: widget.containerId,
                      title: info.title,
                    ),
                    tooltip: '超话内搜索',
                    icon: const GlyphIcon(Glyphs.search, size: 20),
                  ),
                IconButton(
                  onPressed: _refreshCurrent,
                  tooltip: '刷新',
                  icon: const GlyphIcon(HoboGlyphs.refresh, size: 20),
                ),
              ],
            ),
          ],
          body: body,
        ),
      );
    }

    return HoboPage(
      title: titleText,
      leading: const HoboBackButton(),
      actions: [
        if (info != null)
          IconButton(
            onPressed: () => openSuperTopicSearch(
              context,
              containerId: widget.containerId,
              title: info.title,
            ),
            tooltip: '超话内搜索',
            icon: const GlyphIcon(Glyphs.search, size: 20),
          ),
        IconButton(
          onPressed: _refreshCurrent,
          tooltip: '刷新',
          icon: const GlyphIcon(HoboGlyphs.refresh, size: 20),
        ),
      ],
      bottom: showPrismTabBar && tabs.isNotEmpty
          ? PreferredSize(
              preferredSize: const Size.fromHeight(48),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Center(
                  child: HoboCapsule<int>(
                    segments: [
                      for (var i = 0; i < tabs.length; i++) (i, tabs[i].label),
                    ],
                    value: _index,
                    onChanged: _select,
                    pageController: _pager,
                    height: 40,
                    scrollable: tabs.length > 4,
                  ),
                ),
              ),
            )
          : null,
      body: body,
    );
  }

  Widget _pageFor(
    BuildContext context,
    SuperTopicTab tab, {
    required bool isM3,
  }) {
    final info = _info;
    final repo = context.read<Repo>();
    final checkedIn =
        info != null &&
        (info.checkedIn || repo.isSuperTopicCheckedInToday(info.containerId));
    final topInset = isM3 ? 4.0 : pageTopInset(context);
    return StatusList(
      controller: _feedFor(tab),
      hiddenSuperTopicId: widget.containerId,
      padding: EdgeInsets.fromLTRB(16, topInset, 16, pageBottomInset(context)),
      refreshInset: topInset,
      leading: info == null
          ? const []
          : [
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _Header(
                  info: info,
                  checkedIn: checkedIn,
                  checkingIn: _checkingIn,
                  onCheckIn: _checkIn,
                  following: _following,
                  followBusy: _followBusy,
                  onToggleFollow: _toggleFollow,
                ),
              ),
            ],
      emptyTitle: '这个栏目还没有内容',
      emptyMessage: '下拉刷新试试',
      onOpenStatus: (status) => openStatus(context, status),
      onOpenUser: (user) => openUser(context, user),
      onOpenImage: (pics, index) =>
          openImages(context, pics: pics, index: index),
      onOpenVideo: (videos, index) => openVideos(context, videos, index: index),
      onLink: (url) => handleLink(context, url),
      onEditHistory: (status) => openStatusEditHistory(context, status),
      onLongPressStatus: (status) => showStatusActions(context, status),
    );
  }
}

class _SuperTopicZeroAppBar extends StatelessWidget
    implements PreferredSizeWidget {
  const _SuperTopicZeroAppBar();

  @override
  Size get preferredSize => Size.zero;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class _Header extends StatelessWidget {
  const _Header({
    required this.info,
    required this.checkedIn,
    required this.checkingIn,
    required this.onCheckIn,
    required this.following,
    required this.followBusy,
    required this.onToggleFollow,
  });

  final SuperTopicInfo info;
  final bool checkedIn;
  final bool checkingIn;
  final VoidCallback onCheckIn;
  final bool following;
  final bool followBusy;
  final VoidCallback onToggleFollow;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final counts = [
      if (info.readCount.isNotEmpty) '阅读 ${info.readCount}',
      if (info.postCount.isNotEmpty) '帖子 ${info.postCount}',
      if (info.fanCount.isNotEmpty) '粉丝 ${info.fanCount}',
    ].join(' · ');
    final fanMeta = [
      if (info.levelText.isNotEmpty) info.levelText,
      if (info.checkInText.isNotEmpty) info.checkInText,
    ].join(' · ');

    return HoboCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Avatar(url: info.avatar, size: 54),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Text(
                        '#${info.title}#',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.headline.of(context).copyWith(
                          fontSize: 17,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _SuperTopicFollowButton(
                      following: following,
                      loading: followBusy,
                      onPressed: onToggleFollow,
                    ),
                    const SizedBox(width: 6),
                    SuperTopicCheckInButton(
                      checkedIn: checkedIn,
                      loading: checkingIn,
                      onPressed: onCheckIn,
                    ),
                  ],
                ),
                if (info.description.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    info.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.footnote.of(context).copyWith(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
                if (counts.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    counts,
                    style: AppTextStyle.caption1.of(context).copyWith(
                      fontSize: 11,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
                if (fanMeta.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    fanMeta,
                    style: AppTextStyle.caption1.of(context).copyWith(
                      fontSize: 11,
                      color: scheme.primary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 超话详情页头部的关注 / 已关注胶囊：点已关注即取消关注（先确认）。
class _SuperTopicFollowButton extends StatelessWidget {
  const _SuperTopicFollowButton({
    required this.following,
    required this.loading,
    required this.onPressed,
  });

  final bool following;
  final bool loading;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final label = loading ? '处理中' : (following ? '已关注' : '关注');
    return Semantics(
      button: true,
      label: following ? '已关注超话，点按取消关注' : '关注超话',
      child: PressSurface(
        key: const ValueKey('super-topic-follow'),
        fill: following
            ? scheme.surfaceContainerHighest
            : scheme.primaryContainer,
        foreground: following
            ? scheme.onSurfaceVariant
            : scheme.onPrimaryContainer,
        shape: styleShape(context, AppCorner.full, isFull: true),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        onPressed: loading ? null : onPressed,
        child: Text(
          label,
          style: AppTextStyle.footnote
              .of(context, emphasized: true)
              .copyWith(fontSize: 13),
        ),
      ),
    );
  }
}
