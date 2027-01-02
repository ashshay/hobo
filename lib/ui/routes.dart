import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../data/block_rules.dart';
import '../data/follow_tags.dart';
import '../data/links.dart';
import '../data/models.dart';
import '../data/repo.dart';
import '../data/store.dart';
import '../data/super_topic_id.dart';
import '../data/system_share.dart';
import '../data/translator.dart';
import 'nav.dart';
import 'pages/archive_page.dart';
import 'pages/blacklist_page.dart';
import 'pages/chat_page.dart' as chat;
import 'pages/article_page.dart';
import 'pages/background_settings_page.dart';
import 'pages/community_group_page.dart';
import 'pages/compose_page.dart';
import 'pages/detail_page.dart';
import 'pages/dock_glass_settings_page.dart';
import 'pages/edit_history_page.dart';
import 'pages/edit_profile_page.dart';
import 'pages/font_settings_page.dart';
import 'pages/hot_search_page.dart';
import 'pages/image_viewer_page.dart';
import 'pages/library_pages.dart';
import 'pages/login_page.dart';
import 'pages/long_image_page.dart';
import 'pages/nearby_page.dart';
import 'pages/notice_center_page.dart';
import 'pages/onboarding_page.dart';
import 'pages/profile_page.dart';
import 'pages/relations_page.dart';
import 'pages/replies_page.dart';
import 'pages/search_page.dart';
import 'pages/settings_block_page.dart';
import 'pages/settings_browse_page.dart';
import 'pages/settings_comment_page.dart';
import 'pages/settings_data_page.dart';
import 'pages/settings_interaction_page.dart';
import 'pages/settings_layout_page.dart';
import 'pages/settings_notice_page.dart';
import 'pages/settings_palette_page.dart';
import 'pages/settings_page.dart';
import 'pages/settings_update_page.dart';
import 'pages/ui_style_settings_page.dart';
import 'pages/user_search_page.dart';
import 'pages/super_topic_hub_page.dart';
import 'pages/super_topic_page.dart';
import 'pages/super_topic_search_page.dart';
import 'pages/video_page.dart';
import 'pages/vote_page.dart';
import 'pages/web_page.dart';
import 'widgets/common.dart';
import 'widgets/copy_dialog.dart';
import 'widgets/image_actions.dart';
import 'widgets/video_actions.dart';

void openStatus(
  BuildContext context,
  Status status, {
  bool focusComments = false,
  String? focusCommentId,
  String? focusRootCommentId,
}) {
  openStatusById(
    context,
    status.id,
    status.mid,
    status: status,
    focusComments: focusComments,
    focusCommentId: focusCommentId,
    focusRootCommentId: focusRootCommentId,
  );
}

/// 打开微博详情并直接落在评论区（列表里点「评论」走这里）。
void openStatusComments(BuildContext context, Status status) =>
    openStatus(context, status, focusComments: true);

/// 打开微博详情并定位到某一条评论（消息页点评论通知走这里）。
///
/// 目标是楼中楼回复时传 [rootCommentId]：直接打开该楼层的楼中楼并定位到
/// 这条回复，不再先垫一层微博详情（返回一次就回到来源页）。
void openStatusComment(
  BuildContext context,
  Status status,
  String commentId, {
  String rootCommentId = '',
}) {
  if (rootCommentId.isNotEmpty && rootCommentId != '0') {
    openReplies(
      context,
      statusId: status.id,
      mid: status.mid,
      status: status,
      // 通知里只有回复本身，没有所属楼层的内容；先放个占位，楼中楼页
      // 自己回源把楼层评论补全。
      comment: Comment(id: rootCommentId),
      authorId: status.user?.id ?? '',
      focusReplyId: commentId,
      resolveRoot: true,
    );
    return;
  }
  openStatus(context, status, focusCommentId: commentId);
}

