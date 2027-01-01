import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/block_rules.dart';
import '../../data/custom_images.dart';
import '../../data/font_scale.dart';
import '../../data/models.dart';
import '../../data/notice_center.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../../data/update.dart';
import '../../data/update_downloader.dart';
import '../routes.dart';
import '../settings_index.dart';
import '../widgets/common.dart';
import '../widgets/donation_dialog.dart';
import '../widgets/glyphs.dart';
import '../widgets/remote_image.dart';
import 'community_group_page.dart' show communityGroupName, communityGroupNumber;

/// 设置总入口：顶部账号卡 + 4 组 13 个二级入口 + 中文 / 拼音首字母搜索直达。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final TextEditingController _search = TextEditingController();
  bool _searching = false;
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _closeSearch() {
    _search.clear();
    setState(() {
      _searching = false;
      _query = '';
    });
  }

  List<Widget> _buildSearchResults(BuildContext context, ColorScheme scheme) {
    final hits = searchSettingsIndex(_query);
    if (_query.trim().isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
          child: Text(
            '支持中文、别名或拼音首字母搜索，如「纯黑 / ch」「平板 / pbms」「省流 / sl」「行距 / hj」「备份 / bf」「更新 / gx」。',
            style: AppTextStyle.footnote
                .of(context)
                .copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
      ];
    }
    if (hits.isEmpty) {
      return const [
        Padding(
          padding: EdgeInsets.symmetric(vertical: 42),
          child: HoboEmpty(
            title: '没有匹配的设置项',
            message: '换个关键词或拼音首字母试试',
            icon: SettingsGlyphs.settings,
          ),
        ),
      ];
    }
    return [
      HoboSection(
        title: '匹配结果（${hits.length} 项）',
        children: [
          for (final entry in hits)
            HoboRow(
              title: entry.title,
              subtitle: '${entry.section} · ${entry.subtitle}',
              showChevron: true,
              onPressed: () => entry.onOpen(context),
            ),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    final repo = context.watch<Repo>();
    final center = _maybeNoticeCenter(context);
    final blockList = _maybeBlockList(context);
    final session = repo.session;
    final scheme = context.colorScheme;
    final isM3 = settings.isM3;
    final unread = center?.unreadCount ?? 0;

    final searchActions = _searching
        ? [TextButton(onPressed: _closeSearch, child: const Text('取消'))]
        : [
            IconButton(
              key: const ValueKey('settings-search-button'),
              onPressed: () => setState(() => _searching = true),
              tooltip: '搜索设置',
              icon: const GlyphIcon(Glyphs.search, size: 20),
            ),
          ];

    if (_searching) {
      return HoboPage(
        title: '设置',
        leading: const HoboBackButton(),
        actions: searchActions,
        body: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(16, pageTopInset(context), 16, 8),
              child: SearchField(
                controller: _search,
                autofocus: true,
                hintText: '搜索设置项 / 拼音首字母',
                onChanged: (v) => setState(() => _query = v),
                onSubmitted: () => setState(() => _query = _search.text),
              ),
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  0,
                  4,
                  0,
                  pageBottomInset(context),
                ),
                children: _buildSearchResults(context, scheme),
              ),
            ),
          ],
        ),
      );
    }

    final items = <Widget>[
      _AccountCard(
        session: session,
        accountCount: repo.store.accounts().length,
        onTap: () => openAccounts(context),
        onProfile: session == null
            ? null
            : () => openUserById(context, session.uid),
      ),
      HoboSection(
        title: '外观与布局',
        children: [
          HoboRow(
            title: '主题与外观',
            subtitle: _themeSummary(settings),
            leading: const GlyphIcon(SettingsGlyphs.appearance, size: 20),
            showChevron: true,
            onPressed: () => openUiStyleSettings(context),
          ),
          HoboRow(
            title: '背景与头图',
            subtitle: _backgroundSummary(settings, session?.uid),
            leading: const GlyphIcon(SettingsGlyphs.wallpaper, size: 20),
            showChevron: true,
            onPressed: () => openBackgroundSettings(context),
          ),
          HoboRow(
            title: '字体与排版',
            subtitle: _fontSummary(settings),
            leading: const GlyphIcon(SettingsGlyphs.typography, size: 20),
            showChevron: true,
            onPressed: () => openFontSettings(context),
          ),
          HoboRow(
            title: '布局与导航',
            subtitle: _layoutSummary(settings),
            leading: const GlyphIcon(SettingsGlyphs.layout, size: 20),
            showChevron: true,
            onPressed: () => openSettingsLayout(context),
          ),
        ],
      ),
      HoboSection(
        title: '内容与体验',
        children: [
          HoboRow(
            title: '浏览与显示',
            subtitle: _browseSummary(settings),
            leading: const GlyphIcon(SettingsGlyphs.reading, size: 20),
            showChevron: true,
            onPressed: () => openSettingsBrowse(context),
          ),
          HoboRow(
            title: '评论区样式',
            subtitle: _commentSummary(settings),
            leading: const GlyphIcon(SettingsGlyphs.commentStyle, size: 20),
            showChevron: true,
            onPressed: () => openSettingsComment(context),
          ),
          HoboRow(
            title: '互动与习惯',
            subtitle: _interactionSummary(settings),
            leading: const GlyphIcon(SettingsGlyphs.interaction, size: 20),
            showChevron: true,
            onPressed: () => openSettingsInteraction(context),
          ),
          HoboRow(
            title: '屏蔽与净化',
            subtitle: _blockSummary(settings, blockList),
            leading: const GlyphIcon(SettingsGlyphs.shield, size: 20),
            showChevron: true,
            onPressed: () => openBlockSettings(context),
          ),
        ],
      ),
      HoboSection(
        title: '通知与数据',
        children: [
          HoboRow(
            title: '通知与提醒',
            subtitle: _noticeSummary(center, settings),
            leading: const GlyphIcon(SettingsGlyphs.notification, size: 20),
            trailing: unread > 0
                ? _StatusBadge(label: '$unread', color: scheme.error)
                : null,
            showChevron: true,
            onPressed: () => openSettingsNotice(context),
          ),
          HoboRow(
            title: '数据、缓存与网络',
            subtitle: '收藏 / 历史 / 草稿 · 本地备份恢复 · 缓存清理',
            leading: const GlyphIcon(SettingsGlyphs.storage, size: 20),
            showChevron: true,
            onPressed: () => openSettingsData(context),
          ),
        ],
      ),
      HoboSection(
        title: '系统与关于',
        children: [
          ListenableBuilder(
            listenable: UpdateDownloader.instance,
            builder: (context, _) {
              final downloader = UpdateDownloader.instance;
              final active =
                  downloader.info != null &&
                  (downloader.state == UpdateDownloadState.downloading ||
                      downloader.state == UpdateDownloadState.verifying ||
                      downloader.state == UpdateDownloadState.ready ||
                      downloader.state == UpdateDownloadState.needPermission);
              return HoboRow(
                title: '应用更新',
                subtitle: _updateSummary(downloader),
                leading: const GlyphIcon(SettingsGlyphs.update, size: 20),
                trailing: active
                    ? _StatusBadge(label: '新', color: scheme.error)
                    : null,
                showChevron: true,
                onPressed: () => openSettingsUpdate(context),
              );
            },
          ),
          HoboRow(
            title: '软件交流群',
            subtitle:
                '$communityGroupName · 群号 $communityGroupNumber · 点击查看与复制',
            leading: const GlyphIcon(HoboGlyphs.people, size: 20),
            showChevron: true,
            onPressed: () => openCommunityGroup(context),
          ),
          HoboRow(
            title: '关于 Hobo',
            subtitle: '版本与开源组件 · 隐私说明 · 重温 2.0 欢迎页',
            leading: const GlyphIcon(SettingsGlyphs.about, size: 20),
            showChevron: true,
            onPressed: () => openAbout(context),
          ),
          HoboRow(
            title: '捐赠与支持',
            subtitle: '赞赏码 · 自愿赠予，感谢支持',
            leading: const GlyphIcon(SettingsGlyphs.support, size: 20),
            showChevron: true,
            onPressed: () => showDonationDialog(context),
          ),
        ],
      ),
    ];

    if (isM3) {
      return PrismScaffold(
        bar: const _ZeroAppBar(),
        body: CustomScrollView(
          slivers: [
            M3CollapsingAppBarSliver(
              title: '设置',
              leading: const HoboBackButton(),
              actions: searchActions,
              size: M3AppBarSize.medium,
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
      title: '设置',
      leading: const HoboBackButton(),
      actions: searchActions,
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

/// 顶部账号卡：点击统一进入账号管理页，已登录时右侧保留直达主页的快捷入口。
class _AccountCard extends StatelessWidget {
  const _AccountCard({
    required this.session,
    required this.accountCount,
    required this.onTap,
    this.onProfile,
  });

  final Session? session;
  final int accountCount;
  final VoidCallback onTap;
  final VoidCallback? onProfile;

  @override
  Widget build(BuildContext context) {
    final account = _findAccount(context, session?.uid);
    final scheme = context.colorScheme;
    final isM3 = context.isM3;
    final subtitle = session == null
        ? (accountCount > 0
              ? '已保存 $accountCount 个账号 · 点此登录或管理多账号'
              : '游客模式 · 点此登录或管理多账号')
        : '已保存 $accountCount 个账号 · ${session!.loggedIn ? '网页登录态' : '登录已过期'}';

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: HoboCard(
        fill: isM3 ? scheme.surfaceContainer : null,
        radius: isM3 ? M3Corner.lg : hoboCardRadius,
        onPressed: onTap,
        child: Row(
          children: [
            if (session != null)
              Avatar(url: account?.avatar ?? '', size: 48)
            else
              Container(
                width: 48,
                height: 48,
                alignment: Alignment.center,
                decoration: ShapeDecoration(
                  color: scheme.primaryContainer,
                  shape: styleShape(context, AppCorner.lg),
                ),
                child: GlyphIcon(
                  SettingsGlyphs.account,
                  size: 25,
                  color: scheme.onPrimaryContainer,
                ),
              ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    session == null
                        ? '登录微博账号'
                        : (account?.name.isNotEmpty == true
                              ? account!.name
                              : session!.uid),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.headline
                        .of(context)
                        .copyWith(fontSize: 17, color: scheme.onSurface),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.footnote
                        .of(context)
                        .copyWith(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                  ),
                ],
              ),
            ),
            if (session == null)
              GlyphIcon(
                Glyphs.chevronForward,
                size: 18,
                color: scheme.onSurfaceVariant,
              )
            else
              GestureDetector(
                onTap: onProfile,
                child: Text(
                  '主页',
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(fontSize: 13, color: scheme.primary),
                ),
              ),
          ],
        ),
      ),
    );
  }

  static Account? _findAccount(BuildContext context, String? uid) {
    if (uid == null || uid.isEmpty) return null;
    for (final account in context.read<Repo>().store.accounts()) {
      if (account.uid == uid) return account;
    }
    return null;
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: ShapeDecoration(color: color, shape: AppShape.full),
      child: Text(
        label,
        style: AppTextStyle.caption2
            .of(context, emphasized: true)
            .copyWith(color: const Color(0xFFFFFFFF)),
      ),
    );
  }
}

class _ZeroAppBar extends StatelessWidget implements PreferredSizeWidget {
  const _ZeroAppBar();

  @override
  Size get preferredSize => Size.zero;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// 部分组件测试直接挂载 SettingsPage 而未注入 NoticeCenter / BlockList。
NoticeCenter? _maybeNoticeCenter(BuildContext context) {
  try {
    return context.watch<NoticeCenter>();
  } on ProviderNotFoundException {
    return null;
  }
}

BlockList? _maybeBlockList(BuildContext context) {
  try {
    return context.watch<BlockList>();
  } on ProviderNotFoundException {
    return null;
  }
}

String _themeSummary(Settings settings) {
  final styleName = settings.isM3 ? 'M3 Expressive' : 'Prism 液态玻璃';
  final darkName = switch (settings.darkMode) {
    1 => '浅色',
    2 => '深色',
    _ => '跟随系统',
  };
  final colorName = switch (settings.activeColorStyle) {
    ColorStyle.vivid => '鲜明',
    ColorStyle.tinted => '微染',
    ColorStyle.soft => '柔和',
    ColorStyle.monochrome => '单色',
    ColorStyle.expressive => 'Expressive',
    ColorStyle.fidelity => '品牌保真',
  };
  return '$styleName · $darkName · $colorName · 圆角 ${(settings.cornerScale * 100).round()}%';
}

String _backgroundSummary(Settings settings, String? uid) {
  final hasBg = storedImageExists(settings.backgroundImagePath);
  final hasCover =
      uid != null &&
      uid.isNotEmpty &&
      storedImageExists(settings.profileCoverFor(uid));
  if (!hasBg && !hasCover) {
    return '未设置 · 选图做全局背景或个人页头图，支持模糊与 Monet 取色';
  }
  final parts = <String>[
    if (hasBg) '背景模糊 ${settings.backgroundBlur}',
    if (hasBg && settings.backgroundMonetActive)
      (settings.backgroundSeed != 0 ? 'Monet 取色' : '取色中'),
    if (hasCover) '已设个人头图',
  ];
  return parts.join(' · ');
}

String _fontSummary(Settings settings) {
  String pct(FontCategory category) =>
      '${(settings.tuningOf(category).scale * 100).round()}%';
  final scalePct = (settings.fontScale * 100).round();
  final lineHeightPct = (settings.lineHeightScale * 100).round();
  final lineSuffix = lineHeightPct == 100 ? '' : ' · 行距 $lineHeightPct%';
  if (scalePct != 100) {
    return '全局 $scalePct%$lineSuffix · 正文 ${pct(FontCategory.body)} · '
        '评论 ${pct(FontCategory.comment)} · 楼中楼 ${pct(FontCategory.subcomment)}';
  }
  return '正文 ${pct(FontCategory.body)} · '
      '转发 ${pct(FontCategory.retweet)} · '
      '评论 ${pct(FontCategory.comment)} · '
      '楼中楼 ${pct(FontCategory.subcomment)}$lineSuffix';
}

String _layoutSummary(Settings settings) {
  final tablet = settings.tabletLayout.label;
  final dock = settings.isM3
      ? 'M3 ${settings.m3DockLayout.label}'
      : settings.dockLayout.label;
  return '$tablet · $dock · ${settings.topBarHidesOnScroll ? '顶栏自动隐藏' : '顶栏常驻'}';
}

String _browseSummary(Settings settings) {
  final media = switch (settings.dataSaverMode) {
    DataSaverMode.off => settings.imageBrowseQuality.label,
    DataSaverMode.cellular => '移动网络省流',
    DataSaverMode.always =>
      settings.dataSaverHideImages ? '始终无图' : '始终省流',
  };
  return '${settings.feedTabLayout.label} · ${settings.statusDisplayStyle.label} · $media';
}

String _commentSummary(Settings settings) =>
    '${settings.commentStyle.label} · '
    '${settings.commentThreaded ? '线程楼中楼' : '平铺楼中楼'} · '
    '行距与留白 ${(settings.commentSpacing * 100).round()}%';

String _interactionSummary(Settings settings) {
  final items = <String>[
    if (settings.confirmLike) '点赞确认',
    if (settings.favoriteSync) '收藏同步',
    if (settings.clipboardDetect) '剪贴板检测',
  ];
  return items.isEmpty ? '默认快捷操作与本地关注账号' : items.join(' · ');
}

String _blockSummary(Settings settings, BlockList? blockList) {
  if (!settings.enableBlock) return '已关闭 · 关键词 / 正则 / 用户 / 白名单';
  if (blockList == null) return '已开启 · 关键词 / 正则 / 用户 / 白名单';
  return '已开启 · ${blockList.rules.length} 条规则（白名单优先）';
}

String _noticeSummary(NoticeCenter? center, Settings settings) {
  final kinds = <String>[
    if (settings.notifyComments) '评论',
    if (settings.notifyLikes) '赞',
  ];
  final unread = center?.unreadCount ?? 0;
  final prefix = unread > 0 ? '$unread 条未读 · ' : '';
  final kindText = kinds.isEmpty ? '提醒已关闭' : kinds.join(' / ');
  return '$prefix$kindText · ${settings.notifyInterval.label}';
}

String _updateSummary(UpdateDownloader downloader) {
  final info = downloader.info;
  return switch (downloader.state) {
    UpdateDownloadState.downloading when info != null =>
      downloader.progress != null
          ? '正在下载 v${info.version} · ${(downloader.progress! * 100).round()}%'
          : '正在下载 v${info.version}…',
    UpdateDownloadState.verifying when info != null =>
      '正在校验 v${info.version} 安装包…',
    UpdateDownloadState.ready when info != null =>
      'v${info.version} 已下载完成，点击安装',
    UpdateDownloadState.needPermission when info != null =>
      'v${info.version} 等待授予安装权限',
    _ => '${Updater.versionLabel} · 检查更新与安装包管理',
  };
}
