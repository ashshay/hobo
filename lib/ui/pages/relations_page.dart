import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/followed_search.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/store.dart';
import '../routes.dart';
import '../widgets/common.dart';
import '../widgets/user_list.dart';

/// 关注 / 粉丝 / 共同关注列表：支持页内搜索与（本人关注列表的）本地关注变动对比提醒。
class RelationsPage extends StatefulWidget {
  const RelationsPage({
    super.key,
    required this.uid,
    required this.name,
    required this.kind,
    this.commonOnly = false,
  });

  final String uid;
  final String name;
  final RelationKind kind;
  final bool commonOnly;

  @override
  State<RelationsPage> createState() => _RelationsPageState();
}

class _RelationsPageState extends State<RelationsPage> {
  final TextEditingController _search = TextEditingController();
  String _query = '';
  FollowSnapshotDiff? _diff;
  bool _checkingDiff = false;

  late final UserListController _controller = UserListController(
    (page, {required force}) {
      final repo = context.read<Repo>();
      if (widget.commonOnly) {
        return repo.commonFollows(widget.uid, page: page, force: force);
      }
      return repo.relations(
        widget.uid,
        widget.kind,
        page: page,
        force: force,
      );
    },
  );

  bool get _isOwnFollowing {
    final repo = context.read<Repo>();
    return !widget.commonOnly &&
        widget.kind == RelationKind.following &&
        repo.hasSession() &&
        widget.uid.isNotEmpty &&
        widget.uid == repo.session?.uid;
  }

  @override
  void initState() {
    super.initState();
    _search.addListener(() {
      final next = _search.text.trim();
      if (next != _query) setState(() => _query = next);
    });
    _controller.addListener(_onListChanged);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _controller.ensureLoaded(),
    );
  }

  void _onListChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller.removeListener(_onListChanged);
    _controller.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _checkFollowDiff() async {
    if (_checkingDiff || !_isOwnFollowing) return;
    setState(() => _checkingDiff = true);
    try {
      final repo = context.read<Repo>();
      final store = context.read<Store>();
      final current = <User>[];
      final seen = <String>{};
      for (var page = 1; page <= 15; page++) {
        final batch = await repo.relations(
          widget.uid,
          RelationKind.following,
          page: page,
          force: true,
        );
        if (batch.isEmpty) break;
        var added = 0;
        for (final u in batch) {
          if (u.id.isNotEmpty && seen.add(u.id)) {
            current.add(u);
            added++;
          }
        }
        if (added == 0 || batch.length < 15) break;
      }
      if (!mounted) return;
      final previous = store.followSnapshot(widget.uid);
      final diff = diffFollowSnapshots(previous, current);
      store.saveFollowSnapshot(widget.uid, current);
      setState(() {
        _diff = previous.isEmpty ? null : diff;
      });
      if (previous.isEmpty) {
        showHoboToast(context, '已建立关注快照（共 ${current.length} 人），下次检查将提示变动');
      } else if (!diff.hasChanges) {
        showHoboToast(context, '关注列表无变动（共 ${current.length} 人）');
      } else {
        await _showDiffSheet(diff);
      }
    } on Object catch (e) {
      if (mounted) {
        showHoboToast(context, '检查失败：$e', level: BannerLevel.error);
      }
    } finally {
      if (mounted) setState(() => _checkingDiff = false);
    }
  }

  Future<void> _showDiffSheet(FollowSnapshotDiff diff) async {
    await showSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '关注列表变动（${diff.previousCount} → ${diff.currentCount}）',
                style: AppTextStyle.title3.of(ctx).copyWith(
                  fontWeight: FontWeight.w700,
                  color: ctx.colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 12),
              if (diff.added.isNotEmpty) ...[
                Text(
                  '新增关注（${diff.added.length}）',
                  style: AppTextStyle.subheadline.of(ctx).copyWith(
                    fontWeight: FontWeight.w600,
                    color: ctx.colorScheme.primary,
                  ),
                ),
                const SizedBox(height: 6),
                for (final u in diff.added.take(10))
                  HoboRow(
                    title: u.name,
                    subtitle: 'UID ${u.id}',
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      openUser(context, u);
                    },
                  ),
              ],
              if (diff.removed.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  '不再在关注列表中（${diff.removed.length}，可能取关或销号）',
                  style: AppTextStyle.subheadline.of(ctx).copyWith(
                    fontWeight: FontWeight.w600,
                    color: ctx.colorScheme.error,
                  ),
                ),
                const SizedBox(height: 6),
                for (final u in diff.removed.take(10))
                  HoboRow(
                    title: u.name,
                    subtitle: 'UID ${u.id}',
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      openUser(context, u);
                    },
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.commonOnly
        ? '共同关注'
        : (widget.kind == RelationKind.following ? '关注' : '粉丝');
    final lower = _query.toLowerCase();
    final filtered = lower.isEmpty
        ? _controller.items
        : [
            for (final u in _controller.items)
              if (u.name.toLowerCase().contains(lower) ||
                  u.remark.toLowerCase().contains(lower) ||
                  u.id.contains(lower) ||
                  u.description.toLowerCase().contains(lower))
                u,
          ];
    final isOwn = _isOwnFollowing;
    final diffBanner = isOwn && _diff != null && _diff!.hasChanges
        ? Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: HoboCard(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              onPressed: () => unawaited(_showDiffSheet(_diff!)),
              child: Text(
                '关注变动：新增 ${_diff!.added.length} · 减少 ${_diff!.removed.length}（点击查看）',
                style: AppTextStyle.caption1.of(context).copyWith(
                  color: context.colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          )
        : null;

    return HoboPage(
      title: widget.commonOnly ? '共同关注' : '${widget.name}的$title',
      leading: const HoboBackButton(),
      actions: [
        if (isOwn)
          HoboBarAction(
            label: _checkingDiff ? '检查中…' : '查变动',
            onPressed: _checkingDiff ? null : () => unawaited(_checkFollowDiff()),
          ),
        HoboBarAction(
          label: '刷新',
          onPressed: _controller.refresh,
        ),
      ],
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(52),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: SearchField(
            controller: _search,
            hintText: '搜索昵称、备注或简介',
            onChanged: (_) {},
            onSubmitted: () {},
          ),
        ),
      ),
      body: lower.isNotEmpty
          ? filtered.isEmpty
              ? HoboEmpty(
                  title: '未在已加载列表中找到「$_query」',
                  message: _controller.atEnd
                      ? '可尝试在发现页全局搜索用户'
                      : '往下滚动加载更多后再搜',
                )
              : Builder(
                  builder: (context) => ListView.separated(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      pageTopInset(context),
                      16,
                      pageBottomInset(context),
                    ),
                    itemCount: filtered.length + (diffBanner == null ? 0 : 1),
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      if (diffBanner != null && index == 0) return diffBanner;
                      final user = filtered[index - (diffBanner == null ? 0 : 1)];
                      return UserTile(
                        user: user,
                        onTap: () => openUser(context, user),
                      );
                    },
                  ),
                )
          : UserListView(
              controller: _controller,
              leading: [?diffBanner],
              onOpen: (user) => openUser(context, user),
              emptyTitle: '还没有$title',
            ),
    );
  }
}