/// 微博详情：平板双栏时进右栏，手机整页推入。
///
/// [status] 是列表里那一条：详情页先拿它把界面铺出来，再在后台回源刷新。
/// 分栏时右栏点开就有内容，不用对着空白的右半边等接口。
void openStatusById(
  BuildContext context,
  String id,
  String mid, {
  Status? status,
  Draft? initialDraft,
  bool focusComments = false,
  String? focusCommentId,
  String? focusRootCommentId,
}) {
  if (id.isEmpty) return;
  openDetail(
    context,
    DetailPage(
      statusId: id,
      mid: mid,
      status: status,
      initialDraft: initialDraft,
      focusComments: focusComments,
      focusCommentId: focusCommentId,
      focusRootCommentId: focusRootCommentId,
    ),
    selection: id,
  );
}

void openUser(BuildContext context, User user) {
  if (user.id.isEmpty) return;
  openUserById(context, user.id);
}

void openUserById(BuildContext context, String uid) {
  if (uid.isEmpty) return;
  openDetail(context, ProfilePage(uid: uid), selection: uid);
}

void openImages(
  BuildContext context, {
  required List<Pic> pics,
  int index = 0,
  double sourceCornerRadius = AppCorner.md,
  Status? status,
  List<String> statusIds = const [],
}) {
  if (pics.isEmpty) return;
  // 有正文就给看图页底部的简略框：整组图同属一条微博时用 [status]，
  // 个人页相册那种一屏图来自很多条微博的，按张给 [statusIds]。
  final ids = statusIds.isNotEmpty
      ? statusIds
      : status == null
      ? const <String>[]
      : List<String>.filled(pics.length, status.id);
  Navigator.of(context).push<void>(
    ImageViewerRoute(
      pics: pics,
      initialIndex: index.clamp(0, pics.length - 1),
      sourceCornerRadius: sourceCornerRadius,
      status: status,
      statusIds: ids,
      onOpenStatus: ids.isEmpty
          ? null
          : (at) {
              if (status != null) {
                openStatusById(context, status.id, status.mid, status: status);
                return;
              }
              final id = at >= 0 && at < ids.length ? ids[at] : '';
              if (id.isNotEmpty) openStatusById(context, id, id);
            },
    ),
  );
}

void openVideo(BuildContext context, VideoInfo video) {
  openVideos(context, [video]);
}

/// 打开播放页并带上整条微博的视频序列：多视频微博从这里左右切、
/// 播完自动接下一段，而不是只能看第一个。
void openVideos(BuildContext context, List<VideoInfo> videos, {int index = 0}) {
  if (videos.isEmpty) return;
  final picked = videos[index.clamp(0, videos.length - 1)];
  final playable = [
    for (final video in videos)
      if (video.url.isNotEmpty) video,
  ];
  if (playable.isEmpty) return;
  final start = playable.indexOf(picked);
  pushPage(
    context,
    VideoPage(videos: playable, initialIndex: start < 0 ? 0 : start),
    // 播放页是全屏黑底、还会强制横屏，不进限宽内容列。
    capped: false,
  );
}

void openSearch(
  BuildContext context, {
  String query = '',
  bool expand = false,
  bool popOnBack = false,
}) {
  pushPage(
    context,
    SearchPage(
      initialQuery: query,
      expandSearch: expand,
      popOnBack: popOnBack,
    ),
  );
}

/// 打开完整热搜榜。选中某一条时返回它的标题，发现页拿到后直接发起搜索。
Future<String?> openHotBoard(
  BuildContext context, {
  HotBoard board = HotBoard.realtime,
}) {
  return pushPage<String>(context, HotSearchPage(initialBoard: board));
}

void openTopic(BuildContext context, String query) {
  pushPage(context, TopicPage(query: query));
}

Future<void> openSuperTopic(BuildContext context, String containerId) {
  final id = normalizedSuperTopicId(containerId) ?? containerId;
  return openDetail(context, SuperTopicScreen(containerId: id), selection: id);
}

void openSuperTopicSearch(
  BuildContext context, {
  required String containerId,
  required String title,
  String initialQuery = '',
}) {
  pushPage(
    context,
    SuperTopicSearchPage(
      containerId: containerId,
      title: title,
      initialQuery: initialQuery,
    ),
  );
}

void openSuperTopicHub(BuildContext context) {
  pushPage(context, const SuperTopicHubPage());
}

void openVote(BuildContext context, String voteId, {Status? status}) {
  openDetail(
    context,
    VotePage(voteId: voteId, status: status),
    selection: voteId,
  );
}

