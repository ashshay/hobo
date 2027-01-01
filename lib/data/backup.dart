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

void _applySettingsMap(Settings settings, Map<String, Object?> m) {
  int? asInt(String k) {
    final v = m[k];
    if (v is int) return v;
    if (v is num) return v.toInt();
    return null;
  }

  double? asDouble(String k) {
    final v = m[k];
    if (v is num) return v.toDouble();
    return null;
  }

  bool? asBool(String k) {
    final v = m[k];
    return v is bool ? v : null;
  }

  String? asString(String k) {
    final v = m[k];
    return v is String ? v : null;
  }

  List<String>? asStringList(String k) {
    final v = m[k];
    if (v is! List) return null;
    return [for (final item in v) if (item is String) item];
  }

  final darkMode = asInt('dark_mode');
  if (darkMode != null) settings.applyDarkMode(darkMode);
  final uiStyle = asInt('ui_style');
  if (uiStyle != null) settings.applyUiStyle(UiStyle.fromIndex(uiStyle));
  final pureBlack = asBool('pure_black');
  if (pureBlack != null) settings.applyPureBlack(pureBlack);
  final contrast = asInt('contrast_level');
  if (contrast != null) {
    settings.applyContrastLevel(M3ContrastLevel.fromIndex(contrast));
  }
  final colorStyle = asInt('color_style');
  if (colorStyle != null && colorStyle >= 0 && colorStyle < ColorStyle.values.length) {
    settings.applyColorStyle(ColorStyle.values[colorStyle]);
  }
  final m3ColorStyle = asInt('m3_color_style');
  if (m3ColorStyle != null &&
      m3ColorStyle >= 0 &&
      m3ColorStyle < ColorStyle.values.length) {
    settings.applyM3ColorStyle(ColorStyle.values[m3ColorStyle]);
  }
  final accent = asInt('accent_color');
  if (accent != null) settings.applyAccentColor(accent);
  final rawPalette = m['accent_palette'];
  if (rawPalette is List) {
    settings.applyAccentPalette([
      for (final item in rawPalette)
        if (item is int) item,
    ]);
  }
  final blurEffects = asBool('blur_effects');
  if (blurEffects != null) settings.applyBlurEffects(blurEffects);
  final glass = asInt('liquid_glass');
  if (glass != null && glass >= 0 && glass < LiquidGlassLevel.values.length) {
    settings.applyLiquidGlass(LiquidGlassLevel.values[glass]);
  }
  final dockGlass = asInt('dock_glass_style');
  if (dockGlass != null &&
      dockGlass >= 0 &&
      dockGlass < DockGlassPreset.values.length) {
    settings.applyDockGlassStyle(DockGlassPreset.values[dockGlass]);
  }
  final frost = asDouble('dock_frost_amount');
  if (frost != null) settings.applyDockFrostAmount(frost);
  final refraction = asDouble('dock_refraction_amount');
  if (refraction != null) settings.applyDockRefractionAmount(refraction);
  final dockLayout = asInt('dock_layout');
  if (dockLayout != null &&
      dockLayout >= 0 &&
      dockLayout < DockLayout.values.length) {
    settings.applyDockLayout(DockLayout.values[dockLayout]);
  }
  final cornerScale = asDouble('corner_scale');
  if (cornerScale != null) settings.applyCornerScale(cornerScale);
  final reduceMotion = asBool('reduce_motion');
  if (reduceMotion != null) settings.applyReduceMotion(reduceMotion);
  final topBarGlassEdge = asBool('top_bar_glass_edge');
  if (topBarGlassEdge != null) settings.applyTopBarGlassEdge(topBarGlassEdge);
  final autoHideBars = asBool('auto_hide_bars');
  if (autoHideBars != null) settings.applyAutoHideBars(autoHideBars);
  final autoHideBottom = asBool('auto_hide_bottom_bar');
  if (autoHideBottom != null) settings.applyAutoHideBottomBar(autoHideBottom);
  final keepTopBar = asBool('keep_top_bar');
  if (keepTopBar != null) settings.applyKeepTopBar(keepTopBar);
  final fontScale = asDouble('font_scale');
  if (fontScale != null) settings.applyFontScale(fontScale);
  final fontWeightDelta = asInt('font_weight_delta');
  if (fontWeightDelta != null) settings.applyFontWeightDelta(fontWeightDelta);
  final lineHeightScale = asDouble('line_height_scale');
  if (lineHeightScale != null) settings.applyLineHeightScale(lineHeightScale);
  final fontTuningRaw = asString('font_tuning');
  if (fontTuningRaw != null) {
    if (fontTuningRaw.isEmpty) {
      settings.resetFontTuning();
    } else {
      final decoded = decodeFontTuning(fontTuningRaw);
      for (final entry in decoded.entries) {
        settings.applyFontTuning(entry.key, entry.value);
      }
    }
  }
  final commentStyle = asString('comment_style');
  if (commentStyle != null) {
    settings.applyCommentStyle(CommentStyle.fromKey(commentStyle));
  }
  final commentSpacing = asDouble('comment_spacing');
  if (commentSpacing != null) settings.applyCommentSpacing(commentSpacing);
  final statusSidePadding = asDouble('status_side_padding');
  if (statusSidePadding != null) {
    settings.applyStatusSidePadding(statusSidePadding);
  }
  final defaultSort = asString('default_comment_sort');
  if (defaultSort != null) {
    settings.applyDefaultCommentSort(
      defaultSort == CommentSort.time.name ? CommentSort.time : CommentSort.hot,
    );
  }
  final tablet = asInt('tablet_layout');
  if (tablet != null) settings.applyTabletLayout(TabletLayout.fromIndex(tablet));
  final confirmLike = asBool('confirm_like');
  if (confirmLike != null) settings.applyConfirmLike(confirmLike);
  final favoriteSync = asBool('favorite_sync');
  if (favoriteSync != null) settings.applyFavoriteSync(favoriteSync);
  final confirmExit = asBool('confirm_exit');
  if (confirmExit != null) settings.applyConfirmExit(confirmExit);
  final quickSwitch = asBool('quick_switch_account');
  if (quickSwitch != null) settings.applyQuickSwitchAccount(quickSwitch);
  final profileTabAvatar = asBool('profile_tab_avatar');
  if (profileTabAvatar != null) settings.applyProfileTabAvatar(profileTabAvatar);
  final showComposeFab = asBool('show_compose_fab');
  if (showComposeFab != null) settings.applyShowComposeFab(showComposeFab);
  final clipboardDetect = asBool('clipboard_detect');
  if (clipboardDetect != null) settings.applyClipboardDetect(clipboardDetect);
  final notifyComments = asBool('notify_comments');
  if (notifyComments != null) settings.applyNotifyComments(notifyComments);
  final notifyLikes = asBool('notify_likes');
  if (notifyLikes != null) settings.applyNotifyLikes(notifyLikes);
  final notifyBanner = asBool('notify_banner');
  if (notifyBanner != null) settings.applyNotifyBanner(notifyBanner);
  final notifyInterval = asInt('notify_interval');
  if (notifyInterval != null) {
    settings.applyNotifyInterval(NotifyInterval.fromMinutes(notifyInterval));
  }
  final reverseBrowse = asBool('reverse_browse');
  if (reverseBrowse != null) settings.applyReverseBrowse(reverseBrowse);
  final monetColorEnabled = asBool('monet_color_enabled');
  if (monetColorEnabled != null) {
    settings.applyMonetColorEnabled(monetColorEnabled);
  }
  final imgQuality = asString('image_browse_quality');
  if (imgQuality != null) {
    settings.applyImageBrowseQuality(ImageBrowseQuality.fromKey(imgQuality));
  }
  final dataSaver = asString('data_saver_mode');
  if (dataSaver != null) {
    settings.applyDataSaverMode(DataSaverMode.fromKey(dataSaver));
  }
  final hideImages = asBool('data_saver_hide_images');
  if (hideImages != null) settings.applyDataSaverHideImages(hideImages);
  final videoSpeed = asDouble('video_speed');
  if (videoSpeed != null) {
    settings.applyVideoSpeed(VideoSpeed.fromRate(videoSpeed));
  }
  final videoQuality = asString('video_quality_pref');
  if (videoQuality != null) settings.applyVideoQualityPref(videoQuality);
  final enableBlock = asBool('enable_block');
  if (enableBlock != null) settings.applyEnableBlock(enableBlock);
  final blockVideo = asBool('block_video_status');
  if (blockVideo != null) settings.applyBlockVideoStatus(blockVideo);
  final blockRetweet = asBool('block_retweet_status');
  if (blockRetweet != null) settings.applyBlockRetweetStatus(blockRetweet);
  final blockPromo = asBool('block_promo_links');
  if (blockPromo != null) settings.applyBlockPromoLinks(blockPromo);
  final predictiveBack = asBool('predictive_back');
  if (predictiveBack != null) settings.applyPredictiveBack(predictiveBack);
  final autoCheckUpdate = asBool('auto_check_update');
  if (autoCheckUpdate != null) settings.applyAutoCheckUpdate(autoCheckUpdate);
  final hotBoards = asString('hot_boards');
  if (hotBoards != null) settings.applyHotBoards(parseHotBoards(hotBoards));
  final visibleTabs = asStringList('visible_feed_tabs');
  if (visibleTabs != null && visibleTabs.isNotEmpty) {
    settings.applyVisibleFeedTabs(visibleTabs);
  }
  final tabOrder = asStringList('feed_tab_order');
  if (tabOrder != null) settings.applyFeedTabOrder(tabOrder);
}
