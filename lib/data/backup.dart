import 'dart:convert';

import 'package:prism_ui/prism_ui.dart';

import 'block_rules.dart';
import 'follow_tags.dart';
import 'font_scale.dart';
import 'models.dart';
import 'settings.dart';
import 'store.dart';

const String backupSchemaId = 'hobo-backup';
const int backupSchemaVersion = 1;

/// 解析后的本地备份预览摘要。
class BackupSummary {
  const BackupSummary({
    required this.version,
    required this.exportedAt,
    required this.settingsCount,
    required this.remarksCount,
    required this.blockRulesCount,
    required this.followTagsCount,
    required this.favoritesCount,
    required this.draftsCount,
  });

  final int version;
  final int exportedAt;
  final int settingsCount;
  final int remarksCount;
  final int blockRulesCount;
  final int followTagsCount;
  final int favoritesCount;
  final int draftsCount;

  String describe() {
    final parts = <String>[
      if (settingsCount > 0) '$settingsCount 项设置',
      if (remarksCount > 0) '$remarksCount 条备注',
      if (blockRulesCount > 0) '$blockRulesCount 条屏蔽规则',
      if (followTagsCount > 0) '$followTagsCount 个关注标记',
      if (favoritesCount > 0) '$favoritesCount 条收藏',
      if (draftsCount > 0) '$draftsCount 条草稿',
    ];
    return parts.isEmpty ? '空备份' : parts.join('、');
  }
}

class ParsedBackup {
  const ParsedBackup({
    required this.summary,
    required this.settings,
    required this.userRemarks,
    required this.blockRules,
    required this.followTags,
    required this.favorites,
    required this.drafts,
  });

  final BackupSummary summary;
  final Map<String, Object?> settings;
  final Map<String, String> userRemarks;
  final List<BlockRule> blockRules;
  final Map<String, FollowTag> followTags;
  final List<Status> favorites;
  final List<Draft> drafts;
}

/// 导出版本化本地 JSON 备份（严格不包含登录 Cookie、Session、账号令牌或本地图片路径）。
String exportBackupJson({
  required Settings settings,
  required BlockList blockList,
  required Store store,
  required FollowTags followTags,
}) {
  final settingsMap = <String, Object?>{
    'dark_mode': settings.darkMode,
    'ui_style': settings.uiStyle.index,
    'pure_black': settings.pureBlack,
    'contrast_level': settings.contrastLevel.index,
    'color_style': settings.colorStyle.index,
    'm3_color_style': settings.m3ColorStyle.index,
    'accent_color': settings.accentColor,
    'accent_palette': settings.accentPalette,
    'blur_effects': settings.blurEffects,
    'liquid_glass': settings.liquidGlass.index,
    'dock_glass_style': settings.dockGlassStyle.index,
    'dock_frost_amount': settings.dockFrostAmount,
    'dock_refraction_amount': settings.dockRefractionAmount,
    'dock_layout': settings.dockLayout.index,
    'corner_scale': settings.cornerScale,
    'reduce_motion': settings.reduceMotion,
    'top_bar_glass_edge': settings.topBarGlassEdge,
    'auto_hide_bars': settings.autoHideBars,
    'auto_hide_bottom_bar': settings.autoHideBottomBar,
    'keep_top_bar': settings.keepTopBar,
    'font_scale': settings.fontScale,
    'font_weight_delta': settings.fontWeightDelta,
    'line_height_scale': settings.lineHeightScale,
    'font_tuning': isDefaultFontTuning(settings.fontTuning)
        ? ''
        : encodeFontTuning(settings.fontTuning),
    'comment_style': settings.commentStyle.key,
    'comment_spacing': settings.commentSpacing,
    'status_side_padding': settings.statusSidePadding,
    'default_comment_sort': settings.defaultCommentSort.name,
    'tablet_layout': settings.tabletLayout.index,
    'confirm_like': settings.confirmLike,
    'favorite_sync': settings.favoriteSync,
    'confirm_exit': settings.confirmExit,
    'quick_switch_account': settings.quickSwitchAccount,
    'profile_tab_avatar': settings.profileTabAvatar,
    'show_compose_fab': settings.showComposeFab,
    'clipboard_detect': settings.clipboardDetect,
    'notify_comments': settings.notifyComments,
    'notify_likes': settings.notifyLikes,
    'notify_banner': settings.notifyBanner,
    'notify_interval': settings.notifyInterval.minutes,
    'monet_color_enabled': settings.monetColorEnabled,
    'reverse_browse': settings.reverseBrowse,
    'image_browse_quality': settings.imageBrowseQuality.key,
    'data_saver_mode': settings.dataSaverMode.key,
    'data_saver_hide_images': settings.dataSaverHideImages,
    'video_speed': settings.videoSpeed.rate,
    'video_quality_pref': settings.videoQualityPref,
    'enable_block': settings.enableBlock,
    'block_video_status': settings.blockVideoStatus,
    'block_retweet_status': settings.blockRetweetStatus,
    'block_promo_links': settings.blockPromoLinks,
    'predictive_back': settings.predictiveBack,
    'auto_check_update': settings.autoCheckUpdate,
    'hot_boards': settings.hotBoards.map((b) => b.filterType).join(','),
    if (settings.visibleFeedTabs != null)
      'visible_feed_tabs': settings.visibleFeedTabs!.toList(),
    if (settings.feedTabOrder != null)
      'feed_tab_order': settings.feedTabOrder!,
  };

  final payload = <String, Object?>{
    'schema': backupSchemaId,
    'version': backupSchemaVersion,
    'exported_at': DateTime.now().millisecondsSinceEpoch,
    'settings': settingsMap,
    'user_remarks': settings.allUserRemarks,
    'block_rules': [for (final r in blockList.rules) r.toJson()],
    'follow_tags': {
      for (final e in followTags.all.entries) e.key: e.value.key,
    },
    'favorites': [for (final s in store.favorites()) s.toJson()],
    'drafts': [
      for (final d in store.drafts())
        if (d.text.trim().isNotEmpty)
          {
            'text': d.text,
            'time': d.time,
            if (d.kind != DraftKind.compose) 'kind': d.kind.name,
            if (d.draftKey.isNotEmpty) 'draftKey': d.draftKey,
            if (d.targetId.isNotEmpty) 'targetId': d.targetId,
            if (d.targetMid.isNotEmpty) 'targetMid': d.targetMid,
            if (d.targetParentId.isNotEmpty) 'targetParentId': d.targetParentId,
            if (d.targetGid.isNotEmpty) 'targetGid': d.targetGid,
            if (d.targetName.isNotEmpty) 'targetName': d.targetName,
            if (d.targetAvatar.isNotEmpty) 'targetAvatar': d.targetAvatar,
            if (d.targetSnippet.isNotEmpty) 'targetSnippet': d.targetSnippet,
            if (d.alsoForwardOrComment) 'alsoForwardOrComment': true,
          },
    ],
  };

  return const JsonEncoder.withIndent('  ').convert(payload);
}