void openArticle(BuildContext context, ArticleCardInfo card) {
  openDetail(
    context,
    ArticlePage(card: card),
    selection: card.articleId.isNotEmpty ? card.articleId : card.url,
  );
}

void openUserSearch(BuildContext context, User user) {
  if (user.id.isEmpty) return;
  pushPage(context, UserSearchPage(user: user));
}

Future<void> openWeb(BuildContext context, String url, {String title = '网页'}) {
  if (url.isEmpty) return Future<void>.value();
  return pushPage<void>(context, WebPage(url: url, title: title));
}

void openLogin(BuildContext context, {bool addAccount = false}) {
  pushPage(context, LoginPage(addAccount: addAccount));
}

Future<bool?> openCompose(
  BuildContext context, {
  String initialText = '',
  List<String> initialImages = const [],
  int? draftTime,
  String? editStatusId,
  String? editStatusMid,
}) {
  final repo = context.read<Repo>();
  if (!repo.hasSession()) {
    showHoboToast(context, '纯本地模式不能发微博，登录后可用', level: BannerLevel.warning);
    openLogin(context);
    return Future<bool?>.value();
  }
  return pushPage<bool>(
    context,
    ComposePage(
      initialText: initialText,
      initialImages: initialImages,
      draftTime: draftTime,
      editStatusId: editStatusId,
      editStatusMid: editStatusMid,
    ),
  );
}

void openSettings(BuildContext context) {
  pushPage(context, SettingsPage());
}

void openUiStyleSettings(BuildContext context) {
  pushPage(context, const UiStyleSettingsPage());
}

Future<void> openV2Onboarding(BuildContext context) =>
    pushPage<void>(context, const OnboardingPage(isModal: true), capped: false);

void openNoticeCenter(BuildContext context) {
  pushPage(context, const NoticeCenterPage());
}

void openFontSettings(BuildContext context) {
  pushPage(context, const FontSettingsPage());
}

void openDockGlassSettings(BuildContext context) {
  pushPage(context, const DockGlassSettingsPage(), dragBack: false);
}

void openSettingsPalette(BuildContext context) {
  pushPage(context, const SettingsPalettePage(), dragBack: false);
}

void openBackgroundSettings(BuildContext context) {
  pushPage(context, const BackgroundSettingsPage(), dragBack: false);
}

void openBlockSettings(BuildContext context) {
  pushPage(context, const SettingsBlockPage());
}

void openSettingsLayout(BuildContext context) {
  pushPage(context, const SettingsLayoutPage());
}

void openSettingsBrowse(BuildContext context) {
  pushPage(context, const SettingsBrowsePage());
}

void openSettingsComment(BuildContext context) {
  pushPage(context, const SettingsCommentPage());
}

void openSettingsInteraction(BuildContext context) {
  pushPage(context, const SettingsInteractionPage());
}

void openSettingsNotice(BuildContext context) {
  pushPage(context, const SettingsNoticePage());
}

void openSettingsData(BuildContext context) {
  pushPage(context, const SettingsDataPage());
}

void openSettingsUpdate(BuildContext context) {
  pushPage(context, const SettingsUpdatePage());
}

Future<bool?> openEditProfile(BuildContext context, User user) {
  return pushPage<bool>(context, EditProfilePage(user: user));
}

void openLongImage(BuildContext context, Status status) {
  pushPage(context, LongImagePage(status: status));
}

/// 评论长图：`LongImagePage` 的评论模式。
///
/// [status] 是评论所属的原微博；调用方已知就直用，没有时按 [statusId]
/// （缺省再取 `comment.status?.id`）回源拉取。原微博拿不到就不进页面，
/// 直接提示失败——评论 id 不能当作二维码/分享链接。
Future<void> openCommentLongImage(
  BuildContext context,
  Comment comment, {
  Status? status,
  String? statusId,
}) async {
  var original = status ?? comment.status;
  final id = (statusId != null && statusId.trim().isNotEmpty)
      ? statusId.trim()
      : (original?.id ?? comment.status?.id ?? '');
  if (original == null) {
    if (id.isNotEmpty) {
      try {
        original = await context.read<Repo>().detail(id);
      } on Object {
        original = null;
      }
    }
    if (!context.mounted) return;
    if (original == null) {
      showHoboToast(context, '原微博加载失败，暂时无法生成图片', level: BannerLevel.error);
      return;
    }
  }
  pushPage(context, LongImagePage(status: original, comment: comment));
}

