import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/block_rules.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';
import '../widgets/refresh.dart';

/// 热搜榜：发现页标题那枚胶囊点开的完整榜单。
///
/// 和发现页同一套接口（[Repo.hot]），区别只在「给全量」：发现页为了首屏不
/// 太长只取前 30 条，这里把接口返回的整榜都列出来；分类胶囊跟设置里勾的一致。
/// 点某一条把标题回传给发现页，由它接着走搜索（和点发现页的榜单条目同一个行为）。
class HotSearchPage extends StatefulWidget {
  const HotSearchPage({super.key, this.initialBoard = HotBoard.realtime});

  /// 打开时停在哪个榜（发现页把当前选中的那个传进来）。
  final HotBoard initialBoard;

  @override
  State<HotSearchPage> createState() => _HotSearchPageState();
}

class _HotSearchPageState extends State<HotSearchPage> {
  late HotBoard _board = widget.initialBoard;
  List<HotItem> _items = const [];
  bool _loading = true;
  String? _error;

  /// 连续切榜时只认最后一次请求的结果。
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_load());
    });
  }

  Future<void> _load() async {
    final seq = ++_seq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = await context.read<Repo>().hot(board: _board);
      if (!mounted || seq != _seq) return;
      setState(() {
        _items = items;
        _loading = false;
      });
    } on Object catch (e) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  void _pick(HotItem item) {
    if (item.title.isEmpty) return;
    Navigator.of(context).pop(item.title);
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    BlockMatcher matcher = BlockMatcher.empty;
    try {
      matcher = context.watch<BlockList>().matcher;
    } on Object {
      matcher = BlockMatcher.empty;
    }
    final visibleItems = matcher.isActive
        ? [
            for (final item in _items)
              if (!matcher.shouldBlockHotItem(item)) item,
          ]
        : _items;
    final boards = [
      for (final board in HotBoard.values)
        if (settings.hotBoards.contains(board)) board,
    ];
    return HoboPage(
      title: '热搜榜',
      leading: const HoboBackButton(),
      actions: [
        IconButton(
          onPressed: _loading ? null : () => unawaited(_load()),
          tooltip: '刷新热搜',
          icon: const GlyphIcon(HoboGlyphs.refresh, size: 18),
        ),
      ],
      bottom: boards.isEmpty
          ? null
          : PreferredSize(
              preferredSize: const Size.fromHeight(48),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: SizedBox(
                  height: 40,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: boards.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      final board = boards[index];
                      void onPick() {
                        if (board == _board) return;
                        // 换榜先清空：旧榜的条目停在新胶囊下面会被当成「这榜就这些」。
                        setState(() {
                          _board = board;
                          _items = const [];
                        });
                        unawaited(_load());
                      }

                      if (context.isM3) {
                        return FilterChip(
                          label: board.label,
                          selected: board == _board,
                          onSelected: (_) => onPick(),
                        );
                      }
                      return Chip(
                        label: board.label,
                        selected: board == _board,
                        onPressed: onPick,
                      );
                    },
                  ),
                ),
              ),
            ),
      body: Builder(
        builder: (bodyContext) => _buildBody(bodyContext, visibleItems),
      ),
    );
  }

  Widget _buildBody(BuildContext context, List<HotItem> items) {
    if (_loading && _items.isEmpty) {
      return const AppBarClearance(child: HoboLoading(label: '正在拉热搜…'));
    }
    final error = _error;
    if (error != null && _items.isEmpty) {
      return AppBarClearance(
        child: HoboEmpty(
          title: '热搜加载失败',
          message: error,
          icon: HoboGlyphs.trending,
          action: TextButton(
            onPressed: () => unawaited(_load()),
            child: const Text('重试'),
          ),
        ),
      );
    }
    if (items.isEmpty) {
      return AppBarClearance(
        child: HoboEmpty(
          title: _items.isEmpty ? '这一榜还没有内容' : '热搜条目已被屏蔽规则隐藏',
          message: '过一会儿下拉刷新试试',
          icon: HoboGlyphs.trending,
        ),
      );
    }
    final topInset = pageTopInset(context);
    return HoboRefresh(
      onRefresh: _load,
      topInset: topInset,
      child: ListView(
        padding: EdgeInsets.fromLTRB(0, topInset, 0, pageBottomInset(context)),
        physics: const AlwaysScrollableScrollPhysics(
          parent: ClampingScrollPhysics(),
        ),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: HoboCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  for (var i = 0; i < items.length; i++)
                    HotRankRow(
                      item: items[i],
                      showDivider: i != items.length - 1,
                      onPressed: () => _pick(items[i]),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Center(
            child: Text(
              '共 ${items.length} 条 · ${_board.label} · 下拉刷新',
              style: AppTextStyle.caption2.of(context).copyWith(
                color: context.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

/// 榜单的一行：名次 + 标题 + 角标（热 / 新 / 沸 / 爆）。
///
/// 发现页的热搜页直接复用这一行渲染完整榜单，保证两处榜单条目一致。
class HotRankRow extends StatelessWidget {
  const HotRankRow({
    super.key,
    required this.item,
    required this.showDivider,
    required this.onPressed,
  });

  final HotItem item;
  final bool showDivider;
  final VoidCallback onPressed;

  /// 「沸 / 爆 / 热」用强调红，「新」用主色，其余（荐、商…）保持中性。
  static Color _badgeColor(String label, ColorScheme scheme) {
    if (label.contains('新')) return scheme.primary;
    if (label.contains('爆') ||
        label.contains('沸') ||
        label.contains('热') ||
        label.contains('荐')) {
      return scheme.error;
    }
    return scheme.onSurfaceVariant;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final top = item.rank > 0 && item.rank <= 3;
    final badge = item.label.isEmpty ? null : _badgeColor(item.label, scheme);
    return Column(
      children: [
        PressSurface(
          fill: const Color(0x00000000),
          shape: AppShape.none,
          padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
          onPressed: onPressed,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 26,
                child: Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Text(
                    '${item.rank}',
                    textAlign: TextAlign.center,
                    style: AppTextStyle.body.of(context).copyWith(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: top
                          ? scheme.error
                          : scheme.onSurfaceVariant.withValues(alpha: 0.8),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.body.of(context).copyWith(
                    fontSize: 15,
                    height: 1.3,
                    fontWeight: top ? FontWeight.w600 : FontWeight.w500,
                    color: scheme.onSurface,
                  ),
                ),
              ),
              if (badge != null) ...[
                const SizedBox(width: 8),
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: ShapeDecoration(
                      color: badge.withValues(alpha: 0.12),
                      shape: AppShape.full,
                    ),
                    child: Text(
                      item.label,
                      style: AppTextStyle.caption2.of(context).copyWith(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: badge,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (showDivider)
          Padding(
            padding: const EdgeInsets.only(left: 48, right: 12),
            child: SizedBox(
              height: 0.5,
              child: ColoredBox(
                color: scheme.outlineVariant.withValues(alpha: 0.45),
              ),
            ),
          ),
      ],
    );
  }
}