/// 校验并解析本地备份 JSON；版本过高或结构损坏时抛 [FormatException]。
ParsedBackup parseBackupJson(String raw) {
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException catch (e) {
    throw FormatException('JSON 格式错误：${e.message}');
  }
  if (decoded is! Map) {
    throw const FormatException('无法识别的备份格式：根节点必须是对象');
  }
  if (decoded['schema']?.toString() != backupSchemaId) {
    throw const FormatException('这不是 Hobo 本地备份文件');
  }
  final version = decoded['version'];
  if (version is! int || version < 1) {
    throw const FormatException('备份版本号无效');
  }
  if (version > backupSchemaVersion) {
    throw FormatException('备份版本 v$version 高于当前应用支持范围（v$backupSchemaVersion）');
  }

  final rawSettings = decoded['settings'];
  final settingsMap = <String, Object?>{};
  if (rawSettings is Map) {
    for (final entry in rawSettings.entries) {
      settingsMap[entry.key.toString()] = entry.value;
    }
  }

  final remarks = <String, String>{};
  final rawRemarks = decoded['user_remarks'];
  if (rawRemarks is Map) {
    for (final entry in rawRemarks.entries) {
      final uid = entry.key.toString().trim();
      final val = entry.value?.toString().trim() ?? '';
      if (uid.isNotEmpty && val.isNotEmpty) remarks[uid] = val;
    }
  }

  final rules = <BlockRule>[];
  final rawRules = decoded['block_rules'];
  if (rawRules is List) {
    for (final item in rawRules) {
      if (item is! Map) continue;
      final rule = BlockRule.fromJson({
        for (final e in item.entries) e.key.toString(): e.value,
      });
      if (rule.value.trim().isEmpty) continue;
      if (rule.type == BlockRuleType.keyword &&
          rule.isRegex &&
          validateBlockRegex(rule.value) != null) {
        continue;
      }
      rules.add(rule);
    }
  }

  final tags = <String, FollowTag>{};
  final rawTags = decoded['follow_tags'];
  if (rawTags is Map) {
    for (final entry in rawTags.entries) {
      final uid = entry.key.toString().trim();
      final tag = FollowTag.of(entry.value?.toString());
      if (uid.isNotEmpty && tag != null) tags[uid] = tag;
    }
  }

  final favorites = <Status>[];
  final rawFavs = decoded['favorites'];
  if (rawFavs is List) {
    for (final item in rawFavs) {
      if (item is! Map) continue;
      final status = Status.from({
        for (final e in item.entries) e.key.toString(): e.value,
      });
      if (status != null) favorites.add(status);
    }
  }

  final drafts = <Draft>[];
  final rawDrafts = decoded['drafts'];
  if (rawDrafts is List) {
    for (final item in rawDrafts) {
      if (item is! Map) continue;
      final map = {for (final e in item.entries) e.key.toString(): e.value};
      final text = map['text']?.toString() ?? '';
      if (text.trim().isEmpty) continue;
      final rawTime = map['time'];
      final time = rawTime is int
          ? rawTime
          : (rawTime is num ? rawTime.toInt() : 0);
      drafts.add(
        Draft(
          text,
          time,
          kind: DraftKind.fromName(map['kind']?.toString()),
          draftKey: map['draftKey']?.toString() ?? '',
          targetId: map['targetId']?.toString() ?? '',
          targetMid: map['targetMid']?.toString() ?? '',
          targetParentId: map['targetParentId']?.toString() ?? '',
          targetGid: map['targetGid']?.toString() ?? '',
          targetName: map['targetName']?.toString() ?? '',
          targetAvatar: map['targetAvatar']?.toString() ?? '',
          targetSnippet: map['targetSnippet']?.toString() ?? '',
          alsoForwardOrComment: map['alsoForwardOrComment'] == true,
        ),
      );
    }
  }

  final rawExported = decoded['exported_at'];
  final exportedAt = rawExported is int
      ? rawExported
      : (rawExported is num ? rawExported.toInt() : 0);

  return ParsedBackup(
    summary: BackupSummary(
      version: version,
      exportedAt: exportedAt,
      settingsCount: settingsMap.length,
      remarksCount: remarks.length,
      blockRulesCount: rules.length,
      followTagsCount: tags.length,
      favoritesCount: favorites.length,
      draftsCount: drafts.length,
    ),
    settings: settingsMap,
    userRemarks: remarks,
    blockRules: rules,
    followTags: tags,
    favorites: favorites,
    drafts: drafts,
  );
}