void openAccounts(BuildContext context) {
  pushPage(context, AccountsPage());
}

void openFavorites(BuildContext context) {
  pushPage(context, FavoritesPage());
}

void openHistory(BuildContext context) {
  pushPage(context, HistoryPage());
}

void openDrafts(BuildContext context) {
  pushPage(context, DraftsPage());
}

void openAbout(BuildContext context) {
  pushPage(context, AboutPage());
}

void openCommunityGroup(BuildContext context) {
  pushPage(context, const CommunityGroupPage());
}

void openNearby(BuildContext context) {
  pushPage(context, NearbyPage());
}

void openNearbyCities(BuildContext context) {
  pushPage(context, NearbyCitiesPage());
}

void openChat(
  BuildContext context, {
  required String uid,
  required String gid,
  required String name,
  String avatar = '',
  String initialDraft = '',
}) {
  pushPage(
    context,
    chat.ChatPage(
      uid: uid,
      gid: gid,
      name: name,
      avatar: avatar,
      initialDraft: initialDraft,
    ),
  );
}

void openRelations(
  BuildContext context, {
  required String uid,
  required String name,
  required RelationKind kind,
}) {
  pushPage(context, RelationsPage(uid: uid, name: name, kind: kind));
}

void openCommonFollows(
  BuildContext context, {
  required String uid,
  required String name,
}) {
  pushPage(
    context,
    RelationsPage(
      uid: uid,
      name: name,
      kind: RelationKind.following,
      commonOnly: true,
    ),
  );
}

void openBlacklist(BuildContext context) {
  pushPage(context, const BlacklistPage());
}

void openArchiveStatus(BuildContext context, Status status) {
  pushPage(context, ArchiveExportPage(singleStatus: status, title: '导出单条归档'));
}

void openBatchArchive(
  BuildContext context, {
  required String title,
  required List<Status> statuses,
}) {
  pushPage(context, ArchiveExportPage(title: title, batchStatuses: statuses));
}

