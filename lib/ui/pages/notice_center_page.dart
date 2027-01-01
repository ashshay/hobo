import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/models.dart';
import '../../data/notice_center.dart';
import '../../data/repo.dart';
import '../routes.dart';
import '../widgets/capsule.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';
import '../widgets/notice_card.dart';
import '../widgets/refresh.dart';

/// 通知中心：评论与赞合成一条时间线，未读按账号记在本地。
///
/// 消息页按类型分四栏浏览，这里给的是「最近发生了什么」的一屏：胶囊筛类型，
/// 点一条进对应微博并记为已读，右上角「全部已读」一次清掉角标。
class NoticeCenterPage extends StatefulWidget {
  const NoticeCenterPage({super.key});

  @override
  State<NoticeCenterPage> createState() => _NoticeCenterPageState();
}

enum _Filter { all, comment, like }

class _NoticeCenterPageState extends State<NoticeCenterPage> {
  _Filter _filter = _Filter.all;

  @override
  void initState() {
    super.initState();
    // 打开就回源一次，但不再弹横幅（用户已经在看通知了）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(context.read<NoticeCenter>().refresh(announce: false));
    });
  }

  @override
  Widget build(BuildContext context) {
    final center = context.watch<NoticeCenter>();
    final items = switch (_filter) {
      _Filter.all => center.items,
      _Filter.comment => [
        for (final item in center.items)
          if (item.kind == NoticeKind.comment) item,
      ],
      _Filter.like => [
        for (final item in center.items)
          if (item.kind == NoticeKind.like) item,
      ],
    };
    return HoboPage(
      title: '通知中心',
      leading: const HoboBackButton(),
      actions: [
        IconButton(
          onPressed: () => unawaited(center.refresh(announce: false)),
          tooltip: '刷新',
          icon: const GlyphIcon(HoboGlyphs.refresh, size: 22),
        ),
        if (center.unreadCount > 0)
          HoboBarAction(label: '全部已读', onPressed: center.markAllSeen),
      ],
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(48),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: HoboCapsule<_Filter>(
                  value: _filter,
                  onChanged: (value) => setState(() => _filter = value),
                  segments: const [
                    (_Filter.all, '全部'),
                    (_Filter.comment, '评论'),
                    (_Filter.like, '赞'),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      body: Builder(
        builder: (bodyContext) => _body(bodyContext, center, items),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    NoticeCenter center,
    List<NoticeItem> items,
  ) {
    final topInset = pageTopInset(context);
    if (items.isEmpty) {
      if (center.loading) return const HoboLoading(label: '正在读通知…');
      final error = center.error;
      final loggedIn = context.read<Repo>().hasSession();
      return HoboRefresh(
        onRefresh: () => center.refresh(announce: false),
        topInset: topInset,
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(
              parent: ClampingScrollPhysics(),
            ),
            padding: EdgeInsets.fromLTRB(16, topInset, 16, 24),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (constraints.maxHeight - topInset - 24).clamp(
                  0.0,
                  double.infinity,
                ),
              ),
              child: HoboEmpty(
                title: error ?? (loggedIn ? _emptyTitle : '登录后才有通知'),
                message: error != null
                    ? '下拉或点右上角「刷新」再试一次'
                    : '别人评论或赞了你的微博，会集中出现在这里',
                icon: HoboGlyphs.messages,
                action: loggedIn
                    ? null
                    : TextButton(
                        onPressed: () => openLogin(context),
                        child: const Text('去登录'),
                      ),
              ),
            ),
          ),
        ),
      );
    }
    return HoboRefresh(
      onRefresh: () => center.refresh(announce: false),
      topInset: topInset,
      child: ListView.separated(
        padding: EdgeInsets.fromLTRB(
          16,
          topInset,
          16,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        itemCount: items.length + 1,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          if (index >= items.length) {
            return Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Center(
                child: Text(
                  _footer(center),
                  style: AppTextStyle.caption1.of(context).copyWith(
                    color: context.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            );
          }
          final item = items[index];
          return _tile(context, center, item);
        },
      ),
    );
  }

  String get _emptyTitle => switch (_filter) {
    _Filter.comment => '还没有收到评论',
    _Filter.like => '还没有收到赞',
    _Filter.all => '还没有通知',
  };

  String _footer(NoticeCenter center) {
    final checkedAt = center.lastCheckedAt;
    if (checkedAt == null) return '下拉刷新';
    return '更新于 ${formatWeiboTimeExact('$checkedAt')} · 下拉刷新';
  }

  Widget _tile(BuildContext context, NoticeCenter center, NoticeItem item) {
    final unread = center.isUnread(item.id);
    final status = item.status;
    return NoticeCard(
      user: item.user,
      action: item.action,
      createdAt: item.createdAt,
      html: item.html,
      status: status,
      unread: unread,
      onOpen: status == null || status.id.isEmpty
          ? () => center.markSeen(item.id)
          : () {
              center.markSeen(item.id);
              openStatus(context, status);
            },
      onUser: (user) => openUser(context, user),
      onLink: (url) => handleLink(context, url),
    );
  }
}