/// 应用已解析的备份数据；默认合并模式，[overwrite] 为 true 时覆盖对应集合。
/// 显式忽略任何未知键与敏感凭证字段。
BackupSummary applyBackupJson(
  String raw, {
  required Settings settings,
  required BlockList blockList,
  required Store store,
  required FollowTags followTags,
  bool overwrite = false,
}) {
  final parsed = parseBackupJson(raw);
  _applySettingsMap(settings, parsed.settings);
  if (overwrite) {
    settings.replaceUserRemarks(parsed.userRemarks);
    blockList.replaceAllRules([
      for (var i = 0; i < parsed.blockRules.length; i++)
        parsed.blockRules[i].copyWith(id: i + 1),
    ]);
    followTags.replaceAll(parsed.followTags);
    store.replaceFavorites(parsed.favorites);
    store.replaceDrafts(parsed.drafts);
  } else {
    settings.mergeUserRemarks(parsed.userRemarks);
    if (parsed.blockRules.isNotEmpty) {
      blockList.importRulesJson(
        jsonEncode([for (final r in parsed.blockRules) r.toJson()]),
        replace: false,
      );
    }
    followTags.mergeAll(parsed.followTags);
    store.addFavorites(parsed.favorites);
    store.mergeDrafts(parsed.drafts);
  }
  return parsed.summary;
}

