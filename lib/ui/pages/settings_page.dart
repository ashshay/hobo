import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/api.dart';
import '../../data/app_icon.dart';
import '../../data/backup.dart';
import '../../data/block_rules.dart';
import '../../data/custom_images.dart';
import '../../data/follow_tags.dart';
import '../../data/font_scale.dart';
import '../../data/image_disk_cache.dart';
import '../../data/models.dart';
import '../../data/notice_center.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../../data/store.dart';
import '../../data/system_share.dart';
import '../../data/update.dart';
import '../../data/update_downloader.dart';
import '../../platform_support.dart';
import '../routes.dart';
import '../widgets/app_icon.dart';
import '../widgets/capsule.dart';
import '../widgets/comment_tile.dart';
import '../widgets/common.dart';
import '../widgets/custom_cover_actions.dart';
import '../widgets/glyphs.dart';
import '../widgets/remote_image.dart';
import '../widgets/update_dialog.dart';

/// 设置。分组照 Kotlin 版：外观 / 浏览 / 互动 / 更新 / 数据 / 账号 / 关于。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _checkingUpdate = false;

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    final repo = context.watch<Repo>();
    final session = repo.session;
    final isM3 = settings.isM3;
    final items = <Widget>[
          _AccountCard(
            session: session,
            onLogin: () => openLogin(context),
            onAccounts: () => openAccounts(context),
            onProfile: session == null
                ? null
                : () => openUserById(context, session.uid),
          ),
          HoboSection(
            title: '外观',
            children: [
              HoboRow(
                title: 'MD Glass 界面风格',
                subtitle: isM3
                    ? 'Material 3 Expressive · 2.0 新增'
                    : 'Prism 液态玻璃 · 默认',
                leading: GlyphIcon(
                  isM3 ? Glyphs.sparkles : Glyphs.palette,
                  size: 20,
                ),
                showChevron: true,
                onPressed: () => openUiStyleSettings(context),
              ),
              HoboRow(
                title: '深色模式',
                subtitle: switch (settings.darkMode) {
                  1 => '浅色',
                  2 => '深色',
                  _ => '跟随系统',
                },
                leading: const GlyphIcon(HoboGlyphs.moon, size: 20),
                showChevron: true,
                onPressed: () => _pickDarkMode(settings),
              ),
              HoboRow(
                title: 'AMOLED 纯黑深色',
                subtitle: '深色模式下启用纯黑背景与分层容器（双风格共享）',
                leading: const GlyphIcon(HoboGlyphs.moon, size: 20),
                trailing: Switch(
                  value: settings.pureBlack,
                  onChanged: settings.applyPureBlack,
                ),
              ),
              HoboRow(
                title: '对比度档位',
                subtitle: '当前：${settings.contrastLevel.label}（双风格共享）',
                leading: const GlyphIcon(Glyphs.tune, size: 20),
                showChevron: true,
                onPressed: () => _pickContrastLevel(settings),
              ),
              HoboRow(
                title: '字体与字号',
                subtitle: _fontSummary(settings),
                leading: const GlyphIcon(HoboGlyphs.textSize, size: 20),
                showChevron: true,
                onPressed: () => openFontSettings(context),
              ),
              HoboRow(
                title: '强调色',
                subtitle: _accentSummary(settings),
                leading: const GlyphIcon(HoboGlyphs.palette, size: 20),
                showChevron: true,
                onPressed: () => _pickAccent(settings),
              ),
              HoboRow(
                title: '自定义调色盘',
                subtitle: settings.accentPalette.isEmpty
                    ? '自己调任意强调色，收藏成常用色板'
                    : '已收藏 ${settings.accentPalette.length} 色 · 点按即可换回',
                leading: const GlyphIcon(HoboGlyphs.palette, size: 20),
                showChevron: true,
                onPressed: () => openSettingsPalette(context),
              ),
              HoboRow(
                title: '自定义背景',
                subtitle: _backgroundSummary(settings),
                leading: const GlyphIcon(HoboGlyphs.image, size: 20),
                showChevron: true,
                onPressed: () => openBackgroundSettings(context),
              ),
              HoboRow(
                title: '个人页头图',
                subtitle: session == null
                    ? '登录后可为自己的主页更换头图'
                    : storedImageExists(settings.profileCoverFor(session.uid))
                    ? '已设置自定义头图 · 仅本机，不同步到微博'
                    : '从相册选择 · 仅本机，不同步到微博',
                leading: const GlyphIcon(HoboGlyphs.image, size: 20),
                showChevron: true,
                onPressed: session == null
                    ? () => showHoboToast(context, '请先登录再设置个人页头图')
                    : () => chooseProfileCover(context, session.uid),
              ),
              HoboRow(
                title: '配色风格',
                subtitle: _colorStyleLabel(settings.activeColorStyle),
                leading: const GlyphIcon(HoboGlyphs.palette, size: 20),
                showChevron: true,
                onPressed: () => _pickColorStyle(settings),
              ),
              if (isM3)
                const HoboRow(
                  title: '液态玻璃与底栏样式已保留',
                  subtitle: '仅在 Prism 液态玻璃风格下生效，切回 Prism 自动无损恢复',
                  leading: GlyphIcon(Glyphs.eye, size: 20),
                )
              else ...[
                HoboRow(
                  title: '液态玻璃档位',
                  subtitle:
                      '当前：${_liquidGlassLabel(settings.liquidGlass)}（顶栏与底栏共用）',
                  leading: const GlyphIcon(Glyphs.eye, size: 20),
                  showChevron: true,
                  onPressed: () => _pickLiquidGlass(settings),
                ),
                HoboRow(
                  title: '顶栏毛玻璃模糊',
                  subtitle: '顶栏与玻璃面的实时模糊',
                  leading: const GlyphIcon(Glyphs.eye, size: 20),
                  trailing: Switch(
                    value: settings.blurEffects,
                    onChanged: settings.applyBlurEffects,
                  ),
                ),
                HoboRow(
                  title: '顶栏玻璃描边',
                  subtitle: '暗色模式下顶栏下沿的一圈亮边；关掉更干净，底栏胶囊不受影响',
                  leading: const GlyphIcon(Glyphs.eye, size: 20),
                  trailing: Switch(
                    value: settings.topBarGlassEdge,
                    onChanged: settings.applyTopBarGlassEdge,
                  ),
                ),
                HoboRow(
                  title: '底栏液态玻璃样式',
                  subtitle: dockGlassSummary(
                    glassEnabled: settings.glassEnabled,
                    style: settings.dockGlassStyle,
                    frost: settings.dockFrostAmount,
                    refraction: settings.dockRefractionAmount,
                  ),
                  leading: const GlyphIcon(Glyphs.eye, size: 20),
                  showChevron: true,
                  onPressed: () => openDockGlassSettings(context),
                ),
                // 底栏样式：开关直接钉住形态；点整行可选两种。
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _pickDockLayout(settings),
                  child: HoboRow(
                    title: '底栏样式',
                    subtitle: settings.dockLayout == DockLayout.fixed
                        ? '固定式 · 通栏贴底，选中格戴强调色'
                        : '悬浮式 · 胶囊浮在内容上，四周留白',
                    leading: const GlyphIcon(HoboGlyphs.grid, size: 20),
                    trailing: Switch(
                      value: settings.dockLayout == DockLayout.fixed,
                      onChanged: (fixed) => settings.applyDockLayout(
                        fixed ? DockLayout.fixed : DockLayout.floating,
                      ),
                    ),
                    showChevron: true,
                  ),
                ),
              ],
              // 这一行要"开关也点得动、整行也能点开三选一"：`HoboRow` 自己带
              // `onPressed` 时，里面的 `PressSurface` 会在按下时先抢走点击，
              // 尾部开关永远收不到。所以开关留给 `Switch`，整行的手势留在外面。
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _pickTabletLayout(settings),
                child: HoboRow(
                  title: '平板模式',
                  subtitle: _tabletSummary(context, settings),
                  leading: const GlyphIcon(HoboGlyphs.tablet, size: 20),
                  trailing: Switch(
                    value: context.usesNavigationRail,
                    onChanged: (on) => settings.applyTabletLayout(
                      on ? TabletLayout.tablet : TabletLayout.phone,
                    ),
                  ),
                  showChevron: true,
                ),
              ),
              if (hoboSupportsAppIconShape)
                HoboRow(
                  title: '应用图标',
                  subtitle: settings.iconShape.label,
                  leading: HoboAppIcon(size: 22, shape: settings.iconShape),
                  showChevron: true,
                  onPressed: () => _pickIconShape(settings),
                ),
            ],
          ),
          HoboSection(
            title: '界面形状与动效',
            children: [
              _CornerScaleRow(settings: settings),
              HoboRow(
                title: '减少界面动效',
                subtitle:
                    '页面转场、底栏弹簧、刷新、横幅与液态玻璃过渡改为即时切换；'
                    '系统「移除动画」开启时同样生效',
                leading: const GlyphIcon(Glyphs.eye, size: 20),
                trailing: Switch(
                  value: settings.reduceMotion,
                  onChanged: settings.applyReduceMotion,
                ),
              ),
              if (hoboRuntimeIsAndroid)
                HoboRow(
                  title: '预测性返回手势',
                  subtitle: '边缘侧滑实时预览页面与弹层返回（兼容国产 ROM 边缘接管）',
                  leading: const GlyphIcon(Glyphs.chevronBack, size: 20),
                  trailing: Switch(
                    value: settings.predictiveBack,
                    onChanged: settings.applyPredictiveBack,
                  ),
                ),
            ],
          ),
          HoboSection(
            title: '浏览',
            children: [
              HoboRow(
                title: '微博页栏目',
                subtitle: settings.visibleFeedTabs == null
                    ? '全部栏目'
                    : '已选 ${settings.visibleFeedTabs!.length} 个栏目',
                leading: const GlyphIcon(HoboGlyphs.list, size: 20),
                showChevron: true,
                onPressed: () => _pickFeedTabs(settings),
              ),
              HoboRow(
                title: '本地关注取数账号',
                subtitle: settings.localFollowUid.isEmpty
                    ? '跟随当前账号'
                    : _accountName(repo, settings.localFollowUid),
                leading: const GlyphIcon(HoboGlyphs.person, size: 20),
                showChevron: true,
                onPressed: () => _pickLocalFollowAccount(repo, settings),
              ),
              HoboRow(
                title: '附近城市',
                subtitle: settings.nearbyCustom
                    ? settings.nearbyPlaceName
                    : '跟随设备定位',
                leading: const GlyphIcon(HoboGlyphs.location, size: 20),
                showChevron: true,
                onPressed: () => openNearby(context),
              ),
              HoboRow(
                title: '热搜榜',
                subtitle: settings.hotBoards.isEmpty
                    ? '已隐藏'
                    : settings.hotBoards.map((b) => b.label).join('、'),
                leading: const GlyphIcon(HoboGlyphs.trending, size: 20),
                showChevron: true,
                onPressed: () => _pickHotBoards(settings),
              ),
              HoboRow(
                title: '屏蔽与白名单',
                subtitle: settings.enableBlock
                    ? '关键词 / 正则 / 用户 / 话题过滤（白名单优先）'
                    : '已关闭',
                leading: const GlyphIcon(HoboGlyphs.shield, size: 20),
                showChevron: true,
                onPressed: () => openBlockSettings(context),
              ),
              HoboRow(
                title: '默认评论排序',
                subtitle: settings.defaultCommentSort == CommentSort.time
                    ? '按时间（最新在前）'
                    : '按热度（默认）',
                leading: const GlyphIcon(Glyphs.sort, size: 20),
                showChevron: true,
                onPressed: () => _pickDefaultCommentSort(settings),
              ),
              HoboRow(
                title: '看图默认画质',
                subtitle: settings.imageBrowseQuality.label,
                leading: const GlyphIcon(HoboGlyphs.image, size: 20),
                showChevron: true,
                onPressed: () => _pickImageQuality(settings),
              ),
              HoboRow(
                title: '省流 / 无图模式',
                subtitle: _dataSaverSummary(settings),
                leading: const GlyphIcon(Glyphs.eyeOff, size: 20),
                showChevron: true,
                onPressed: () => _pickDataSaver(settings),
              ),
              if (settings.dataSaverMode != DataSaverMode.off)
                HoboRow(
                  title: '省流时隐藏图片（点按加载）',
                  subtitle: '开启后只显示占位块，点按单图才下载；关闭则仅禁 GIF 自动加载并降低缩略图清晰度',
                  leading: const GlyphIcon(HoboGlyphs.image, size: 20),
                  trailing: Switch(
                    value: settings.dataSaverHideImages,
                    onChanged: settings.applyDataSaverHideImages,
                  ),
                ),
              HoboRow(
                title: '视频倍速',
                subtitle: settings.videoSpeed == VideoSpeed.normal
                    ? '原速播放'
                    : '默认 ${settings.videoSpeed.label}',
                leading: const GlyphIcon(HoboGlyphs.play, size: 20),
                showChevron: true,
                onPressed: () => _pickVideoSpeed(settings),
              ),
              HoboRow(
                title: '视频默认清晰度',
                subtitle: videoQualityPrefLabel(settings.videoQualityPref),
                leading: const GlyphIcon(HoboGlyphs.hd, size: 20),
                showChevron: true,
                onPressed: () => _pickVideoQualityPref(settings),
              ),
            ],
          ),
          HoboSection(
            title: '使用习惯',
            children: [
              HoboRow(
                title: '滚动时自动隐藏顶栏',
                subtitle: '向下浏览时收起顶栏，回滑或到顶时重新出现',
                leading: const GlyphIcon(HoboGlyphs.grid, size: 20),
                trailing: Switch(
                  value: settings.autoHideBars,
                  onChanged: settings.applyAutoHideBars,
                ),
              ),
              HoboRow(
                title: '滚动时自动隐藏底栏',
                subtitle: '底栏跟着向下滑走，回滑或到顶时回来；关掉则底栏常驻',
                leading: const GlyphIcon(HoboGlyphs.grid, size: 20),
                trailing: Switch(
                  value: settings.autoHideBottomBar,
                  onChanged: settings.applyAutoHideBottomBar,
                ),
              ),
              HoboRow(
                title: '顶栏不隐藏',
                subtitle: '开启后无论怎么滚动，顶栏都常驻（优先于自动隐藏顶栏）',
                leading: const GlyphIcon(HoboGlyphs.grid, size: 20),
                trailing: Switch(
                  value: settings.keepTopBar,
                  onChanged: settings.applyKeepTopBar,
                ),
              ),
            ],
          ),
          HoboSection(
            title: '互动',
            children: [
              HoboRow(
                title: '点赞前确认',
                subtitle: '点爱心后先问一句，避免手滑',
                leading: const GlyphIcon(HoboGlyphs.like, size: 20),
                trailing: Switch(
                  value: settings.confirmLike,
                  onChanged: settings.applyConfirmLike,
                ),
              ),
              HoboRow(
                title: '收藏同步到微博',
                subtitle: '收藏时同时写进微博收藏夹，网页版也看得到',
                leading: const GlyphIcon(HoboGlyphs.star, size: 20),
                trailing: Switch(
                  value: settings.favoriteSync,
                  onChanged: settings.applyFavoriteSync,
                ),
              ),
              HoboRow(
                title: '底栏「我」显示头像',
                leading: const GlyphIcon(HoboGlyphs.person, size: 20),
                trailing: Switch(
                  value: settings.profileTabAvatar,
                  onChanged: settings.applyProfileTabAvatar,
                ),
              ),
              HoboRow(
                title: '长按「我」快捷切号',
                leading: const GlyphIcon(HoboGlyphs.people, size: 20),
                trailing: Switch(
                  value: settings.quickSwitchAccount,
                  onChanged: settings.applyQuickSwitchAccount,
                ),
              ),
              HoboRow(
                title: '剪贴板微博链接检测',
                subtitle: '切回前台时检测剪贴板中的微博链接并提示打开（默认关闭）',
                leading: const GlyphIcon(HoboGlyphs.link, size: 20),
                trailing: Switch(
                  value: settings.clipboardDetect,
                  onChanged: settings.applyClipboardDetect,
                ),
              ),
            ],
          ),
          // 通知：评论 / 赞的通知都在通知中心里，这里只管开关与频率。
          Builder(
            builder: (context) {
              final center = context.watch<NoticeCenter>();
              final unread = center.unreadCount;
              return HoboSection(
                title: '通知',
                footer: '通知按账号记在本机：看过的不再计入未读，退出登录后清空。',
                children: [
                  HoboRow(
                    title: '通知中心',
                    subtitle: unread > 0
                        ? '$unread 条未读 · 评论 ${center.unreadOf(NoticeKind.comment)} · '
                              '赞 ${center.unreadOf(NoticeKind.like)}'
                        : (repo.hasSession() ? '评论与赞都集中在这里' : '登录后才会收到通知'),
                    leading: const GlyphIcon(HoboGlyphs.messages, size: 20),
                    showChevron: true,
                    onPressed: () => openNoticeCenter(context),
                  ),
                  HoboRow(
                    title: '评论通知',
                    subtitle: '别人评论你的微博时提醒',
                    leading: const GlyphIcon(HoboGlyphs.comment, size: 20),
                    trailing: Switch(
                      value: settings.notifyComments,
                      onChanged: settings.applyNotifyComments,
                    ),
                  ),
                  HoboRow(
                    title: '点赞通知',
                    subtitle: '别人赞你的微博或评论时提醒',
                    leading: const GlyphIcon(HoboGlyphs.like, size: 20),
                    trailing: Switch(
                      value: settings.notifyLikes,
                      onChanged: settings.applyNotifyLikes,
                    ),
                  ),
                  HoboRow(
                    title: '新通知横幅',
                    subtitle: '应用在前台时从顶上弹一条，点开进通知中心',
                    leading: const GlyphIcon(HoboGlyphs.info, size: 20),
                    trailing: Switch(
                      value: settings.notifyBanner,
                      onChanged: settings.applyNotifyBanner,
                    ),
                  ),
                  HoboRow(
                    title: '自动检查',
                    subtitle: settings.notifyInterval == NotifyInterval.off
                        ? '只在打开通知中心时拉取'
                        : settings.notifyInterval.label,
                    leading: const GlyphIcon(HoboGlyphs.clock, size: 20),
                    showChevron: true,
                    onPressed: () => _pickNotifyInterval(settings),
                  ),
                ],
              );
            },
          ),
          // 评论区样式 + 预览：与 TiebaFrosted 同一套模块——一段胶囊切换 + 一句说明，
          // 预览渲染的就是详情页那个 CommentTile，改完立刻看得到。
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 18, 16, 8),
            child: Text(
              '评论区样式',
              style: AppTextStyle.footnote
                  .of(context, emphasized: true)
                  .copyWith(color: context.colorScheme.onSurfaceVariant),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: HoboCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  HoboCapsule<CommentStyle>(
                    value: settings.commentStyle,
                    onChanged: settings.applyCommentStyle,
                    segments: const [
                      (CommentStyle.card, '卡片'),
                      (CommentStyle.merged, '融合'),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    settings.commentStyle.summary,
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(color: context.colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Text(
                        '行距与留白',
                        style: AppTextStyle.subheadline.of(context),
                      ),
                      const Spacer(),
                      Text(
                        '${(settings.commentSpacing * 100).round()}%',
                        style: AppTextStyle.caption1
                            .of(context)
                            .copyWith(
                              color: context.colorScheme.onSurfaceVariant,
                            ),
                      ),
                      if ((settings.commentSpacing - 1).abs() >= 0.001)
                        TextButton(
                          onPressed: () => settings.applyCommentSpacing(1),
                          child: const Text('重置'),
                        ),
                    ],
                  ),
                  // 滑杆直接调楼间距与楼内留白，下面的预览同一条数值，拖到哪看到哪。
                  Slider(
                    value: settings.commentSpacing.clamp(
                      minCommentSpacing,
                      maxCommentSpacing,
                    ),
                    min: minCommentSpacing,
                    max: maxCommentSpacing,
                    divisions: ((maxCommentSpacing - minCommentSpacing) * 20)
                        .round(),
                    onChanged: settings.applyCommentSpacing,
                  ),
                ],
              ),
            ),
          ),
          CommentStylePreview(
            style: settings.commentStyle,
            spacing: settings.commentSpacing,
          ),
          HoboSection(
            title: '更新',
            children: [
              HoboRow(
                title: '自动检查更新',
                subtitle: '启动时检测 GitHub 新版本并在首页提醒',
                leading: const GlyphIcon(HoboGlyphs.refresh, size: 20),
                trailing: Switch(
                  value: settings.autoCheckUpdate,
                  onChanged: settings.applyAutoCheckUpdate,
                ),
              ),
              ListenableBuilder(
                listenable: UpdateDownloader.instance,
                builder: (context, _) {
                  final d = UpdateDownloader.instance;
                  final activeInfo = d.info;
                  final hasTask =
                      activeInfo != null &&
                      (d.state == UpdateDownloadState.downloading ||
                          d.state == UpdateDownloadState.verifying ||
                          d.state == UpdateDownloadState.ready ||
                          d.state == UpdateDownloadState.needPermission);
                  final subtitle = switch (d.state) {
                    UpdateDownloadState.downloading when activeInfo != null =>
                      d.progress != null
                          ? '正在下载 v${activeInfo.version} · ${(d.progress! * 100).round()}%'
                          : '正在下载 v${activeInfo.version}…',
                    UpdateDownloadState.verifying when activeInfo != null =>
                      '正在校验 v${activeInfo.version} 安装包…',
                    UpdateDownloadState.ready when activeInfo != null =>
                      'v${activeInfo.version} 已下载完成，点击安装',
                    UpdateDownloadState.needPermission when activeInfo != null =>
                      'v${activeInfo.version} 等待授予安装权限',
                    _ => _checkingUpdate ? '正在检查新版本…' : '当前版本 $_version',
                  };
                  return HoboRow(
                    title: '检查更新',
                    subtitle: subtitle,
                    leading: const GlyphIcon(HoboGlyphs.download, size: 20),
                    trailing: (_checkingUpdate || d.isBusy)
                        ? const ActivityIndicator(size: 18)
                        : null,
                    showChevron: !_checkingUpdate && !d.isBusy,
                    onPressed: hasTask
                        ? () => showUpdateDownloadDialog(context, activeInfo)
                        : _checkUpdate,
                  );
                },
              ),
              HoboRow(
                title: 'GitHub 发布页',
                subtitle: hoboIsIOS ? '查看最新版本说明与 iOS 安装方式' : '查看最新版本说明与安装包',
                leading: const GlyphIcon(HoboGlyphs.openExternal, size: 20),
                showChevron: true,
                onPressed: () => openReleasePage(context),
              ),
            ],
          ),
          HoboSection(
            title: '数据',
            children: [
              HoboRow(
                title: '收藏',
                leading: const GlyphIcon(HoboGlyphs.star, size: 20),
                showChevron: true,
                onPressed: () => openFavorites(context),
              ),
              HoboRow(
                title: '浏览历史',
                leading: const GlyphIcon(HoboGlyphs.clock, size: 20),
                showChevron: true,
                onPressed: () => openHistory(context),
              ),
              HoboRow(
                title: '草稿箱',
                leading: const GlyphIcon(HoboGlyphs.edit, size: 20),
                showChevron: true,
                onPressed: () => openDrafts(context),
              ),
              HoboRow(
                title: '本地备份与恢复',
                subtitle: '导出或恢复设置、备注、规则、收藏与草稿（不含 Cookie）',
                leading: const GlyphIcon(HoboGlyphs.share, size: 20),
                showChevron: true,
                onPressed: () => _openBackupMenu(settings),
              ),
              HoboRow(
                title: '清除接口缓存',
                subtitle: '只清网络缓存，不动登录态',
                leading: const GlyphIcon(HoboGlyphs.delete, size: 20),
                onPressed: () {
                  Api.cache?.clear();
                  ImageDiskCache.clear();
                  PaintingBinding.instance.imageCache.clear();
                  showHoboToast(context, '缓存已清除');
                },
              ),
              HoboRow(
                title: '清除浏览历史',
                leading: const GlyphIcon(HoboGlyphs.delete, size: 20),
                danger: true,
                onPressed: () async {
                  final ok = await showHoboConfirm(
                    context,
                    title: '清除浏览历史？',
                    message: '收藏与草稿不受影响',
                    destructive: true,
                  );
                  if (ok == true && context.mounted) {
                    context.read<Store>().clearHistory();
                    showHoboToast(context, '已清除');
                  }
                },
              ),
            ],
          ),
          if (hoboSupportsExitBackPrompt)
            HoboSection(
              title: '退出',
              footer: '关闭时首页直接走系统返回桌面预测动画；开启后首次返回提示“再次返回以回到桌面”，2.5 秒内再次返回同样播放系统动画退出。',
              children: [
                HoboRow(
                  title: '退出前二次确认',
                  subtitle: '开启后滑动一次提示“再次返回以回到桌面”',
                  leading: const GlyphIcon(HoboGlyphs.logout, size: 20),
                  trailing: Switch(
                    value: settings.confirmExit,
                    onChanged: settings.applyConfirmExit,
                  ),
                ),
              ],
            ),
          HoboSection(
            title: '关于',
            children: [
              const HoboRow(
                title: 'Hobo',
                subtitle: 'MD Glass 设计语言的微博客户端',
                showChevron: false,
              ),
              HoboRow(
                title: '重温 2.0 欢迎页与使用指南',
                subtitle: '重新体验 MD Glass 双风格实时对比与效率小贴士',
                leading: const GlyphIcon(Glyphs.sparkles, size: 20),
                showChevron: true,
                onPressed: () => openV2Onboarding(context),
              ),
              HoboRow(
                title: '关于 Hobo',
                leading: const GlyphIcon(HoboGlyphs.info, size: 20),
                showChevron: true,
                onPressed: () => openAbout(context),
              ),
              HoboRow(
                title: '捐赠',
                subtitle: '感谢支持，请作者喝杯水',
                leading: const GlyphIcon(HoboGlyphs.like, size: 20),
                showChevron: true,
                onPressed: _showDonation,
              ),
            ],
          ),
          if (session != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: HoboCard(
                onPressed: () => _logout(repo),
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
            ),
        ];

    if (isM3) {
      return PrismScaffold(
        bar: const _ZeroAppBar(),
        body: CustomScrollView(
          slivers: [
            const M3CollapsingAppBarSliver(
              title: '设置',
              leading: HoboBackButton(),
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

  String get _version => Updater.versionLabel;

  /// 「平板模式」的副标题：说清现在是什么形态、为什么。
  String _tabletSummary(BuildContext context, Settings settings) {
    final tablet = context.usesNavigationRail;
    return switch (settings.tabletLayout) {
      TabletLayout.auto =>
        tablet
            ? '跟随屏幕 · 当前是平板形态（侧栏${context.canShowTwoPane ? ' + 双栏' : ''}）'
            : '跟随屏幕 · 当前是手机形态（底栏 + 单栏）',
      TabletLayout.tablet => '已强制平板：窄屏也用侧栏，宽 ≥ 720dp 才开双栏',
      TabletLayout.phone => '已强制手机：平板也用底栏 + 单栏',
    };
  }

  String _fontSummary(Settings settings) {
    String pct(FontCategory category) =>
        '${(settings.tuningOf(category).scale * 100).round()}%';
    final scalePct = (settings.fontScale * 100).round();
    if (scalePct != 100) {
      return '全局 $scalePct% · 正文 ${pct(FontCategory.body)} · '
          '评论 ${pct(FontCategory.comment)} · 楼中楼 ${pct(FontCategory.subcomment)}';
    }
    return '正文 ${pct(FontCategory.body)} · '
        '转发 ${pct(FontCategory.retweet)} · '
        '评论 ${pct(FontCategory.comment)} · '
        '楼中楼 ${pct(FontCategory.subcomment)}';
  }

  String _backgroundSummary(Settings settings) {
    final path = settings.backgroundImagePath;
    if (path.isEmpty) {
      return '未设置 · 支持模糊度与从背景图 Monet 取色';
    }
    if (!storedImageExists(path)) return '图片文件已丢失 · 点按重新选择';
    final parts = <String>['已设置', '模糊 ${settings.backgroundBlur}'];
    if (settings.backgroundMonet) {
      parts.add(settings.backgroundSeed != 0 ? 'Monet 取色' : 'Monet 取色中');
    }
    return parts.join(' · ');
  }

  String _accentLabel(int argb) {
    if (argb == 0) {
      return hoboSupportsSystemWallpaperMonet ? '跟随壁纸（Monet）' : '默认强调色';
    }
    if (argb == accentHueCycle) return 'Jeb_ · 色相缓慢循环';
    for (final preset in accentPresets) {
      if (preset.argb != 0 &&
          preset.argb != accentHueCycle &&
          (preset.argb | 0xFF000000) == argb) {
        return preset.label;
      }
    }
    final hex = (argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0');
    return '自定义 #${hex.toUpperCase()}';
  }

  String _accentSummary(Settings settings) {
    final label = _accentLabel(settings.accentColor);
    if (settings.backgroundMonet &&
        settings.backgroundSeed != 0 &&
        storedImageExists(settings.backgroundImagePath)) {
      return '$label · 当前由背景图 Monet 覆盖';
    }
    return label;
  }

  String _colorStyleLabel(ColorStyle style) => switch (style) {
    ColorStyle.vivid => '鲜明 (Vivid) · 高饱和强调色，底色保持中性',
    ColorStyle.tinted => '微染 (Tinted) · 强调色同时给卡片与页面微微染色',
    ColorStyle.soft => '柔和 (Soft) · 克制柔和色调，护眼耐看',
    ColorStyle.monochrome => '单色 (Monochrome) · 纯黑白灰极简',
    ColorStyle.expressive => '表现力 (Expressive) · M3 默认大胆互补色相',
    ColorStyle.fidelity => '品牌保真 (Fidelity) · 忠实还原种子原色',
  };

  String _liquidGlassLabel(LiquidGlassLevel level) => switch (level) {
    LiquidGlassLevel.off => '关闭',
    LiquidGlassLevel.standard => '标准',
    LiquidGlassLevel.ultra => '超高',
  };

  String _accountName(Repo repo, String uid) {
    for (final account in repo.store.accounts()) {
      if (account.uid == uid) {
        return account.name.isEmpty ? account.uid : account.name;
      }
    }
    return uid;
  }

  Future<void> _pickDarkMode(Settings settings) async {
    final pick = await showHoboActionSheet(
      context,
      title: '深色模式',
      actions: [
        ('跟随系统', () => settings.applyDarkMode(0)),
        ('浅色', () => settings.applyDarkMode(1)),
        ('深色', () => settings.applyDarkMode(2)),
      ],
    );
    pick;
  }

  Future<void> _pickAccent(Settings settings) async {
    final picked = await showFloatingDialog<int>(
      context: context,
      child: _AccentDialog(current: settings.accentColor),
    );
    if (picked != null) settings.applyAccentColor(picked);
  }

  Future<void> _pickContrastLevel(Settings settings) async {
    final picked = await showHoboChoices<M3ContrastLevel>(
      context,
      title: '对比度档位',
      choices: [
        for (final level in M3ContrastLevel.values)
          HoboChoice(
            value: level,
            label: level.label,
            subtitle: switch (level) {
              M3ContrastLevel.standard => '默认均衡对比度',
              M3ContrastLevel.medium => '适度提高前景与背景层次差异',
              M3ContrastLevel.high => '最大化可读性与无障碍对比度',
            },
            selected: level == settings.contrastLevel,
          ),
      ],
    );
    if (picked != null) settings.applyContrastLevel(picked);
  }

  Future<void> _pickColorStyle(Settings settings) async {
    final availableStyles = settings.isM3
        ? ColorStyle.values
        : const [
            ColorStyle.vivid,
            ColorStyle.tinted,
            ColorStyle.soft,
            ColorStyle.monochrome,
          ];
    final picked = await showHoboChoices<ColorStyle>(
      context,
      title: settings.isM3 ? '配色风格（M3 独立存档）' : '配色风格（Prism 独立存档）',
      choices: [
        for (final style in availableStyles)
          HoboChoice(
            value: style,
            label: style.name,
            subtitle: switch (style) {
              ColorStyle.vivid => '高饱和强调色，界面底色保持中性',
              ColorStyle.tinted => '高饱和强调色，卡片与页面带主题色微染',
              ColorStyle.soft => '克制柔和色调，护眼耐看',
              ColorStyle.monochrome => '纯黑白灰极简单色',
              ColorStyle.expressive => 'M3 Expressive 默认：大胆互补色相搭配，层次更具张力',
              ColorStyle.fidelity => '忠实还原种子原色（微博橙等品牌色）',
            },
            selected: style == settings.activeColorStyle,
          ),
      ],
    );
    if (picked != null) settings.applyActiveColorStyle(picked);
  }

  Future<void> _pickLiquidGlass(Settings settings) async {
    final picked = await showHoboChoices<LiquidGlassLevel>(
      context,
      title: '液态玻璃档位',
      choices: [
        for (final level in LiquidGlassLevel.values)
          HoboChoice(
            value: level,
            label: switch (level) {
              LiquidGlassLevel.off => '关闭',
              LiquidGlassLevel.standard => '标准（推荐）',
              LiquidGlassLevel.ultra => '超高',
            },
            subtitle: switch (level) {
              LiquidGlassLevel.off => '最低开销，适合低端设备',
              LiquidGlassLevel.standard => '兼顾液态玻璃质感与流畅帧率',
              LiquidGlassLevel.ultra => '完整实时折射与层次模糊细节',
            },
            selected: level == settings.liquidGlass,
          ),
      ],
    );
    if (picked != null) settings.applyLiquidGlass(picked);
  }

  Future<void> _pickDockLayout(Settings settings) async {
    final picked = await showHoboChoices<DockLayout>(
      context,
      title: '底栏样式',
      choices: [
        for (final layout in DockLayout.values)
          HoboChoice(
            value: layout,
            label: layout.label,
            subtitle: layout == DockLayout.fixed
                ? '通栏贴底，选中格戴强调色，安全区留在栏内'
                : '胶囊浮在内容上，四周留白',
            selected: layout == settings.dockLayout,
          ),
      ],
    );
    if (picked != null) settings.applyDockLayout(picked);
  }

  Future<void> _pickFeedTabs(Settings settings) async {
    final repo = context.read<Repo>();
    var groups = const <FollowGroup>[];
    try {
      groups = await repo.followGroups();
    } on Object {
      groups = const [];
    }
    if (!mounted) return;
    // 默认顺序和首页栏目条一致；再叠加用户已保存的拖动排序。
    const order = [
      FeedTabItem.follow,
      FeedTabItem.recommend,
      FeedTabItem.original,
      FeedTabItem.circle,
      FeedTabItem.special,
      FeedTabItem.secret,
      FeedTabItem.local,
      FeedTabItem.favorites,
      FeedTabItem.nearby,
    ];
    final baseOptions = <FeedTabSelection>[
      for (final item in order) FeedTabSelection(item),
      for (final group in groups) FeedTabSelection(FeedTabItem.group, group),
    ];
    final options = orderFeedTabs(
      baseOptions,
      (option) => option.key,
      settings.feedTabOrder,
    );
    final saved = settings.visibleFeedTabs;
    final initial = saved ?? {for (final option in options) option.key};
    final result = await showFloatingDialog<
      ({Set<String> visible, List<String> order})
    >(
      context: context,
      child: _FeedTabsDialog(options: options, selected: initial),
    );
    if (result == null || !mounted) return;
    // 本次没拉到的关注分组（接口失败）不要因为保存而从已选或顺序里消失。
    final known = {for (final option in options) option.key};
    final keptVisible =
        saved?.where((key) => !known.contains(key)) ?? const <String>{};
    final keys = {...result.visible, ...keptVisible};
    final keptOrder =
        settings.feedTabOrder?.where((key) => !known.contains(key)) ??
        const <String>[];
    settings.applyFeedTabOrder([...result.order, ...keptOrder]);
    settings.applyVisibleFeedTabs(keys);
    if (!keys.contains(settings.feedTab.key)) {
      final fallback = options.firstWhere(
        (option) => keys.contains(option.key),
        orElse: () => options.first,
      );
      settings.applyFeedTab(fallback);
      settings.applyFeedTabKey(fallback.key);
    }
  }

  Future<void> _pickLocalFollowAccount(Repo repo, Settings settings) async {
    final accounts = repo.store.accounts();
    await showHoboActionSheet(
      context,
      title: '本地关注取数账号',
      actions: [
        ('跟随当前账号', () => settings.applyLocalFollowUid('')),
        for (final account in accounts)
          (
            account.name.isEmpty ? account.uid : account.name,
            () => settings.applyLocalFollowUid(account.uid),
          ),
      ],
    );
  }

  Future<void> _pickHotBoards(Settings settings) async {
    final selected = {...settings.hotBoards};
    await showFloatingDialog<void>(
      context: context,
      child: _HotBoardDialog(selected: selected, settings: settings),
    );
  }

  Future<void> _pickIconShape(Settings settings) async {
    final picked = await showHoboChoices<AppIconShape>(
      context,
      title: '应用图标',
      choices: [
        for (final shape in AppIconShape.values)
          HoboChoice(
            value: shape,
            label: shape.label,
            subtitle: shape.hint,
            leading: HoboAppIcon(size: 30, shape: shape),
            selected: shape == settings.iconShape,
          ),
      ],
    );
    if (picked == null) return;
    settings.applyIconShape(picked);
    final applied = await AppIcon.apply(picked);
    if (!mounted) return;
    if (applied == null) {
      showHoboToast(context, '已记住选择，但这台设备不支持改桌面图标', level: BannerLevel.warning);
    } else {
      showHoboToast(context, '已切换为${applied.label}，回桌面看看');
    }
  }

  Future<void> _pickDefaultCommentSort(Settings settings) async {
    await showHoboActionSheet(
      context,
      title: '默认评论排序',
      actions: [
        ('按热度（默认）', () => settings.applyDefaultCommentSort(CommentSort.hot)),
        ('按时间（最新在前）', () => settings.applyDefaultCommentSort(CommentSort.time)),
      ],
    );
  }

  Future<void> _pickImageQuality(Settings settings) async {
    await showHoboActionSheet(
      context,
      title: '看图默认画质',
      actions: [
        for (final quality in ImageBrowseQuality.values)
          (quality.label, () => settings.applyImageBrowseQuality(quality)),
      ],
    );
  }

  String _dataSaverSummary(Settings settings) => switch (settings.dataSaverMode) {
    DataSaverMode.off => '关闭',
    DataSaverMode.cellular =>
      settings.dataSaverHideImages ? '仅移动网络 · 无图占位' : '仅移动网络 · 低清缩略图 / 禁自动动图',
    DataSaverMode.always =>
      settings.dataSaverHideImages ? '始终无图占位' : '始终省流 · 低清缩略图 / 禁自动动图',
  };

  Future<void> _pickDataSaver(Settings settings) async {
    final picked = await showHoboChoices<DataSaverMode>(
      context,
      title: '省流 / 无图模式',
      choices: [
        for (final mode in DataSaverMode.values)
          HoboChoice(
            value: mode,
            label: mode.label,
            subtitle: switch (mode) {
              DataSaverMode.off => '正常加载列表缩略图与动图',
              DataSaverMode.cellular => '使用蜂窝流量时自动降级，连上 Wi-Fi 恢复',
              DataSaverMode.always => '无论 Wi-Fi 或蜂窝网络都启用省流策略',
            },
            selected: mode == settings.dataSaverMode,
          ),
      ],
    );
    if (picked != null) settings.applyDataSaverMode(picked);
  }

  Future<void> _pickNotifyInterval(Settings settings) async {
    await showHoboActionSheet(
      context,
      title: '自动检查通知',
      actions: [
        for (final interval in NotifyInterval.values)
          (
            interval == NotifyInterval.off ? '关闭（只在下拉时拉取）' : interval.label,
            () => settings.applyNotifyInterval(interval),
          ),
      ],
    );
  }

  Future<void> _pickVideoSpeed(Settings settings) async {
    await showHoboActionSheet(
      context,
      title: '视频倍速',
      actions: [
        for (final speed in VideoSpeed.values)
          (
            speed == VideoSpeed.normal ? '${speed.label}（原速）' : speed.label,
            () => settings.applyVideoSpeed(speed),
          ),
      ],
    );
  }

  Future<void> _pickVideoQualityPref(Settings settings) async {
    const options = <(String, String)>[
      ('', '自动（默认最高）'),
      ('1080', '1080P 超清'),
      ('720', '720P 高清'),
      ('480', '480P 标清'),
      ('360', '360P 流畅'),
    ];
    final picked = await showHoboChoices<String>(
      context,
      title: '视频默认清晰度',
      choices: [
        for (final (value, label) in options)
          HoboChoice(
            value: value,
            label: label,
            selected: settings.videoQualityPref == value,
          ),
      ],
    );
    if (picked != null) settings.applyVideoQualityPref(picked);
  }

  /// 选屏幕形态：跟随屏幕 / 总是平板 / 总是手机。
  Future<void> _pickTabletLayout(Settings settings) async {
    final picked = await showHoboChoices<TabletLayout>(
      context,
      title: '平板模式',
      choices: [
        for (final option in TabletLayout.values)
          HoboChoice(
            value: option,
            label: option.label,
            subtitle: switch (option) {
              TabletLayout.auto => '按屏幕尺寸自动切换：短边 ≥ 600dp 用平板形态',
              TabletLayout.tablet => '任何屏幕都用侧栏；宽 ≥ 720dp 时再开双栏',
              TabletLayout.phone => '任何屏幕都用底栏 + 单栏，铺满整屏',
            },
            selected: option == settings.tabletLayout,
          ),
      ],
    );
    if (picked == null) return;
    settings.applyTabletLayout(picked);
  }

  Future<void> _checkUpdate() async {
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    try {
      final settings = context.read<Settings>();
      final result = await Updater.checkForUpdate(
        settings: settings,
        force: true,
      );
      if (!mounted) return;
      if (result.hasUpdate) {
        final info = result.update!;
        final action = await showUpdateDialog(
          context,
          info,
          currentVersion: result.currentVersion,
          showDontRemind: false,
        );
        if (mounted && action.update) {
          await startAppUpdate(context, info);
        }
      } else if (result.error != null) {
        showHoboToast(context, result.error!, level: BannerLevel.warning);
      } else {
        showHoboToast(context, '当前已是最新版本（v${result.currentVersion}）');
      }
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  Future<void> _openBackupMenu(Settings settings) async {
    final blockList = context.read<BlockList>();
    final store = context.read<Store>();
    final followTags = context.read<FollowTags>();
    String buildJson() => exportBackupJson(
      settings: settings,
      blockList: blockList,
      store: store,
      followTags: followTags,
    );
    await showHoboActionSheet(
      context,
      title: '本地备份与恢复（不含 Cookie）',
      actions: [
        (
          '导出备份（复制 JSON）',
          () => copyText(context, buildJson()),
        ),
        (
          '分享备份文件 (.json)',
          () async {
            final bytes = Uint8List.fromList(utf8.encode(buildJson()));
            final ok = await SystemShare.shareBytes(
              bytes,
              filename: 'hobo_backup.json',
              mime: 'application/json',
            );
            if (!ok && mounted) {
              showHoboToast(context, '当前环境无法调起系统分享', level: BannerLevel.warning);
            }
          },
        ),
        (
          '从 JSON 恢复',
          () => _importBackupDialog(
            settings: settings,
            blockList: blockList,
            store: store,
            followTags: followTags,
          ),
        ),
      ],
    );
  }

  Future<void> _importBackupDialog({
    required Settings settings,
    required BlockList blockList,
    required Store store,
    required FollowTags followTags,
  }) async {
    final result = await showFloatingDialog<({String raw, bool overwrite})>(
      context: context,
      child: const _ImportBackupDialog(),
    );
    if (result == null || !mounted) return;
    try {
      final summary = applyBackupJson(
        result.raw,
        settings: settings,
        blockList: blockList,
        store: store,
        followTags: followTags,
        overwrite: result.overwrite,
      );
      showHoboToast(
        context,
        '${result.overwrite ? '已覆盖恢复' : '已合并导入'}：${summary.describe()}',
      );
    } on Object catch (e) {
      showHoboToast(context, '恢复失败：$e', level: BannerLevel.error);
    }
  }

  Future<void> _showDonation() async {
    await showFloatingDialog<void>(
      context: context,
      child: const _DonationDialog(),
    );
  }

  Future<void> _logout(Repo repo) async {
    final ok = await showHoboConfirm(
      context,
      title: '退出登录？',
      message: '收藏、草稿与浏览历史会保留',
      destructive: true,
      confirmText: '退出',
    );
    if (ok != true) return;
    await repo.logout();
    if (!mounted) return;
    context.read<Settings>().applyLocalMode(true);
    await repo.enterLocalMode();
    if (mounted) showHoboToast(context, '已退出登录');
  }
}

class _AccountCard extends StatelessWidget {
  const _AccountCard({
    required this.session,
    required this.onLogin,
    required this.onAccounts,
    this.onProfile,
  });

  final Session? session;
  final VoidCallback onLogin;
  final VoidCallback onAccounts;
  final VoidCallback? onProfile;

  @override
  Widget build(BuildContext context) {
    final account = _findAccount(context, session?.uid);
    final isM3 = context.isM3;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: HoboCard(
        fill: isM3 ? context.colorScheme.surfaceContainer : null,
        radius: isM3 ? M3Corner.lg : hoboCardRadius,
        onPressed: session == null ? onLogin : onAccounts,
        child: Row(
          children: [
            Avatar(url: account?.avatar ?? '', size: 48),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    session == null
                        ? '未登录'
                        : (account?.name.isNotEmpty == true
                              ? account!.name
                              : session!.uid),
                    style: AppTextStyle.headline
                        .of(context)
                        .copyWith(
                          fontSize: 17,
                          color: context.colorScheme.onSurface,
                        ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    session == null
                        ? '登录后可以关注、评论、发布'
                        : (session!.loggedIn ? '网页登录态' : '登录已过期'),
                    style: AppTextStyle.footnote
                        .of(context)
                        .copyWith(
                          fontSize: 12,
                          color: context.colorScheme.onSurfaceVariant,
                        ),
                  ),
                ],
              ),
            ),
            if (session == null)
              const GlyphIcon(Glyphs.chevronForward, size: 18)
            else
              GestureDetector(
                onTap: onProfile,
                child: Text(
                  '主页',
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(
                        fontSize: 13,
                        color: context.colorScheme.primary,
                      ),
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

/// 赞赏码：点「捐赠」后展示。
class _DonationDialog extends StatelessWidget {
  const _DonationDialog();

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: '赞赏码',
      showRim: false,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            image: true,
            label: '赞赏码',
            child: ClipRSuperellipse(
              borderRadius: BorderRadius.circular(20),
              child: Image.asset(
                'assets/donate/donate_qr.png',
                width: 260,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            '微信 / 支付宝扫一扫，感谢支持',
            style: AppTextStyle.caption1
                .of(context)
                .copyWith(color: context.colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

/// 界面圆角滑杆：0% = 直角，100% = 设计默认，150% = 更圆。
class _CornerScaleRow extends StatelessWidget {
  const _CornerScaleRow({required this.settings});

  final Settings settings;

  @override
  Widget build(BuildContext context) {
    final percent = (settings.cornerScale * 100).round();
    final caption = AppTextStyle.caption1
        .of(context)
        .copyWith(color: context.colorScheme.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '界面圆角',
                style: AppTextStyle.body
                    .of(context)
                    .copyWith(fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              Text(
                percent == 0 ? '直角' : '$percent%',
                style: AppTextStyle.subheadline
                    .of(context)
                    .copyWith(
                      color: context.colorScheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Slider(
            value: settings.cornerScale,
            min: AppCorners.minScale,
            max: AppCorners.maxScale,
            divisions: 30,
            label: percent == 0 ? '直角' : '$percent%',
            onChanged: settings.applyCornerScale,
          ),
          Row(
            children: [
              Text('直角', style: caption),
              const Spacer(),
              Text('默认', style: caption),
              const Spacer(),
              Text('更圆', style: caption),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '卡片、弹窗、面板、按钮、输入框、标签与固定底栏上沿一起缩放；'
            '头像、开关、进度这类圆形部件保持原样。',
            style: caption,
          ),
        ],
      ),
    );
  }
}

/// 热搜榜多选。
class _HotBoardDialog extends StatefulWidget {
  const _HotBoardDialog({required this.selected, required this.settings});

  final Set<HotBoard> selected;
  final Settings settings;

  @override
  State<_HotBoardDialog> createState() => _HotBoardDialogState();
}

class _HotBoardDialogState extends State<_HotBoardDialog> {
  late final Set<HotBoard> _selected = {...widget.selected};

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: '热搜榜',
      showRim: false,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('完成'),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final board in HotBoard.values)
            HoboRow(
              title: board.label,
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              trailing: Switch(
                value: _selected.contains(board),
                onChanged: (value) {
                  setState(() {
                    if (value) {
                      _selected.add(board);
                    } else {
                      _selected.remove(board);
                    }
                  });
                  widget.settings.applyHotBoards(_selected);
                },
              ),
            ),
          const SizedBox(height: 4),
          Text(
            '一个都不选时，发现页不显示热搜区块',
            style: AppTextStyle.caption1
                .of(context)
                .copyWith(
                  fontSize: 11,
                  color: context.colorScheme.onSurfaceVariant,
                ),
          ),
        ],
      ),
    );
  }
}

/// 微博页栏目管理：支持勾选显隐与拖动调整顺序。
class _FeedTabsDialog extends StatefulWidget {
  const _FeedTabsDialog({required this.options, required this.selected});

  final List<FeedTabSelection> options;
  final Set<String> selected;

  @override
  State<_FeedTabsDialog> createState() => _FeedTabsDialogState();
}

class _FeedTabsDialogState extends State<_FeedTabsDialog> {
  late final List<FeedTabSelection> _items = List<FeedTabSelection>.of(
    widget.options,
  );
  late final Set<String> _selected = {...widget.selected};
  bool _emptyHint = false;

  void _toggle(String key) {
    setState(() {
      if (!_selected.remove(key)) _selected.add(key);
      _emptyHint = false;
    });
  }

  void _reorder(int oldIndex, int newIndex) {
    setState(() {
      final moved = _items.removeAt(oldIndex);
      _items.insert(newIndex.clamp(0, _items.length), moved);
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return AlertDialog(
      title: '微博页栏目（可拖动排序）',
      showRim: false,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: () {
            if (_selected.isEmpty) {
              setState(() => _emptyHint = true);
              return;
            }
            Navigator.of(context).pop((
              visible: _selected,
              order: [for (final item in _items) item.key],
            ));
          },
          child: const Text('保存'),
        ),
      ],
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.55,
          minWidth: 260,
          maxWidth: 340,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: ReorderableList(
                shrinkWrap: true,
                itemCount: _items.length,
                onReorderItem: _reorder,
                itemBuilder: (context, index) {
                  final option = _items[index];
                  return Container(
                    key: ValueKey('tab-order-${option.key}'),
                    child: HoboRow(
                      title: option.label,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 2,
                      ),
                      leading: ReorderableDragStartListener(
                        index: index,
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: GlyphIcon(
                            HoboGlyphs.list,
                            size: 16,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      onPressed: () => _toggle(option.key),
                      trailing: Checkbox(
                        value: _selected.contains(option.key),
                        onChanged: (_) => _toggle(option.key),
                      ),
                    ),
                  );
                },
              ),
            ),
            if (_emptyHint)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '至少保留一个栏目',
                  style: AppTextStyle.caption1
                      .of(context)
                      .copyWith(color: scheme.error),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 强调色选择：预设 + 自定义十六进制。
class _AccentDialog extends StatefulWidget {
  const _AccentDialog({required this.current});

  final int current;

  @override
  State<_AccentDialog> createState() => _AccentDialogState();
}

class _AccentDialogState extends State<_AccentDialog> {
  late final TextEditingController _hex = TextEditingController(
    text: widget.current == 0 || widget.current == accentHueCycle
        ? ''
        : (widget.current & 0xFFFFFF).toRadixString(16).padLeft(6, '0'),
  );

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  void _applyCustom() {
    final clean = _hex.text.trim().replaceFirst('#', '');
    if (RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(clean)) {
      Navigator.of(context).pop(int.parse(clean, radix: 16) | 0xFF000000);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: '强调色',
      showRim: false,
      hasFields: true,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        TextButton(onPressed: _applyCustom, child: const Text('应用')),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final preset in accentPresets)
                GestureDetector(
                  onTap: () => Navigator.of(context).pop(preset.argb),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: ShapeDecoration(
                          color: preset.argb == accentHueCycle
                              ? const Color(0xFFFF8200)
                              : preset.argb == 0
                              ? const Color(0xFF0A84FF)
                              : Color(preset.argb),
                          shape: AppShape.full,
                        ),
                        child: widget.current == preset.argb
                            ? const Center(
                                child: GlyphIcon(
                                  HoboGlyphs.check,
                                  size: 18,
                                  color: Color(0xFFFFFFFF),
                                ),
                              )
                            : null,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        !hoboSupportsSystemWallpaperMonet && preset.argb == 0
                            ? '默认'
                            : preset.label,
                        style: AppTextStyle.caption1
                            .of(context)
                            .copyWith(
                              fontSize: 10,
                              color: context.colorScheme.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _hex,
            decoration: const InputDecoration(hintText: '自定义 #RRGGBB'),
            onSubmitted: (_) => _applyCustom(),
          ),
        ],
      ),
    );
  }
}

/// 评论区样式预览：渲染的就是详情页那个 [CommentTile]，样例文字和博主固定。
class _ZeroAppBar extends StatelessWidget implements PreferredSizeWidget {
  const _ZeroAppBar();

  @override
  Size get preferredSize => Size.zero;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class CommentStylePreview extends StatelessWidget {
  const CommentStylePreview({super.key, required this.style, this.spacing = 1});

  final CommentStyle style;

  /// 与滑杆同一个数值：拖到哪，下面这一楼就松/紧到哪。
  final double spacing;

  static const _author = User(id: 'preview-author', name: '深思');
  static const _comment = Comment(
    id: 'preview-comment',
    textHtml: '生命宇宙以及一切',
    user: _author,
    createdAt: '刚刚',
    likes: 42,
    replyCount: 3,
    // 带两条样例楼中楼：两种样式都该看得到这块预览，切过去一眼就能比。
    replies: [
      Comment(
        id: 'preview-reply-1',
        user: User(id: 'preview-u2', name: '刹那之夜'),
        textHtml: '这条是楼中楼回复的样例',
      ),
      Comment(
        id: 'preview-reply-2',
        user: User(id: 'preview-u3', name: '瓜哒老付'),
        textHtml: '卡片和融合都显示这一块',
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Row(
              children: [
                Text(
                  '预览',
                  style: AppTextStyle.footnote
                      .of(context, emphasized: true)
                      .copyWith(color: scheme.onSurfaceVariant),
                ),
                const SizedBox(width: 8),
                Text(
                  style.label,
                  style: AppTextStyle.caption1
                      .of(context)
                      .copyWith(color: scheme.primary),
                ),
              ],
            ),
          ),
          CommentTile(
            comment: _comment,
            authorId: _author.id,
            style: style,
            spacing: spacing,
            onOpenReplies: () {},
          ),
        ],
      ),
    );
  }
}

class _ImportBackupDialog extends StatefulWidget {
  const _ImportBackupDialog();

  @override
  State<_ImportBackupDialog> createState() => _ImportBackupDialogState();
}

class _ImportBackupDialogState extends State<_ImportBackupDialog> {
  final TextEditingController _controller = TextEditingController();
  String? _preview;
  String? _error;
  bool _overwrite = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _updatePreview(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _preview = null;
        _error = null;
      });
      return;
    }
    try {
      final parsed = parseBackupJson(trimmed);
      setState(() {
        _preview = '检测到 v${parsed.summary.version} 备份：${parsed.summary.describe()}';
        _error = null;
      });
    } on Object catch (e) {
      setState(() {
        _preview = null;
        _error = e.toString();
      });
    }
  }

  Future<void> _paste() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    if (!mounted || text.isEmpty) return;
    _controller.text = text;
    _updatePreview(text);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return AlertDialog(
      title: '从 JSON 恢复',
      showRim: false,
      hasFields: true,
      actions: [
        TextButton(onPressed: _paste, child: const Text('粘贴')),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: _preview == null
              ? null
              : () => Navigator.of(context).pop((
                  raw: _controller.text,
                  overwrite: _overwrite,
                )),
          child: const Text('恢复'),
        ),
      ],
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 260, maxWidth: 340),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _controller,
              autofocus: true,
              minLines: 4,
              maxLines: 8,
              decoration: const InputDecoration(hintText: '粘贴导出的 Hobo 备份 JSON…'),
              onChanged: _updatePreview,
            ),
            const SizedBox(height: 10),
            HoboCapsule<bool>(
              value: _overwrite,
              onChanged: (v) => setState(() => _overwrite = v),
              segments: const [(false, '合并导入'), (true, '覆盖恢复')],
            ),
            if (_preview != null) ...[
              const SizedBox(height: 8),
              Text(
                _preview!,
                style: AppTextStyle.caption1.of(context).copyWith(
                  color: scheme.primary,
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: AppTextStyle.caption1.of(context).copyWith(
                  color: scheme.error,
                ),
              ),
            ],
            const SizedBox(height: 6),
            Text(
              '仅恢复本机偏好、备注、规则、标记、收藏与草稿文字，不会触碰登录 Cookie。',
              style: AppTextStyle.caption1.of(context).copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