/// 按层展示多层转发链（`我的评价//@A: ... //@B: ...`），支持点击进主页与单层复制。
Future<void> showRepostChainSheet(BuildContext context, Status status) async {
  final chain = parseRepostChain(status);
  await showSheet<void>(
    context: context,
    builder: (ctx) => SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 520),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '转发链（共 ${chain.length} 层）',
                style: AppTextStyle.title3
                    .of(ctx)
                    .copyWith(
                      fontWeight: FontWeight.w700,
                      color: ctx.colorScheme.onSurface,
                    ),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: chain.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, index) {
                    final entry = chain[index];
                    return HoboCard(
                      padding: const EdgeInsets.all(12),
                      onPressed: () =>
                          copyText(context, '@${entry.author}：${entry.text}'),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${entry.isOriginal ? '原博' : (entry.isCurrent ? '当前' : '第 ${index + 1} 层')} · @${entry.author}',
                            style: AppTextStyle.caption1
                                .of(ctx)
                                .copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: entry.isOriginal
                                      ? ctx.colorScheme.primary
                                      : ctx.colorScheme.onSurfaceVariant,
                                ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            entry.text,
                            style: AppTextStyle.body
                                .of(ctx)
                                .copyWith(
                                  fontSize: 14,
                                  color: ctx.colorScheme.onSurface,
                                ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// 将一条微博直接通过私信分享给好友。
Future<void> showShareStatusToDmSheet(
  BuildContext context,
  Status status,
) async {
  final repo = context.read<Repo>();
  if (!repo.hasSession()) {
    showHoboToast(context, '登录后可将微博转发给私信好友', level: BannerLevel.warning);
    return;
  }
  final friends = repo.matchFollowedUsersLocally('', limit: 0);
  final conversations = await repo
      .messages(1)
      .catchError((_) => const <MessageItem>[]);
  if (!context.mounted) return;
  final targets = <(String uid, String name, String avatar)>[
    for (final c in conversations)
      if (c.gid.isEmpty && (c.user?.id.isNotEmpty ?? false))
        (c.user!.id, c.user!.name, c.user!.avatar),
    for (final u in friends)
      if (u.id.isNotEmpty) (u.id, u.name, u.avatar),
  ];
  if (targets.isEmpty) {
    final uidInput = await showHoboInputDialog(
      context,
      title: '发给私信好友',
      hint: '输入对方 UID',
    );
    if (uidInput == null || uidInput.trim().isEmpty || !context.mounted) return;
    try {
      await repo.shareStatusToDm(uidInput.trim(), status);
      if (context.mounted) showHoboToast(context, '已通过私信发送');
    } on Object catch (e) {
      if (context.mounted) {
        showHoboToast(context, '发送失败：$e', level: BannerLevel.error);
      }
    }
    return;
  }
  final picked = await showHoboChoices<int>(
    context,
    title: '选择私信好友',
    choices: [
      for (var i = 0; i < targets.length; i++)
        HoboChoice(
          value: i,
          label: targets[i].$2.isEmpty ? targets[i].$1 : targets[i].$2,
          subtitle: 'UID ${targets[i].$1}',
        ),
    ],
  );
  if (picked == null || !context.mounted) return;
  final target = targets[picked];
  try {
    await repo.shareStatusToDm(target.$1, status);
    if (context.mounted) showHoboToast(context, '已转发给 ${target.$2}');
  } on Object catch (e) {
    if (context.mounted) {
      showHoboToast(context, '发送失败：$e', level: BannerLevel.error);
    }
  }
}

void openEditHistory(BuildContext context, String mid) {
  if (mid.isEmpty) return;
  pushPage(context, EditHistoryPage(mid: mid));
}

void openStatusEditHistory(BuildContext context, Status status) {
  openEditHistory(context, status.mid.isNotEmpty ? status.mid : status.id);
}

/// 「共 N 条回复」：展开这一层的全部回复。
void openReplies(
  BuildContext context, {
  required String statusId,
  required String mid,
  required Comment comment,
  Status? status,
  String authorId = '',
  String? focusReplyId,
  bool resolveRoot = false,
}) {
  openDetail(
    context,
    RepliesPage(
      statusId: statusId,
      mid: mid,
      comment: comment,
      status: status,
      authorId: authorId,
      focusReplyId: focusReplyId,
      resolveRoot: resolveRoot,
    ),
    selection: comment.id,
  );
}

void copyText(BuildContext context, String text) {
  Clipboard.setData(ClipboardData(text: text));
  showHoboToast(context, '已复制');
}

/// 一条微博可复制的正文：正文 + 转发的原文，和官方「复制」拼出来的一致。
String statusCopyText(Status status) {
  final body = status.plainText.trim();
  final retweeted = status.retweeted;
  if (retweeted == null) return body;
  final name = retweeted.user?.name ?? '';
  final quoted = retweeted.plainText.trim();
  final line = name.isEmpty ? quoted : '//@$name：$quoted';
  return [body, line].where((part) => part.isNotEmpty).join('\n\n');
}

/// 评论的长按菜单：回复、图片分享、复制（可框选）、删除（自己的评论）、屏蔽该用户。
Future<void> showCommentActions(
  BuildContext context,
  Comment comment, {
  VoidCallback? onReply,
  bool isOwn = false,
  VoidCallback? onDelete,
  Status? status,
  String? statusId,
}) async {
  final user = comment.user;
  final name = user?.name ?? '';
  BlockList? blockList;
  try {
    blockList = context.read<BlockList>();
  } on Object {
    blockList = null;
  }
  final blocked =
      blockList != null && user != null && blockList.isUserBlocked(user.id);
  await showHoboActionSheet(
    context,
    title: name.isEmpty ? '评论' : '@$name',
    actions: [
      if (onReply != null) ('回复', onReply),
      (
        '图片分享',
        () => unawaited(
          openCommentLongImage(
            context,
            comment,
            status: status,
            statusId: statusId,
          ),
        ),
      ),
      ('复制评论', () => showHoboCopyDialog(context, comment.plainText)),
      if (isOwn && onDelete != null) ('删除评论', onDelete),
      if (!isOwn && blockList != null && user != null && user.id.isNotEmpty)
        (
          blocked ? '取消屏蔽该用户' : '屏蔽该用户',
          () {
            final nowBlocked = blockList!.toggleBlockUser(user);
            showHoboToast(context, nowBlocked ? '已屏蔽 @$name' : '已取消屏蔽');
          },
        ),
    ],
  );
}

/// 正文里的链接最终该进哪个页面。
Future<void> handleLink(
  BuildContext context,
  String raw, {
  int depth = 0,
}) async {
  var url = raw.trim();
  if (url.isEmpty) return;
  url = unwrapSinaUrl(url) ?? url;
  final resolved = resolveWeiboLink(url) ?? url;
  final repo = context.read<Repo>();

  final superTopic = superTopicId(resolved);
  if (superTopic != null) {
    openSuperTopic(context, superTopic);
    return;
  }
  final statusId = weiboStatusId(resolved);
  if (statusId != null) {
    openStatusById(context, statusId, statusId);
    return;
  }
  final uid = weiboUserId(resolved);
  if (uid != null) {
    openUserById(context, uid);
    return;
  }
  final mention =
      weiboMentionName(resolved) ??
      (url.startsWith('@') && url.length > 1 ? url.substring(1).trim() : null);
  if (mention != null && mention.isNotEmpty) {
    String? found;
    try {
      found = await repo.uidForName(mention);
    } on Object {
      found = null;
    }
    if (context.mounted) {
      if (found != null && found.isNotEmpty) {
        openUserById(context, found);
      } else {
        openSearch(context, query: '@$mention');
      }
    }
    return;
  }
  final topic = weiboTopicQuery(resolved);
  if (topic != null) {
    openTopic(context, topic);
    return;
  }
  final voteId = extractVoteId(resolved);
  if (voteId != null) {
    openVote(context, voteId);
    return;
  }
  if (isImageLink(resolved)) {
    openImages(
      context,
      pics: [Pic(thumb: resolved, large: resolved)],
    );
    return;
  }
  if (isVideoLink(resolved)) {
    openVideo(context, VideoInfo(title: '', cover: '', url: resolved));
    return;
  }
  if (isWeiboShortLink(resolved) && depth < 3) {
    final target = await repo.resolveShortUrl(resolved);
    if (context.mounted) {
      if (target != resolved) {
        await handleLink(context, target, depth: depth + 1);
      } else {
        openWeb(context, resolved);
      }
    }
    return;
  }
  if (context.mounted) openWeb(context, resolved);
}

/// 微博卡片的「更多」：收藏、复制、编辑记录、标记、删除。
Future<void> showStatusActions(BuildContext context, Status status) async {
  final repo = context.read<Repo>();
  final tags = context.read<FollowTags>();
  final store = context.read<Store>();
  final favorited = repo.isFavorited(status.id) || status.favorited;
  final own =
      repo.session?.uid.isNotEmpty == true &&
      repo.session?.uid == status.user?.id;
  final tag = tags.tagOf(status.user?.id ?? '');
  final actions = <(String, VoidCallback)>[
    (
      favorited ? '取消收藏' : '收藏',
      () async {
        // 本机立刻生效；登录态下顺带写一次微博收藏夹，写失败只提示不回滚。
        final result = await repo.toggleFavorite(status);
        if (!context.mounted) return;
        final label = result.favorited ? '已收藏' : '已取消收藏';
        final error = result.syncError;
        showHoboToast(
          context,
          error == null ? label : '$label，微博收藏失败：$error',
          level: error == null ? BannerLevel.info : BannerLevel.warning,
        );
      },
    ),
    ('复制正文', () => showHoboCopyDialog(context, statusCopyText(status))),
    ('复制链接', () => copyText(context, 'https://m.weibo.cn/detail/${status.id}')),
    (
      '分享微博',
      () => unawaited(() async {
        final link = 'https://m.weibo.cn/detail/${status.id}';
        final text = statusCopyText(status);
        final payload = text.isEmpty ? link : '$text\n$link';
        final ok = await SystemShare.shareText(payload);
        if (!ok && context.mounted) {
          showHoboToast(context, '当前环境无法调起系统分享', level: BannerLevel.warning);
        }
      }()),
    ),
    ('生成长图', () => openLongImage(context, status)),
    ('导出离线归档', () => openArchiveStatus(context, status)),
    ('发给私信好友', () => unawaited(showShareStatusToDmSheet(context, status))),
    (
      '一键快转',
      () => unawaited(() async {
        try {
          await repo.fastRepost(status.id, status.mid);
          if (context.mounted) showHoboToast(context, '已快转');
        } on Object catch (e) {
          if (context.mounted) {
            showHoboToast(context, '快转失败：$e', level: BannerLevel.error);
          }
        }
      }()),
    ),
    if (status.retweeted != null || status.plainText.contains('//@'))
      ('按层查看转发链', () => unawaited(showRepostChainSheet(context, status))),
    (
      '翻译正文',
      () => unawaited(() async {
        try {
          final translated = await Translator.translate(
            status.plainText,
            repo: repo,
            settings: context.read(),
          );
          if (!context.mounted) return;
          showHoboCopyDialog(context, translated);
        } on Object catch (e) {
          if (context.mounted) {
            showHoboToast(
              context,
              '翻译失败：$e（可在设置配置翻译端点）',
              level: BannerLevel.warning,
            );
          }
        }
      }()),
    ),
    if (status.pics.length > 1)
      (
        '一键保存所有图片（${status.pics.length} 张）',
        () => unawaited(saveAllImagesToGallery(context, status.pics)),
      )
    else if (status.pics.length == 1)
      ('保存图片', () => unawaited(saveAllImagesToGallery(context, status.pics)))
    else if ((status.retweeted?.pics.length ?? 0) > 1)
      (
        '一键保存原博所有图片（${status.retweeted!.pics.length} 张）',
        () =>
            unawaited(saveAllImagesToGallery(context, status.retweeted!.pics)),
      )
    else if (status.retweeted?.pics.length == 1)
      (
        '保存原博图片',
        () =>
            unawaited(saveAllImagesToGallery(context, status.retweeted!.pics)),
      ),
    if (status.videos.length > 1)
      (
        '一键保存全部视频（${status.videos.length} 个）',
        () => unawaited(saveAllVideosToGallery(context, status.videos)),
      )
    else if (status.videos.length == 1)
      ('保存视频', () => unawaited(saveAllVideosToGallery(context, status.videos)))
    else if ((status.retweeted?.videos.length ?? 0) > 1)
      (
        '一键保存原博全部视频（${status.retweeted!.videos.length} 个）',
        () => unawaited(
          saveAllVideosToGallery(context, status.retweeted!.videos),
        ),
      )
    else if (status.retweeted?.videos.length == 1)
      (
        '保存原博视频',
        () => unawaited(
          saveAllVideosToGallery(context, status.retweeted!.videos),
        ),
      ),
    if (status.isEdited)
      ('查看编辑历史', () => openStatusEditHistory(context, status))
    else if (status.retweeted?.isEdited == true)
      ('查看原博编辑历史', () => openStatusEditHistory(context, status.retweeted!)),
    if (status.user != null && status.user!.id.isNotEmpty)
      (
        tag == FollowTag.special ? '取消特别关注' : '标记特别关注',
        () {
          final nextTag = tag == FollowTag.special ? null : FollowTag.special;
          tags.set(status.user!.id, nextTag);
          if (nextTag == null) {
            repo.removeTaggedUser(status.user!.id);
          } else {
            repo.rememberTaggedUser(status.user!);
          }
          showHoboToast(
            context,
            tag == FollowTag.special ? '已取消特别关注' : '已标记特别关注',
          );
        },
      ),
    if (status.user != null && status.user!.id.isNotEmpty && !own)
      (
        () {
          try {
            return context.read<BlockList>().isUserBlocked(status.user!.id)
                ? '取消屏蔽该用户'
                : '屏蔽该用户';
          } on Object {
            return '屏蔽该用户';
          }
        }(),
        () {
          try {
            final nowBlocked = context.read<BlockList>().toggleBlockUser(
              status.user!,
            );
            showHoboToast(
              context,
              nowBlocked ? '已屏蔽 @${status.user!.name}' : '已取消屏蔽',
            );
          } on Object {
            // 测试环境未提供 BlockList 时忽略。
          }
        },
      ),
    if (status.user != null && status.user!.id.isNotEmpty && !own)
      (
        () {
          try {
            return context.read<BlockList>().isUserNoRetweet(status.user!.id)
                ? '恢复看 TA 的转发'
                : '不看 TA 的转发';
          } on Object {
            return '不看 TA 的转发';
          }
        }(),
        () {
          try {
            final nowHidden = context.read<BlockList>().toggleNoRetweetUser(
              status.user!,
            );
            showHoboToast(
              context,
              nowHidden ? '已隐藏 @${status.user!.name} 的转发' : '已恢复显示其转发',
            );
          } on Object {
            // 测试环境未提供 BlockList 时忽略。
          }
        },
      ),
    if (own) ...[
      (
        '编辑微博',
        () => unawaited(
          openCompose(
            context,
            initialText: status.plainText,
            editStatusId: status.id,
            editStatusMid: status.mid,
          ),
        ),
      ),
      (
        status.isTop ? '取消置顶' : '置顶微博',
        () => unawaited(() async {
          try {
            await repo.setStatusTop(status.id, top: !status.isTop);
            if (context.mounted) {
              showHoboToast(context, status.isTop ? '已取消置顶' : '已置顶');
            }
          } on Object catch (e) {
            if (context.mounted) {
              showHoboToast(context, e.toString(), level: BannerLevel.error);
            }
          }
        }()),
      ),
      (
        '修改可见范围',
        () => unawaited(() async {
          final picked = await showHoboChoices<int>(
            context,
            title: '修改可见范围',
            choices: const [
              HoboChoice(value: 0, label: '公开'),
              HoboChoice(value: 6, label: '好友圈'),
              HoboChoice(value: 10, label: '仅粉丝'),
              HoboChoice(value: 1, label: '仅自己'),
            ],
          );
          if (picked == null || !context.mounted) return;
          try {
            await repo.modifyStatusVisibility(status.id, picked);
            if (context.mounted) showHoboToast(context, '已修改可见范围');
          } on Object catch (e) {
            if (context.mounted) {
              showHoboToast(context, e.toString(), level: BannerLevel.error);
            }
          }
        }()),
      ),
      (
        '修改评论权限',
        () => unawaited(() async {
          final picked = await showHoboChoices<int>(
            context,
            title: '修改评论权限',
            choices: const [
              HoboChoice(value: 0, label: '所有人可评论'),
              HoboChoice(value: 1, label: '仅我关注的人'),
              HoboChoice(value: 2, label: '仅粉丝'),
              HoboChoice(value: 3, label: '关闭评论'),
            ],
          );
          if (picked == null || !context.mounted) return;
          try {
            await repo.setCommentPermission(status.id, picked);
            if (context.mounted) showHoboToast(context, '已修改评论权限');
          } on Object catch (e) {
            if (context.mounted) {
              showHoboToast(context, e.toString(), level: BannerLevel.error);
            }
          }
        }()),
      ),
      (
        '删除这条微博',
        () async {
          final ok = await showHoboConfirm(
            context,
            title: '删除这条微博？',
            destructive: true,
            confirmText: '删除',
          );
          if (ok != true) return;
          if (!context.mounted) return;
          try {
            await repo.deleteStatus(status.id, mid: status.mid);
            if (context.mounted) showHoboToast(context, '已删除');
          } on Object catch (e) {
            if (context.mounted) {
              showHoboToast(context, e.toString(), level: BannerLevel.error);
            }
          }
        },
      ),
    ],
    if (store.isFavorite(status.id))
      (
        '移出本地收藏',
        () {
          store.removeFavorite(status.id);
          showHoboToast(context, '已移出收藏');
        },
      ),
  ];
  await showHoboActionSheet(context, title: '更多操作', actions: actions);
}