void _applySettingsMap(Settings s, Map<String, Object?> m) {
  void onInt(String k, void Function(int) apply) {
    final v = m[k];
    if (v is num && v.isFinite) apply(v.toInt());
  }

  void onEnum<T>(String k, List<T> values, void Function(T) apply) =>
      onInt(k, (i) {
        if (i >= 0 && i < values.length) apply(values[i]);
      });

  void onDbl(String k, void Function(double) apply) {
    final v = m[k];
    if (v is num && v.isFinite) apply(v.toDouble());
  }

  void onBool(String k, void Function(bool) apply) {
    final v = m[k];
    if (v is bool) apply(v);
  }

  void onStr(String k, void Function(String) apply) {
    final v = m[k];
    if (v is String) apply(v);
  }

  void onList(String k, void Function(List<String>) apply) {
    final v = m[k];
    if (v is List) apply([for (final e in v) if (e is String) e]);
  }

  onInt('dark_mode', s.applyDarkMode);
  onInt('ui_style', (v) => s.applyUiStyle(UiStyle.fromIndex(v)));
  onBool('pure_black', s.applyPureBlack);
  onInt('contrast_level', (v) => s.applyContrastLevel(M3ContrastLevel.fromIndex(v)));
  onEnum('color_style', ColorStyle.values, s.applyColorStyle);
  onEnum('m3_color_style', ColorStyle.values, s.applyM3ColorStyle);
  onInt('accent_color', s.applyAccentColor);
  final rawPalette = m['accent_palette'];
  if (rawPalette is List) {
    s.applyAccentPalette([for (final e in rawPalette) if (e is int) e]);
  }
  onBool('blur_effects', s.applyBlurEffects);
  onEnum('liquid_glass', LiquidGlassLevel.values, s.applyLiquidGlass);
  onEnum('dock_glass_style', DockGlassPreset.values, s.applyDockGlassStyle);
  onDbl('dock_frost_amount', s.applyDockFrostAmount);
  onDbl('dock_refraction_amount', s.applyDockRefractionAmount);
  onEnum('dock_layout', DockLayout.values, s.applyDockLayout);
  onDbl('corner_scale', s.applyCornerScale);
  onBool('reduce_motion', s.applyReduceMotion);
  onBool('top_bar_glass_edge', s.applyTopBarGlassEdge);
  onBool('auto_hide_bars', s.applyAutoHideBars);
  onBool('auto_hide_bottom_bar', s.applyAutoHideBottomBar);
  onBool('keep_top_bar', s.applyKeepTopBar);
  onDbl('font_scale', s.applyFontScale);
  onInt('font_weight_delta', s.applyFontWeightDelta);
  onDbl('line_height_scale', s.applyLineHeightScale);
  onStr('font_tuning', (raw) {
    if (raw.isEmpty) {
      s.resetFontTuning();
    } else {
      for (final e in decodeFontTuning(raw).entries) {
        s.applyFontTuning(e.key, e.value);
      }
    }
  });
  onStr('comment_style', (v) => s.applyCommentStyle(CommentStyle.fromKey(v)));
  onDbl('comment_spacing', s.applyCommentSpacing);
  onDbl('status_side_padding', s.applyStatusSidePadding);
  onStr(
    'default_comment_sort',
    (v) => s.applyDefaultCommentSort(
      v == CommentSort.time.name ? CommentSort.time : CommentSort.hot,
    ),
  );
  onInt('tablet_layout', (v) => s.applyTabletLayout(TabletLayout.fromIndex(v)));
  onBool('confirm_like', s.applyConfirmLike);
  onBool('favorite_sync', s.applyFavoriteSync);
  onBool('confirm_exit', s.applyConfirmExit);
  onBool('quick_switch_account', s.applyQuickSwitchAccount);
  onBool('profile_tab_avatar', s.applyProfileTabAvatar);
  onBool('show_compose_fab', s.applyShowComposeFab);
  onBool('clipboard_detect', s.applyClipboardDetect);
  onBool('notify_comments', s.applyNotifyComments);
  onBool('notify_likes', s.applyNotifyLikes);
  onBool('notify_banner', s.applyNotifyBanner);
  onInt('notify_interval', (v) => s.applyNotifyInterval(NotifyInterval.fromMinutes(v)));
  onBool('reverse_browse', s.applyReverseBrowse);
  onBool('monet_color_enabled', s.applyMonetColorEnabled);
  onStr(
    'image_browse_quality',
    (v) => s.applyImageBrowseQuality(ImageBrowseQuality.fromKey(v)),
  );
  onStr('data_saver_mode', (v) => s.applyDataSaverMode(DataSaverMode.fromKey(v)));
  onBool('data_saver_hide_images', s.applyDataSaverHideImages);
  onDbl('video_speed', (v) => s.applyVideoSpeed(VideoSpeed.fromRate(v)));
  onStr('video_quality_pref', s.applyVideoQualityPref);
  onBool('enable_block', s.applyEnableBlock);
  onBool('block_video_status', s.applyBlockVideoStatus);
  onBool('block_retweet_status', s.applyBlockRetweetStatus);
  onBool('block_promo_links', s.applyBlockPromoLinks);
  onBool('predictive_back', s.applyPredictiveBack);
  onBool('auto_check_update', s.applyAutoCheckUpdate);
  onStr('hot_boards', (v) => s.applyHotBoards(parseHotBoards(v)));
  onList('visible_feed_tabs', (v) {
    if (v.isNotEmpty) s.applyVisibleFeedTabs(v);
  });
  onList('feed_tab_order', s.applyFeedTabOrder);
}
