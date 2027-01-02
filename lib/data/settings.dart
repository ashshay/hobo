/// 用户设置：主题、字号、强调色、信息流栏目、附近城市、更新策略、搜索历史、续看位置。
///
/// 对应 Kotlin 版 `data/Settings.kt`（SharedPreferences），用 [ChangeNotifier] 让界面跟着变。
library;

import 'dart:convert';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'font_scale.dart';
import 'models.dart';

/// 信息流栏目。分组是账号里的数据，不写进枚举，由 [FeedTabSelection.group] 带上。
enum FeedTabItem {
  none('none', '隐藏'),
  follow('follow', '关注'),
  circle('circle', '好友圈'),
  recommend('recommend', '推荐'),
  local('local', '本地关注'),
  original('original', '原创'),
  special('special', '特别关注'),
  secret('secret', '悄悄关注'),
  favorites('favorites', '收藏'),
  nearby('nearby', '附近'),
  group('group', '关注分组');

  const FeedTabItem(this.key, this.label);

  final String key;
  final String label;

  static FeedTabItem fromKey(String? key, FeedTabItem fallback) {
    for (final value in values) {
      if (value.key == key) return value;
    }
    return fallback;
  }
}

class FeedTabSelection {
  const FeedTabSelection(this.item, [this.group]);

  final FeedTabItem item;
  final FollowGroup? group;

  String get key => switch (item) {
    FeedTabItem.group => group == null ? item.key : 'group_${group!.gid}',
    _ => item.key,
  };

  String get label => switch (item) {
    FeedTabItem.group => (group?.title.isNotEmpty ?? false)
        ? group!.title
        : item.label,
    _ => item.label,
  };

  bool get isGroup => item == FeedTabItem.group && group != null;
}

enum ImageBrowseQuality {
  standard('default', '默认'),
  original('original', '原图');

  const ImageBrowseQuality(this.key, this.label);

  final String key;
  final String label;

  static ImageBrowseQuality fromKey(String? key) {
    for (final value in values) {
      if (value.key == key) return value;
    }
    return standard;
  }
}

/// 移动网络省流模式：关闭 / 仅移动网络 / 始终省流。
enum DataSaverMode {
  off('off', '关闭'),
  cellular('cellular', '仅移动网络'),
  always('always', '始终省流');

  const DataSaverMode(this.key, this.label);

  final String key;
  final String label;

  static DataSaverMode fromKey(String? key) {
    for (final value in values) {
      if (value.key == key) return value;
    }
    return off;
  }
}

/// 按用户自定义顺序排列栏目；未出现在 [order] 中的新栏目按原相对顺序追加在末尾。
List<T> orderFeedTabs<T>(
  List<T> tabs,
  String Function(T item) keyOf,
  List<String>? order,
) {
  if (order == null || order.isEmpty || tabs.length <= 1) return List<T>.of(tabs);
  final rank = <String, int>{};
  for (var i = 0; i < order.length; i++) {
    rank.putIfAbsent(order[i], () => i);
  }
  final indexed = <(int, int, T)>[
    for (var i = 0; i < tabs.length; i++)
      (rank[keyOf(tabs[i])] ?? (1 << 20), i, tabs[i]),
  ];
  indexed.sort((a, b) {
    final cmp = a.$1.compareTo(b.$1);
    return cmp != 0 ? cmp : a.$2.compareTo(b.$2);
  });
  return [for (final entry in indexed) entry.$3];
}

/// 顶栏栏目展示方式：横向平铺 / 折叠为双胶囊。
enum FeedTabLayout {
  flat('flat', '平铺', '在顶栏横向平铺展示全部已选栏目'),
  folded('folded', '折叠', '顶栏显示当前与下一个栏目胶囊，点箭头展开全部栏目');

  const FeedTabLayout(this.key, this.label, this.summary);

  final String key;
  final String label;
  final String summary;

  static FeedTabLayout fromKey(String? key) {
    for (final value in values) {
      if (value.key == key) return value;
    }
    return flat;
  }
}

/// 首页顶栏右侧的固定按钮（`feed_topbar_buttons`）。
///
/// 枚举顺序就是默认顺序；用户可在「设置 → 浏览与显示 → 顶栏固定按钮」里
/// 勾选显隐并拖动排序，配置按 key 落盘，旧版本或未知 key 自动忽略。
enum FeedTopBarButton {
  superTopic('super_topic', '超话'),
  history('history', '浏览历史'),
  favorites('favorites', '收藏'),
  search('search', '搜索'),
  settings('settings', '设置');

  const FeedTopBarButton(this.key, this.label);

  final String key;
  final String label;

  static FeedTopBarButton? fromKey(String? key) {
    for (final value in values) {
      if (value.key == key) return value;
    }
    return null;
  }
}

/// 微博展示风格：圆角卡片 / 无卡片扁平。
enum StatusDisplayStyle {
  card('card', '卡片', '每条微博一张独立圆角卡片'),
  flat('flat', '扁平', '无卡片边界，微博直接铺在页面底色上，正文左右边距更紧凑');

  const StatusDisplayStyle(this.key, this.label, this.summary);

  final String key;
  final String label;
  final String summary;

  static StatusDisplayStyle fromKey(String? key) {
    for (final value in values) {
      if (value.key == key) return value;
    }
    return card;
  }
}

/// 评论区排版，与 TiebaFrosted 的「评论区样式」同一个思路。
///
/// [card] 每条评论一张圆角卡片，楼中楼预览、点赞与回复都收在卡片里；
/// [merged] 去掉卡片底，头像 + 昵称 + 正文 + 时间/赞一行到底，楼中楼收进底部圆角条。
enum CommentStyle {
  card('card', '卡片', '每条评论独立成卡片，楼中楼预览、点赞与回复都收在卡片里。'),
  merged('merged', '融合', '评论铺在页面底色上，头像、昵称、正文与时间一眼看完，楼中楼收进底部圆角条。');

  const CommentStyle(this.key, this.label, this.summary);

  final String key;
  final String label;
  final String summary;

  static CommentStyle fromKey(String? key) {
    // 早先这档叫 flat，排版没变、只是改了名，读到旧值直接升级成 merged。
    if (key == 'flat') return merged;
    for (final value in values) {
      if (value.key == key) return value;
    }
    return card;
  }
}

/// 屏幕形态（与 TiebaFrosted 的「平板模式」同一套开关）。
///
/// 只换骨架：侧栏 / 内容列 / 双栏。触屏设备的弹窗与顶栏口径不变（`ViewScope.isMobile`
/// 仍恒为 `true`），所以「手机上强制平板」不会冒出桌面式对话框。
enum TabletLayout {
  auto('跟随屏幕'),
  tablet('总是平板'),
  phone('总是手机');

  const TabletLayout(this.label);

  /// 设置页里给用户看的名字。
  final String label;

  static TabletLayout fromIndex(int? index) {
    final value = index ?? auto.index;
    return values[value.clamp(0, values.length - 1)];
  }
}

class AccentPreset {
  const AccentPreset(this.label, this.argb);

  final String label;
  final int argb;
}

/// 视频倍速。播放器里换档、设置里的默认值都走这一套。
enum VideoSpeed {
  half(0.5, '0.5x'),
  threeQuarters(0.75, '0.75x'),
  normal(1, '1.0x'),
  fiveQuarters(1.25, '1.25x'),
  oneHalf(1.5, '1.5x'),
  twice(2, '2.0x');

  const VideoSpeed(this.rate, this.label);

  final double rate;
  final String label;

  static VideoSpeed fromRate(double? rate) {
    final value = rate ?? normal.rate;
    for (final speed in values) {
      if ((speed.rate - value).abs() < 0.01) return speed;
    }
    return normal;
  }
}

/// 桌面图标形状。两套位图都打进 APK，靠 `AndroidManifest.xml` 里的 activity-alias 切换，
/// 实际开关在 `lib/data/app_icon.dart`。
enum AppIconShape {
  rounded('rounded', '圆角矩形', '圆角方形，和桌面上的其他图标排在一起更整齐'),
  circle('circle', '圆形', '正圆，适合圆形桌面主题');

  const AppIconShape(this.key, this.label, this.hint);

  final String key;
  final String label;
  final String hint;

  static AppIconShape fromKey(
    String? key, [
    AppIconShape fallback = AppIconShape.rounded,
  ]) {
    for (final value in values) {
      if (value.key == key) return value;
    }
    return fallback;
  }
}

/// 消息通知的自动检查频率。[off] 表示只在打开通知中心时拉一次。
enum NotifyInterval {
  off(0, '关闭'),
  five(5, '每 5 分钟'),
  fifteen(15, '每 15 分钟'),
  thirty(30, '每 30 分钟'),
  hourly(60, '每小时');

  const NotifyInterval(this.minutes, this.label);

  final int minutes;
  final String label;

  static NotifyInterval fromMinutes(int? minutes) {
    for (final value in values) {
      if (value.minutes == minutes) return value;
    }
    return fifteen;
  }
}

/// `0` 表示跟随 prism 默认蓝；[accentHueCycle] 表示色相缓慢循环。
const accentHueCycle = 1;

/// 自定义调色盘最多收几个颜色：满了之后新收的挤掉最早的那个。
const int maxAccentPaletteColors = 12;

/// 把调色盘整理成「不透明、去重、保序」的一串 ARGB。
///
/// 盘子里存的是候选强调色，[accentHueCycle] 和 `accentColor` 的 Monet 哨兵值（0）
/// 都不是颜色，一律丢掉；alpha 一律补成 FF，强调色本身不透明。
List<int> normalizeAccentPalette(Iterable<int> colors) {
  final seen = <int>{};
  final out = <int>[];
  for (final color in colors) {
    if (color <= 0 || color == accentHueCycle) continue;
    final argb = color | 0xFF000000;
    if (!seen.add(argb)) continue;
    out.add(argb);
    if (out.length >= maxAccentPaletteColors) break;
  }
  return out;
}

/// 液态玻璃档位（关 / 标准 / 超高）。
enum LiquidGlassLevel { off, standard, ultra }

/// 底栏外观：悬浮药丸，或者贴底通栏。
enum DockLayout {
  floating('悬浮式'),
  fixed('固定式');

  const DockLayout(this.label);

  /// 设置页里给用户看的名字。
  final String label;
}

/// 全局字号缩放范围与步进：85%–130%，每档 5%（共 9 段 / 10 档）。
const double fontScaleMin = 0.85;
const double fontScaleMax = 1.30;
const int fontScaleDivisions = 9;

/// 全局字体粗细偏移档位：-1（较细）~ +3（粗体），0 为默认标准粗细。
const int fontWeightDeltaMin = -1;
const int fontWeightDeltaMax = 3;

/// 全局行距倍率范围与步进：80%–140%，每档 5%（共 12 段 / 13 档）。
const double lineHeightScaleMin = 0.80;
const double lineHeightScaleMax = 1.40;
const int lineHeightScaleDivisions = 12;

/// 将行距倍率夹在合法区间内并吸附到 5% 档位，去掉浮点尾差。
double normalizeLineHeightScale(double value) {
  if (!value.isFinite) return 1.0;
  final clamped = value.clamp(lineHeightScaleMin, lineHeightScaleMax).toDouble();
  return (clamped * 20).round() / 20;
}

/// 行距档位的易读描述。
String lineHeightScaleLabel(double scale) {
  final pct = (normalizeLineHeightScale(scale) * 100).round();
  if (pct <= 88) return '$pct% · 紧凑';
  if (pct <= 96) return '$pct% · 偏紧';
  if (pct <= 104) return '$pct% · 标准';
  if (pct <= 116) return '$pct% · 宽松';
  return '$pct% · 舒展';
}

/// 将字号缩放夹在合法区间内并去掉浮点尾差（如 1.1500000000000001）。
double normalizeFontScale(double value) {
  if (!value.isFinite) return 1.0;
  final clamped = value.clamp(fontScaleMin, fontScaleMax).toDouble();
  return (clamped * 100).round() / 100;
}

/// 将字体粗细偏移夹在合法档位内。
int normalizeFontWeightDelta(int value) =>
    value.clamp(fontWeightDeltaMin, fontWeightDeltaMax);

/// 字号挡位的易读描述。
String fontScaleLabel(double scale) {
  final pct = (normalizeFontScale(scale) * 100).round();
  if (pct <= 88) return '$pct% · 紧凑';
  if (pct <= 96) return '$pct% · 偏小';
  if (pct <= 104) return '$pct% · 标准';
  if (pct <= 116) return '$pct% · 偏大';
  return '$pct% · 特大';
}

/// 字体粗细档位标签（对应基准正文 W300–W700）。
String fontWeightLabel(int delta) => switch (normalizeFontWeightDelta(delta)) {
  -1 => '较细',
  0 => '标准',
  1 => '适中',
  2 => '偏粗',
  _ => '粗体',
};

/// 清透液态玻璃底栏默认参数（0% 磨砂 + 100% 折射）。
const double defaultDockFrostAmount = 0.0;
const double defaultDockRefractionAmount = 1.0;

/// 背景图模糊度（高斯模糊 sigma）：0 为原图，30 最模糊。
const int minBackgroundBlur = 0;
const int maxBackgroundBlur = 30;
const int defaultBackgroundBlur = 12;

int normalizeBackgroundBlur(int value) =>
    value.clamp(minBackgroundBlur, maxBackgroundBlur);

/// 评论区松紧范围：70%–160%，按 5% 取整。
const double minCommentSpacing = 0.7;
const double maxCommentSpacing = 1.6;

/// 把评论区松紧夹到合法区间并按 5% 取整（1.0 是默认那套间距）。
double normalizeCommentSpacing(double? value) {
  if (value == null || !value.isFinite) return 1.0;
  final clamped = value.clamp(minCommentSpacing, maxCommentSpacing).toDouble();
  return (clamped * 100).round() / 100;
}

/// 将底栏磨砂/折射比例规范到 `[0.0, 1.0]` 并消除浮点尾差。
double normalizeDockGlassAmount(double value) {
  if (!value.isFinite) return 0.0;
  final clamped = value.clamp(0.0, 1.0).toDouble();
  return (clamped * 100).round() / 100;
}

String dockGlassStyleLabel(DockGlassPreset style) => switch (style) {
  DockGlassPreset.prism => 'Prism 磨砂',
  DockGlassPreset.crystal => '清透液态玻璃',
};

String dockGlassSummary({
  required bool glassEnabled,
  required DockGlassPreset style,
  required double frost,
  required double refraction,
}) {
  if (!glassEnabled) return '已关闭（需先开启液态玻璃）';
  if (style == DockGlassPreset.prism) return 'Prism 磨砂';
  final frostPct = (normalizeDockGlassAmount(frost) * 100).round();
  final refractPct = (normalizeDockGlassAmount(refraction) * 100).round();
  return '清透液态 · 磨砂 $frostPct% · 折射 $refractPct%';
}

const accentPresets = <AccentPreset>[
  AccentPreset('跟随壁纸', 0),
  AccentPreset('微博橙', 0xFFFF8200),
  AccentPreset('珊瑚红', 0xFFE53935),
  AccentPreset('樱花粉', 0xFFE91E63),
  AccentPreset('紫罗兰', 0xFF8E24AA),
  AccentPreset('靛青蓝', 0xFF3F51B5),
  AccentPreset('天空青', 0xFF00ACC1),
  AccentPreset('翡翠绿', 0xFF009688),
  AccentPreset('生机绿', 0xFF34C759),
  AccentPreset('Jeb_', accentHueCycle),
];

class Settings extends ChangeNotifier {
  Settings(this._prefs) {
    _load();
  }

  final SharedPreferences _prefs;

  static const searchHistoryLimit = 10;

  List<String> _searchHistory = const [];
  Map<String, String> _userRemarks = {};
  int _remarksRevision = 0;
  int _darkMode = 0;
  double _fontScale = 1;
  int _fontWeightDelta = 0;
  double _lineHeightScale = 1;

  /// 分类排版微调（博主名 / 正文 / 转发 / 评论 / 楼中楼），与 [_fontScale] 相乘生效。
  Map<FontCategory, FontTuning> _fontTuning = defaultFontTuning;
  int _accentColor = 0;
  bool _monetColorEnabled = true;
  int _mainTab = 0;
  FeedTabSelection _feedTab = const FeedTabSelection(FeedTabItem.follow);
  String _feedTabKey = 'follow';

  /// 首页要显示的栏目 key（`feed_tabs_visible`）。null 表示没设置过，全部显示。
  Set<String>? _visibleFeedTabs;

  /// 首页栏目自定义顺序（`feed_tabs_order`）。null 表示默认顺序。
  List<String>? _feedTabOrder;

  /// 顶栏栏目展示方式（`feed_tab_layout`）：平铺 / 折叠。
  FeedTabLayout _feedTabLayout = FeedTabLayout.folded;

  /// 首页顶栏固定按钮的顺序与显隐（`feed_topbar_buttons`）。
  /// null 表示默认全部显示，空列表表示用户主动全部隐藏。
  List<String>? _feedTopBarButtons;

  /// 微博展示风格（`status_display_style`）：卡片 / 扁平。
  StatusDisplayStyle _statusDisplayStyle = StatusDisplayStyle.card;

  /// 微博列表 / 详情页的底色是否跟随主题 Monet 取色（`status_colors_monet`）。
  /// 关掉后卡片与扁平模式都恢复原来的中性页面底色。
  bool _statusColorsMonet = true;
  String _localFollowUid = '';
  bool _localMode = false;
  bool _nearbyCustom = false;
  String _nearbyPlaceName = '';
  double _nearbyPlaceLat = 0;
  double _nearbyPlaceLon = 0;
  bool _blurEffects = true;
  LiquidGlassLevel _liquidGlass = LiquidGlassLevel.standard;
  DockGlassPreset _dockGlassStyle = DockGlassPreset.prism;
  double _dockFrostAmount = defaultDockFrostAmount;
  double _dockRefractionAmount = defaultDockRefractionAmount;
  ColorStyle _colorStyle = ColorStyle.soft;
  ColorStyle _m3ColorStyle = ColorStyle.expressive;
  M3GlassMode _m3GlassMode = M3GlassMode.subtle;
  double _m3GlassOpacity = M3GlassConfig.defaultOpacity;
  double _m3GlassBlur = M3GlassConfig.defaultBlurScale;
  M3DockLayout _m3DockLayout = M3DockLayout.fixed;
  UiStyle _uiStyle = UiStyle.prism;
  bool _pureBlack = false;
  M3ContrastLevel _contrastLevel = M3ContrastLevel.standard;
  bool _v2WelcomeShown = false;
  bool _predictiveBack = true;
  List<int> _accentPalette = const [];
  double _cornerScale = 1.0;
  bool _reduceMotion = false;
  bool _topBarGlassEdge = false;
  DockLayout _dockLayout = DockLayout.floating;
  bool _autoHideBars = true;
  bool _autoHideBottomBar = true;
  bool _keepTopBar = false;
  bool _confirmLike = false;

  /// 自定义背景图：图片路径只记本机私有目录，不上传、不跟账号同步。
  String _backgroundImagePath = '';
  int _backgroundBlur = defaultBackgroundBlur;
  bool _backgroundMonet = false;

  /// 从背景图取到的种子色（ARGB）；0 表示还没取色 / 已清空。
  int _backgroundSeed = 0;

  /// 这一次背景图取色是否已经失败（只影响界面提示，不落盘）。
  bool _backgroundSeedFailed = false;

  /// 个人页头图：按 uid 记本机自定义头图路径，不写回微博。
  Map<String, String> _profileCovers = {};

  /// 评论区排版：卡片或融合（与 TiebaFrosted 的评论区样式同一套排法）。
  CommentStyle _commentStyle = CommentStyle.card;

  /// 楼中楼是否使用多轨线程式排布（与 Bifu 同步，默认开启）。
  bool _commentThreaded = true;

  /// 评论区松紧：等比缩放楼间距与楼内留白，1.0 就是默认那套。
  double _commentSpacing = 1;

  /// 微博正文左右边距（dp）：所有微博列表与详情页共用。
  double _statusSidePadding = defaultStatusSidePadding;

  static const double defaultStatusSidePadding = 16;
  static const double minStatusSidePadding = 0;
  static const double maxStatusSidePadding = 32;

  /// 详情页默认评论排序（按热度 / 按时间）。
  CommentSort _defaultCommentSort = CommentSort.hot;

  /// 屏幕形态：跟随屏幕 / 总是平板 / 总是手机。
  TabletLayout _tabletLayout = TabletLayout.auto;

  /// 收藏同步到微博：点收藏时顺手写进微博收藏夹（网页版也看得到）；关掉退回纯本机星标。
  bool _favoriteSync = true;

  /// 返回防误触：开启后首次返回提示「再次返回以回到桌面」，默认关闭以保留系统返回桌面预测动画。
  bool _confirmExit = false;
  bool _quickSwitchAccount = true;
  bool _profileTabAvatar = true;
  bool _showComposeFab = true;
  bool _clipboardDetect = false;

  /// 消息通知：评论 / 赞两类分别开关，另加横幅与自动检查频率。
  bool _notifyComments = true;
  bool _notifyLikes = true;
  bool _notifyBanner = true;
  NotifyInterval _notifyInterval = NotifyInterval.fifteen;
  bool _reverseBrowse = false;

  /// 本次更新后的软件交流群提示是否已经展示过（只弹一次）。
  bool _communityGroupPromptSeen = false;

  ImageBrowseQuality _imageBrowseQuality = ImageBrowseQuality.standard;
  DataSaverMode _dataSaverMode = DataSaverMode.off;
  bool _dataSaverHideImages = false;
  VideoSpeed _videoSpeed = VideoSpeed.normal;
  String _videoQualityPref = '';
  bool _enableBlock = true;
  bool _blockVideoStatus = false;
  bool _blockRetweetStatus = false;
  bool _blockPromoLinks = false;
  bool _blockEmptyRetweet = false;
  bool _blockFastRepost = false;
  bool _backgroundAudio = false;
  String _videoAspectMode = 'fit';
  String _translateEndpoint = '';
  String _translateApiKey = '';
  String _translateModel = '';
  String _translateTargetLang = 'zh-CN';
  List<String> _recentEmoticons = const [];
  AppIconShape _iconShape = AppIconShape.rounded;
  Set<HotBoard> _hotBoards = HotBoard.values.toSet();
  int _updateCheckedAt = 0;
  String _skippedUpdate = '';
  bool _autoCheckUpdate = true;
  String _updateEtag = '';
  String _updateCache = '';

  // 旧版本可能在同一键名下存过别的类型（例如升级前遗留的 bool/string）。
  // SharedPreferences 的 getX 遇到类型不符会抛 TypeError，而这里在 runApp 之前跑，
  // 抛出去就是「卡在启动页」。统一按默认值兜底，坏键不再挡住启动。
  bool _readBool(String key, bool fallback) {
    try {
      return _prefs.getBool(key) ?? fallback;
    } on Object {
      return fallback;
    }
  }

  int _readInt(String key, int fallback) {
    try {
      return _prefs.getInt(key) ?? fallback;
    } on Object {
      return fallback;
    }
  }

  int? _readIntOrNull(String key) {
    try {
      return _prefs.getInt(key);
    } on Object {
      return null;
    }
  }

  double _readDouble(String key, double fallback) {
    try {
      return _prefs.getDouble(key) ?? fallback;
    } on Object {
      return fallback;
    }
  }

  double? _readDoubleOrNull(String key) {
    try {
      return _prefs.getDouble(key);
    } on Object {
      return null;
    }
  }

  String _readString(String key, String fallback) {
    try {
      return _prefs.getString(key) ?? fallback;
    } on Object {
      return fallback;
    }
  }

  String? _readStringOrNull(String key) {
    try {
      return _prefs.getString(key);
    } on Object {
      return null;
    }
  }

  List<String>? _readStringList(String key) {
    try {
      return _prefs.getStringList(key);
    } on Object {
      return null;
    }
  }

  void _load() {
    final rawHistory = _readStringOrNull('search_history');
    if (rawHistory != null) {
      _searchHistory = parseSearchHistoryJson(rawHistory);
    }
    final rawRemarks = _readStringOrNull('user_remarks');
    if (rawRemarks != null && rawRemarks.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawRemarks);
        if (decoded is Map) {
          _userRemarks = {
            for (final entry in decoded.entries)
              if (entry.key.toString().isNotEmpty &&
                  entry.value.toString().trim().isNotEmpty)
                entry.key.toString(): entry.value.toString().trim(),
          };
        }
      } on FormatException {
        _userRemarks = {};
      }
    }
    if (_prefs.containsKey('dark_mode')) {
      _darkMode = _readInt('dark_mode', 0);
    } else if (_prefs.containsKey('dark')) {
      _darkMode = _readBool('dark', false) ? 2 : 1;
    }
    _fontScale = normalizeFontScale(_readDouble('font_scale', 1));
    _fontWeightDelta = normalizeFontWeightDelta(
      _readInt('font_weight_delta', 0),
    );
    _lineHeightScale = normalizeLineHeightScale(
      _readDouble('line_height_scale', 1),
    );
    _fontTuning = decodeFontTuning(_readStringOrNull('font_tuning'));
    _accentColor = _readInt('accent_color', 0);
    _monetColorEnabled = _readBool('monet_color_enabled', true);
    _mainTab = _readInt('main_tab', 0);
    final item = FeedTabItem.fromKey(
      _readStringOrNull('feed_tab'),
      FeedTabItem.follow,
    );
    if (item == FeedTabItem.group) {
      final gid = _readString('feed_group_gid', '');
      final title = _readString('feed_group_title', '');
      _feedTab = gid.isEmpty
          ? const FeedTabSelection(FeedTabItem.follow)
          : FeedTabSelection(FeedTabItem.group, FollowGroup(gid, title));
    } else {
      _feedTab = FeedTabSelection(item);
    }
    _feedTabKey = _readString('feed_tab_key', 'follow');
    final storedTabs = _readStringList('feed_tabs_visible');
    if (storedTabs != null) _visibleFeedTabs = storedTabs.toSet();
    final storedTabOrder = _readStringList('feed_tabs_order');
    if (storedTabOrder != null && storedTabOrder.isNotEmpty) {
      _feedTabOrder = storedTabOrder;
    }
    _feedTabLayout = FeedTabLayout.fromKey(
      _readStringOrNull('feed_tab_layout'),
    );
    final storedTopButtons = _readStringList('feed_topbar_buttons');
    if (storedTopButtons != null) {
      if (storedTopButtons.isEmpty) {
        // 空列表是用户主动把固定按钮全部隐藏，不能再回退成默认全部显示。
        _feedTopBarButtons = const [];
      } else {
        // 只保留认识的按钮 key，去重后写入；全是未知 key 的旧数据回退默认全部显示。
        final known = {for (final b in FeedTopBarButton.values) b.key};
        final seen = <String>{};
        final parsed = <String>[
          for (final key in storedTopButtons)
            if (known.contains(key) && seen.add(key)) key,
        ];
        if (parsed.isNotEmpty) _feedTopBarButtons = parsed;
      }
    }
    // v2.1.1（build 49）把折叠顶栏改成双胶囊指示器：本次更新后首次启动统一强制为折叠，
    // 让所有用户都能看到新版顶栏；之后仍可在「设置 → 浏览 → 栏目展示方式」切回平铺。
    const forcedFoldedKey = 'feed_tab_layout_forced_folded_v49';
    if (!_readBool(forcedFoldedKey, false)) {
      _feedTabLayout = FeedTabLayout.folded;
      _prefs.setString('feed_tab_layout', FeedTabLayout.folded.key);
      _prefs.setBool(forcedFoldedKey, true);
    }
    _statusDisplayStyle = StatusDisplayStyle.fromKey(
      _readStringOrNull('status_display_style'),
    );
    _statusColorsMonet = _readBool('status_colors_monet', true);
    _localFollowUid = _readString('local_follow_uid', '');
    _localMode = _readBool('local_mode', false);
    _nearbyCustom = _readBool('nearby_custom', false);
    _nearbyPlaceName = _readString('nearby_place_name', '');
    _nearbyPlaceLat = _readDouble('nearby_place_lat', 0);
    _nearbyPlaceLon = _readDouble('nearby_place_lon', 0);
    _blurEffects = _readBool('blur_effects', true);
    final storedPalette = _readStringList('accent_palette');
    _accentPalette = storedPalette == null
        ? const []
        : normalizeAccentPalette(storedPalette.map(int.tryParse).nonNulls);
    final styleIdx = _readIntOrNull('color_style');
    if (styleIdx != null) {
      _colorStyle =
          ColorStyle.values[styleIdx.clamp(0, ColorStyle.values.length - 1)];
    } else if (_readBool('monet_cards', false)) {
      // 旧版只有「卡片跟随壁纸取色」一个开关，读到 true 迁移成 tinted。
      _colorStyle = ColorStyle.tinted;
    }
    _uiStyle = UiStyle.fromIndex(_readIntOrNull('ui_style'));
    _pureBlack = _readBool('pure_black', false);
    _contrastLevel = M3ContrastLevel.fromIndex(
      _readIntOrNull('contrast_level'),
    );
    _v2WelcomeShown = _readBool('v2_welcome_shown', false);
    _predictiveBack = _readBool('predictive_back', true);
    final m3StyleIdx = _readIntOrNull('m3_color_style');
    _m3ColorStyle = m3StyleIdx == null
        ? ColorStyle.expressive
        : ColorStyle.values[m3StyleIdx.clamp(0, ColorStyle.values.length - 1)];
    _m3GlassMode = M3GlassMode.fromIndex(_readIntOrNull('m3_glass_mode'));
    _m3GlassOpacity = normalizeM3GlassOpacity(
      _readDouble('m3_glass_opacity', M3GlassConfig.defaultOpacity),
    );
    _m3GlassBlur = normalizeM3GlassBlur(
      _readDouble('m3_glass_blur', M3GlassConfig.defaultBlurScale),
    );
    _m3DockLayout = M3DockLayout.fromIndex(_readIntOrNull('m3_dock_layout'));
    final glassIdx = _readIntOrNull('liquid_glass');
    _liquidGlass = glassIdx == null
        ? LiquidGlassLevel.standard
        : LiquidGlassLevel.values[glassIdx.clamp(
            0,
            LiquidGlassLevel.values.length - 1,
          )];
    _cornerScale = _readDouble('corner_scale', 1.0).clamp(
      AppCorners.minScale,
      AppCorners.maxScale,
    );
    _reduceMotion = _readBool('reduce_motion', false);
    _topBarGlassEdge = _readBool('top_bar_glass_edge', false);
    final dockLayoutIdx = _readIntOrNull('dock_layout');
    _dockLayout =
        dockLayoutIdx == null ||
            dockLayoutIdx < 0 ||
            dockLayoutIdx >= DockLayout.values.length
        ? DockLayout.floating
        : DockLayout.values[dockLayoutIdx];
    _autoHideBars = _readBool('auto_hide_bars', true);
    _autoHideBottomBar = _readBool('auto_hide_bottom_bar', true);
    _keepTopBar = _readBool('keep_top_bar', false);
    _backgroundImagePath = _readString('background_image_path', '');
    _backgroundBlur = normalizeBackgroundBlur(
      _readInt('background_blur', defaultBackgroundBlur),
    );
    _backgroundMonet = _readBool('background_monet', false);
    _backgroundSeed = _readInt('background_seed', 0);
    final rawCovers = _readStringOrNull('profile_covers');
    if (rawCovers != null && rawCovers.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawCovers);
        if (decoded is Map) {
          _profileCovers = {
            for (final entry in decoded.entries)
              if (entry.key.toString().isNotEmpty &&
                  entry.value.toString().trim().isNotEmpty)
                entry.key.toString(): entry.value.toString().trim(),
          };
        }
      } on FormatException {
        _profileCovers = {};
      }
    }
    final dockIdx = _readInt('dock_glass_style', DockGlassPreset.prism.index);
    _dockGlassStyle = DockGlassPreset
        .values[dockIdx.clamp(0, DockGlassPreset.values.length - 1)];
    _dockFrostAmount = normalizeDockGlassAmount(
      _readDouble('dock_frost_amount', defaultDockFrostAmount),
    );
    _dockRefractionAmount = normalizeDockGlassAmount(
      _readDouble('dock_refraction_amount', defaultDockRefractionAmount),
    );
    _confirmLike = _readBool('confirm_like', false);
    _commentStyle = CommentStyle.fromKey(_readStringOrNull('comment_style'));
    _commentThreaded = _readBool('comment_threaded', true);
    _commentSpacing = normalizeCommentSpacing(
      _readDouble('comment_spacing', 1),
    );
    _statusSidePadding = _readDouble(
      'status_side_padding',
      defaultStatusSidePadding,
    ).clamp(minStatusSidePadding, maxStatusSidePadding).roundToDouble();
    _defaultCommentSort =
        _readStringOrNull('default_comment_sort') == CommentSort.time.name
        ? CommentSort.time
        : CommentSort.hot;
    _tabletLayout = TabletLayout.fromIndex(_readIntOrNull('tablet_layout'));
    _favoriteSync = _readBool('favorite_sync', true);
    _confirmExit = _readBool('confirm_exit', false);
    _quickSwitchAccount = _readBool('quick_switch_account', true);
    _profileTabAvatar = _readBool('profile_tab_avatar', true);
    _showComposeFab = _readBool('show_compose_fab', true);
    _clipboardDetect = _readBool('clipboard_detect', false);
    _notifyComments = _readBool('notify_comments', true);
    _notifyLikes = _readBool('notify_likes', true);
    _notifyBanner = _readBool('notify_banner', true);
    _notifyInterval = NotifyInterval.fromMinutes(
      _readIntOrNull('notify_interval'),
    );
    _reverseBrowse = _readBool('reverse_browse', false);
    _communityGroupPromptSeen = _readBool(
      'community_group_prompt_seen',
      false,
    );
    _imageBrowseQuality = ImageBrowseQuality.fromKey(
      _readStringOrNull('image_browse_quality'),
    );
    _dataSaverMode = DataSaverMode.fromKey(
      _readStringOrNull('data_saver_mode'),
    );
    _dataSaverHideImages = _readBool('data_saver_hide_images', false);
    _videoSpeed = VideoSpeed.fromRate(_readDoubleOrNull('video_speed'));
    _videoQualityPref = _readString('video_quality_pref', '');
    _enableBlock = _readBool('enable_block', true);
    _blockVideoStatus = _readBool('block_video_status', false);
    _blockRetweetStatus = _readBool('block_retweet_status', false);
    _blockPromoLinks = _readBool('block_promo_links', false);
    _blockEmptyRetweet = _readBool('block_empty_retweet', false);
    _blockFastRepost = _readBool('block_fast_repost', false);
    _backgroundAudio = _readBool('background_audio', false);
    _videoAspectMode = _readString('video_aspect_mode', 'fit');
    _translateEndpoint = _readString('translate_endpoint', '');
    _translateApiKey = _readString('translate_api_key', '');
    _translateModel = _readString('translate_model', '');
    _translateTargetLang = _readString('translate_target_lang', 'zh-CN');
    final rawRecentEmotions = _readStringList('recent_emoticons');
    if (rawRecentEmotions != null) {
      _recentEmoticons = [
        for (final item in rawRecentEmotions)
          if (item.trim().isNotEmpty) item.trim(),
      ].take(24).toList();
    }
    _iconShape = AppIconShape.fromKey(_readStringOrNull('icon_shape'));
    _hotBoards = parseHotBoards(_readStringOrNull('hot_boards'));
    _updateCheckedAt = _readInt('update_checked_at', 0);
    _skippedUpdate = _readString('skipped_update', '');
    _autoCheckUpdate = _readBool('auto_check_update', true);
    _updateEtag = _readString('update_etag', '');
    _updateCache = _readString('update_cache', '');
  }

  List<String> get searchHistory => List.unmodifiable(_searchHistory);
  int get remarksRevision => _remarksRevision;
  Map<String, String> get userRemarksView => UnmodifiableMapView(_userRemarks);
  String remarkForUser(String uid) =>
      uid.isEmpty ? '' : (_userRemarks[uid] ?? '');

  /// 昵称展示：设过备注就用备注，否则退回接口给的昵称。
  String nameForUser(String uid, String fallback) {
    final remark = remarkForUser(uid);
    return remark.isEmpty ? fallback : remark;
  }

  /// 写入 / 清除本地备注（传空串等于清除）；只存本机，不写回微博。
  void applyUserRemark(String uid, String remark) {
    if (uid.isEmpty) return;
    final clean = remark.trim();
    if (clean.isEmpty) {
      if (_userRemarks.remove(uid) == null) return;
    } else {
      if (_userRemarks[uid] == clean) return;
      _userRemarks[uid] = clean;
    }
    _remarksRevision++;
    _prefs.setString('user_remarks', jsonEncode(_userRemarks));
    notifyListeners();
  }

  Map<String, String> get allUserRemarks => Map.unmodifiable(_userRemarks);

  void mergeUserRemarks(Map<String, String> incoming) {
    var changed = false;
    for (final entry in incoming.entries) {
      final uid = entry.key.trim();
      final clean = entry.value.trim();
      if (uid.isEmpty || clean.isEmpty) continue;
      if (_userRemarks[uid] != clean) {
        _userRemarks[uid] = clean;
        changed = true;
      }
    }
    if (!changed) return;
    _remarksRevision++;
    _prefs.setString('user_remarks', jsonEncode(_userRemarks));
    notifyListeners();
  }

  void replaceUserRemarks(Map<String, String> next) {
    _userRemarks = {
      for (final entry in next.entries)
        if (entry.key.trim().isNotEmpty && entry.value.trim().isNotEmpty)
          entry.key.trim(): entry.value.trim(),
    };
    _remarksRevision++;
    _prefs.setString('user_remarks', jsonEncode(_userRemarks));
    notifyListeners();
  }

  int get darkMode => _darkMode;
  bool get isDarkMode => _darkMode == 2;
  double get fontScale => _fontScale;
  int get fontWeightDelta => _fontWeightDelta;
  double get lineHeightScale => _lineHeightScale;
  Map<FontCategory, FontTuning> get fontTuning => Map.unmodifiable(_fontTuning);
  FontTuning tuningOf(FontCategory category) =>
      _fontTuning[category] ?? const FontTuning();
  int get accentColor => _accentColor;
  bool get monetColorEnabled => _monetColorEnabled;
  int get mainTab => _mainTab;
  FeedTabSelection get feedTab => _feedTab;
  String get feedTabKey => _feedTabKey;

  /// 首页可见栏目；null 表示没设置过，全部显示。
  Set<String>? get visibleFeedTabs =>
      _visibleFeedTabs == null ? null : Set.unmodifiable(_visibleFeedTabs!);

  /// 首页栏目自定义排序；null 表示使用默认顺序。
  List<String>? get feedTabOrder =>
      _feedTabOrder == null ? null : List.unmodifiable(_feedTabOrder!);

  /// 顶栏栏目展示方式：平铺 / 折叠。
  FeedTabLayout get feedTabLayout => _feedTabLayout;
  bool get foldedFeedTabs => _feedTabLayout == FeedTabLayout.folded;

  /// 首页顶栏固定按钮：按用户保存的顺序返回当前启用的按钮。
  /// null 表示没配置过（默认全部显示）；空列表表示用户主动全部隐藏。
  List<FeedTopBarButton> get feedTopBarButtons {
    final saved = _feedTopBarButtons;
    if (saved == null) return List.unmodifiable(FeedTopBarButton.values);
    return List.unmodifiable(<FeedTopBarButton>[
      for (final key in saved) ?FeedTopBarButton.fromKey(key),
    ]);
  }

  /// 微博展示风格：卡片 / 扁平。
  StatusDisplayStyle get statusDisplayStyle => _statusDisplayStyle;
  bool get flatStatusStyle => _statusDisplayStyle == StatusDisplayStyle.flat;
  bool get statusColorsMonet => _statusColorsMonet;

  /// 微博底色取色的最终生效值：总开关关闭时，子开关保留但不再生效。
  bool get statusColorsMonetActive => _monetColorEnabled && _statusColorsMonet;
  String get localFollowUid => _localFollowUid;
  bool get localMode => _localMode;
  bool get nearbyCustom => _nearbyCustom;
  String get nearbyPlaceName => _nearbyPlaceName;
  double get nearbyPlaceLat => _nearbyPlaceLat;
  double get nearbyPlaceLon => _nearbyPlaceLon;
  bool get blurEffects => _blurEffects;
  DockGlassPreset get dockGlassStyle => _dockGlassStyle;
  double get dockFrostAmount => _dockFrostAmount;
  double get dockRefractionAmount => _dockRefractionAmount;
  LiquidGlassLevel get liquidGlass => _liquidGlass;
  UiStyle get uiStyle => _uiStyle;
  bool get isM3 => _uiStyle == UiStyle.material3;
  bool get pureBlack => _pureBlack;
  M3ContrastLevel get contrastLevel => _contrastLevel;
  bool get v2WelcomeShown => _v2WelcomeShown;
  bool get predictiveBack => _predictiveBack;
  ColorStyle get colorStyle => _colorStyle;
  ColorStyle get m3ColorStyle => _m3ColorStyle;
  M3GlassMode get m3GlassMode => _m3GlassMode;
  double get m3GlassOpacity => _m3GlassOpacity;
  double get m3GlassBlur => _m3GlassBlur;
  M3GlassConfig get m3GlassConfig => M3GlassConfig(
    mode: _m3GlassMode,
    opacity: _m3GlassOpacity,
    blurScale: _m3GlassBlur,
  );
  M3DockLayout get m3DockLayout => _m3DockLayout;

  /// 当前设计风格实际生效的配色方案（Prism 读 `color_style`，M3 读 `m3_color_style`）。
  ColorStyle get activeColorStyle => isM3 ? _m3ColorStyle : _colorStyle;
  List<int> get accentPalette => List.unmodifiable(_accentPalette);
  double get cornerScale => _cornerScale;
  bool get reduceMotion => _reduceMotion;
  bool get topBarGlassEdge => _topBarGlassEdge;
  DockLayout get dockLayout => _dockLayout;
  bool get autoHideBars => _autoHideBars;
  bool get autoHideBottomBar => _autoHideBottomBar;
  bool get keepTopBar => _keepTopBar;
  String get backgroundImagePath => _backgroundImagePath;
  int get backgroundBlur => _backgroundBlur;
  bool get backgroundMonet => _backgroundMonet;

  /// 背景图取色的最终生效值：总开关关闭时保留子开关，但不再取色或覆盖强调色。
  bool get backgroundMonetActive => _monetColorEnabled && _backgroundMonet;
  int get backgroundSeed => _backgroundSeed;
  bool get backgroundSeedFailed => _backgroundSeedFailed;

  /// 某个用户在本机自定义的个人页头图路径；没设置过是空串。
  String profileCoverFor(String uid) =>
      uid.isEmpty ? '' : (_profileCovers[uid] ?? '');

  /// 顶栏是否随滚动隐藏（「顶栏不隐藏」优先于自动隐藏）。
  bool get topBarHidesOnScroll => _autoHideBars && !_keepTopBar;

  /// 底栏是否随滚动隐藏；手机底栏与顶栏各自独立。
  bool get bottomBarHidesOnScroll => _autoHideBottomBar;

  bool get chromeHidesOnScroll =>
      topBarHidesOnScroll || bottomBarHidesOnScroll;

  /// 液态玻璃最终档位：模糊总开关关掉时整体退回实色。
  LiquidGlassQuality? get liquidGlassQuality => switch (_liquidGlass) {
    LiquidGlassLevel.off => null,
    LiquidGlassLevel.standard =>
      _blurEffects ? LiquidGlassQuality.standard : null,
    LiquidGlassLevel.ultra => _blurEffects ? LiquidGlassQuality.ultra : null,
  };

  bool get glassEnabled => _blurEffects && _liquidGlass != LiquidGlassLevel.off;

  NavigationDockStyle get navigationDockStyle => switch (_dockLayout) {
    DockLayout.floating => NavigationDockStyle.floating,
    DockLayout.fixed => NavigationDockStyle.fixed,
  };

  NavigationDockGlassStyle get navigationDockGlassStyle =>
      _dockGlassStyle == DockGlassPreset.crystal
          ? NavigationDockGlassStyle.crystal(
              frost: _dockFrostAmount,
              refraction: _dockRefractionAmount,
            )
          : const NavigationDockGlassStyle.prism();

  /// 卡片背景是否也跟随壁纸取色（Monet 色调）。
  bool get monetCards => activeColorStyle == ColorStyle.tinted;
  bool get confirmLike => _confirmLike;
  CommentStyle get commentStyle => _commentStyle;

  /// 楼中楼是否使用线程式排布；关闭后保持原来的平铺回复列表。
  bool get commentThreaded => _commentThreaded;

  /// 评论区松紧倍数（0.7–1.6），1.0 是默认间距。
  double get commentSpacing => _commentSpacing;

  /// 微博正文左右边距（0–32dp，默认 16dp）。
  double get statusSidePadding => _statusSidePadding;

  CommentSort get defaultCommentSort => _defaultCommentSort;

  /// 屏幕形态开关：跟随屏幕 / 总是平板 / 总是手机。
  TabletLayout get tabletLayout => _tabletLayout;
  bool get favoriteSync => _favoriteSync;
  bool get confirmExit => _confirmExit;
  bool get quickSwitchAccount => _quickSwitchAccount;
  bool get profileTabAvatar => _profileTabAvatar;
  bool get showComposeFab => _showComposeFab;
  bool get clipboardDetect => _clipboardDetect;
  bool get notifyComments => _notifyComments;
  bool get notifyLikes => _notifyLikes;
  bool get notifyBanner => _notifyBanner;
  NotifyInterval get notifyInterval => _notifyInterval;
  bool get reverseBrowse => _reverseBrowse;
  bool get communityGroupPromptSeen => _communityGroupPromptSeen;
  ImageBrowseQuality get imageBrowseQuality => _imageBrowseQuality;
  DataSaverMode get dataSaverMode => _dataSaverMode;
  bool get dataSaverHideImages => _dataSaverHideImages;
  VideoSpeed get videoSpeed => _videoSpeed;
  /// 记忆的上一次视频清晰度偏好（例如 `1080`、`720`、`480` 或标签名）；空串为自动。
  String get videoQualityPref => _videoQualityPref;
  bool get enableBlock => _enableBlock;
  bool get blockVideoStatus => _blockVideoStatus;
  bool get blockRetweetStatus => _blockRetweetStatus;
  bool get blockPromoLinks => _blockPromoLinks;
  bool get blockEmptyRetweet => _blockEmptyRetweet;
  bool get blockFastRepost => _blockFastRepost;
  bool get backgroundAudio => _backgroundAudio;
  String get videoAspectMode => _videoAspectMode;
  String get translateEndpoint => _translateEndpoint;
  String get translateApiKey => _translateApiKey;
  String get translateModel => _translateModel;
  String get translateTargetLang => _translateTargetLang;
  List<String> get recentEmoticons => List.unmodifiable(_recentEmoticons);
  AppIconShape get iconShape => _iconShape;
  Set<HotBoard> get hotBoards => _hotBoards;
  int get updateCheckedAt => _updateCheckedAt;
  String get skippedUpdate => _skippedUpdate;
  bool get autoCheckUpdate => _autoCheckUpdate;
  String get updateEtag => _updateEtag;
  String get updateCache => _updateCache;

  void applyMainTab(int value) {
    _mainTab = value;
    _prefs.setInt('main_tab', value);
    notifyListeners();
  }

  void pushSearchHistory(String keyword) {
    final query = keyword.trim();
    if (query.isEmpty) return;
    final next = [query, ..._searchHistory.where((item) => item != query)];
    _searchHistory = next.take(searchHistoryLimit).toList();
    _prefs.setString('search_history', encodeSearchHistoryJson(_searchHistory));
    notifyListeners();
  }

  void removeSearchHistory(String keyword) {
    _searchHistory = [
      for (final item in _searchHistory)
        if (item != keyword) item,
    ];
    _prefs.setString('search_history', encodeSearchHistoryJson(_searchHistory));
    notifyListeners();
  }

  void clearSearchHistory() {
    _searchHistory = const [];
    _prefs.setString('search_history', encodeSearchHistoryJson(_searchHistory));
    notifyListeners();
  }

  void applyFeedTab(FeedTabSelection selection) {
    _feedTab = selection;
    _prefs.setString('feed_tab', selection.item.key);
    _prefs.setString('feed_group_gid', selection.group?.gid ?? '');
    _prefs.setString('feed_group_title', selection.group?.title ?? '');
    notifyListeners();
  }

  void applyFeedTabKey(String key) {
    _feedTabKey = key;
    _prefs.setString('feed_tab_key', key);
    notifyListeners();
  }

  void applyVisibleFeedTabs(Iterable<String> keys) {
    _visibleFeedTabs = {...keys};
    _prefs.setStringList('feed_tabs_visible', _visibleFeedTabs!.toList());
    notifyListeners();
  }

  void applyFeedTabOrder(Iterable<String> keys) {
    final seen = <String>{};
    final out = <String>[
      for (final key in keys)
        if (key.isNotEmpty && seen.add(key)) key,
    ];
    _feedTabOrder = out.isEmpty ? null : out;
    if (_feedTabOrder == null) {
      _prefs.remove('feed_tabs_order');
    } else {
      _prefs.setStringList('feed_tabs_order', _feedTabOrder!);
    }
    notifyListeners();
  }

  void applyFeedTabLayout(FeedTabLayout value) {
    if (_feedTabLayout == value) return;
    _feedTabLayout = value;
    _prefs.setString('feed_tab_layout', value.key);
    notifyListeners();
  }

  /// 保存顶栏固定按钮的启用顺序。传空列表表示全部隐藏，不再回退默认。
  void applyFeedTopBarButtons(Iterable<FeedTopBarButton> buttons) {
    final seen = <String>{};
    final out = <String>[
      for (final button in buttons)
        if (seen.add(button.key)) button.key,
    ];
    _feedTopBarButtons = out;
    // 空列表也要写入（区别于从未配置过的 null），否则重启后会恢复成全部显示。
    _prefs.setStringList('feed_topbar_buttons', out);
    notifyListeners();
  }

  void applyStatusDisplayStyle(StatusDisplayStyle value) {
    if (_statusDisplayStyle == value) return;
    _statusDisplayStyle = value;
    _prefs.setString('status_display_style', value.key);
    notifyListeners();
  }

  void applyStatusColorsMonet(bool value) {
    if (_statusColorsMonet == value) return;
    _statusColorsMonet = value;
    _prefs.setBool('status_colors_monet', value);
    notifyListeners();
  }

  /// 换账号时把落在分组上的栏恢复成内置流：分组是账号里的数据，换了号就不存在。
  void clearGroupFeedTab() {
    if (_feedTab.isGroup) {
      applyFeedTab(const FeedTabSelection(FeedTabItem.follow));
    }
    if (_feedTabKey.contains('group_')) {
      applyFeedTabKey(FeedTabItem.follow.key);
    }
  }

  /// 某个账号的首页栏目上次停在哪条微博：`<微博 id>,<卡片下标>,<项内偏移>`。
  ///
  /// 冷启动时先按 id 找回那一条，找不到（比如已经删了）再退回下标。
  ({String id, int index, int offset})? feedAnchor(String owner, String key) {
    final raw = _readStringOrNull(_scopedScrollKey(owner, key));
    if (raw == null) return null;
    final parts = raw.split(',');
    if (parts.length != 3) return null;
    final index = int.tryParse(parts[1]);
    final offset = int.tryParse(parts[2]);
    if (index == null || offset == null) return null;
    return (
      id: parts[0],
      index: math.max(0, index),
      offset: math.max(0, offset),
    );
  }

  void applyFeedAnchor(
    String owner,
    String key,
    String id,
    int index,
    int offset,
  ) {
    _prefs.setString(
      _scopedScrollKey(owner, key),
      '${id.replaceAll(',', '')},${math.max(0, index)},${math.max(0, offset)}',
    );
  }

  void clearFeedScrolls() {
    for (final key in _prefs.getKeys().toList()) {
      if (key.startsWith('scroll_')) _prefs.remove(key);
    }
  }

  void applyNearbyDevice() {
    _nearbyCustom = false;
    _prefs.setBool('nearby_custom', false);
    notifyListeners();
  }

  void applyNearbyPlace(String name, double lat, double lon) {
    _nearbyCustom = true;
    _nearbyPlaceName = name;
    _nearbyPlaceLat = lat;
    _nearbyPlaceLon = lon;
    _prefs
      ..setBool('nearby_custom', true)
      ..setString('nearby_place_name', name)
      ..setDouble('nearby_place_lat', lat)
      ..setDouble('nearby_place_lon', lon);
    notifyListeners();
  }

  void applyMonetCards(bool value) {
    applyColorStyle(value ? ColorStyle.tinted : ColorStyle.soft);
  }

  void applyColorStyle(ColorStyle value) {
    if (_colorStyle == value) return;
    _colorStyle = value;
    _prefs.setInt('color_style', value.index);
    notifyListeners();
  }

  void applyM3ColorStyle(ColorStyle value) {
    if (_m3ColorStyle == value) return;
    _m3ColorStyle = value;
    _prefs.setInt('m3_color_style', value.index);
    notifyListeners();
  }

  void applyM3GlassMode(M3GlassMode value) {
    if (_m3GlassMode == value) return;
    _m3GlassMode = value;
    _prefs.setInt('m3_glass_mode', value.indexValue);
    notifyListeners();
  }

  void applyM3GlassOpacity(double value) {
    final next = normalizeM3GlassOpacity(value);
    if ((_m3GlassOpacity - next).abs() < 0.001) return;
    _m3GlassOpacity = next;
    _prefs.setDouble('m3_glass_opacity', next);
    notifyListeners();
  }

  void applyM3GlassBlur(double value) {
    final next = normalizeM3GlassBlur(value);
    if ((_m3GlassBlur - next).abs() < 0.001) return;
    _m3GlassBlur = next;
    _prefs.setDouble('m3_glass_blur', next);
    notifyListeners();
  }

  void applyM3GlassPreset(M3GlassPreset preset) {
    final changed =
        _m3GlassMode != preset.mode ||
        (_m3GlassOpacity - preset.opacity).abs() >= 0.001 ||
        (_m3GlassBlur - preset.blurScale).abs() >= 0.001;
    if (!changed) return;
    _m3GlassMode = preset.mode;
    _m3GlassOpacity = preset.opacity;
    _m3GlassBlur = preset.blurScale;
    _prefs.setInt('m3_glass_mode', preset.mode.indexValue);
    _prefs.setDouble('m3_glass_opacity', preset.opacity);
    _prefs.setDouble('m3_glass_blur', preset.blurScale);
    notifyListeners();
  }

  void applyM3DockLayout(M3DockLayout value) {
    if (_m3DockLayout == value) return;
    _m3DockLayout = value;
    _prefs.setInt('m3_dock_layout', value.indexValue);
    notifyListeners();
  }

  void applyActiveColorStyle(ColorStyle value) {
    if (isM3) {
      applyM3ColorStyle(value);
    } else {
      applyColorStyle(value);
    }
  }

  void applyUiStyle(UiStyle value) {
    if (_uiStyle == value) return;
    _uiStyle = value;
    _prefs.setInt('ui_style', value.index);
    notifyListeners();
  }

  void applyPureBlack(bool value) {
    if (_pureBlack == value) return;
    _pureBlack = value;
    _prefs.setBool('pure_black', value);
    notifyListeners();
  }

  void applyContrastLevel(M3ContrastLevel value) {
    if (_contrastLevel == value) return;
    _contrastLevel = value;
    _prefs.setInt('contrast_level', value.index);
    notifyListeners();
  }

  void applyV2WelcomeShown(bool value) {
    if (_v2WelcomeShown == value) return;
    _v2WelcomeShown = value;
    _prefs.setBool('v2_welcome_shown', value);
    notifyListeners();
  }

  void applyPredictiveBack(bool value) {
    if (_predictiveBack == value) return;
    _predictiveBack = value;
    _prefs.setBool('predictive_back', value);
    notifyListeners();
  }

  void applyLiquidGlass(LiquidGlassLevel value) {
    if (_liquidGlass == value) return;
    _liquidGlass = value;
    _prefs.setInt('liquid_glass', value.index);
    notifyListeners();
  }

  void applyCornerScale(double value) {
    final next =
        (value.clamp(AppCorners.minScale, AppCorners.maxScale) * 100).round() /
        100;
    if ((_cornerScale - next).abs() < 0.001) return;
    _cornerScale = next;
    _prefs.setDouble('corner_scale', next);
    notifyListeners();
  }

  void applyReduceMotion(bool value) {
    if (_reduceMotion == value) return;
    _reduceMotion = value;
    _prefs.setBool('reduce_motion', value);
    notifyListeners();
  }

  void applyTopBarGlassEdge(bool value) {
    if (_topBarGlassEdge == value) return;
    _topBarGlassEdge = value;
    _prefs.setBool('top_bar_glass_edge', value);
    notifyListeners();
  }

  void applyDockLayout(DockLayout value) {
    if (_dockLayout == value) return;
    _dockLayout = value;
    _prefs.setInt('dock_layout', value.index);
    notifyListeners();
  }

  void applyAutoHideBars(bool value) {
    if (_autoHideBars == value) return;
    _autoHideBars = value;
    _prefs.setBool('auto_hide_bars', value);
    notifyListeners();
  }

  void applyAutoHideBottomBar(bool value) {
    if (_autoHideBottomBar == value) return;
    _autoHideBottomBar = value;
    _prefs.setBool('auto_hide_bottom_bar', value);
    notifyListeners();
  }

  void applyKeepTopBar(bool value) {
    if (_keepTopBar == value) return;
    _keepTopBar = value;
    _prefs.setBool('keep_top_bar', value);
    notifyListeners();
  }

  /// 设定 / 清除背景图路径；换图时旧图的取色种子一并作废。
  void applyBackgroundImage(String path) {
    final next = path.trim();
    if (_backgroundImagePath == next) return;
    _backgroundImagePath = next;
    _backgroundSeed = 0;
    _backgroundSeedFailed = false;
    _prefs
      ..setString('background_image_path', next)
      ..setInt('background_seed', 0);
    notifyListeners();
  }

  void applyBackgroundBlur(int value) {
    final next = normalizeBackgroundBlur(value);
    if (_backgroundBlur == next) return;
    _backgroundBlur = next;
    _prefs.setInt('background_blur', next);
    notifyListeners();
  }

  void applyBackgroundMonet(bool value) {
    if (_backgroundMonet == value) return;
    _backgroundMonet = value;
    _backgroundSeedFailed = false;
    _prefs.setBool('background_monet', value);
    notifyListeners();
  }

  /// 写入从背景图取到的种子色；传 0 清空。
  void applyBackgroundSeed(int argb) {
    final next = argb == 0 ? 0 : (argb | 0xFF000000);
    if (_backgroundSeed == next && !_backgroundSeedFailed) return;
    _backgroundSeed = next;
    _backgroundSeedFailed = false;
    _prefs.setInt('background_seed', next);
    notifyListeners();
  }

  /// 取色没有结果（图片损坏等）：界面给一句提示，不反复重试。
  void markBackgroundSeedFailed() {
    if (_backgroundSeedFailed) return;
    _backgroundSeedFailed = true;
    notifyListeners();
  }

  /// 设定某个 uid 的个人页头图（仅本机）；传空串等于清除。
  void applyProfileCover(String uid, String path) {
    if (uid.isEmpty) return;
    final next = path.trim();
    if (next.isEmpty) {
      clearProfileCover(uid);
      return;
    }
    if (_profileCovers[uid] == next) return;
    _profileCovers = {..._profileCovers, uid: next};
    _prefs.setString('profile_covers', jsonEncode(_profileCovers));
    notifyListeners();
  }

  void clearProfileCover(String uid) {
    if (uid.isEmpty || !_profileCovers.containsKey(uid)) return;
    _profileCovers = {..._profileCovers}..remove(uid);
    if (_profileCovers.isEmpty) {
      _prefs.remove('profile_covers');
    } else {
      _prefs.setString('profile_covers', jsonEncode(_profileCovers));
    }
    notifyListeners();
  }

  void applyAccentPalette(List<int> colors) {
    final next = normalizeAccentPalette(colors);
    if (listEquals(next, _accentPalette)) return;
    _accentPalette = next;
    _prefs.setStringList('accent_palette', [
      for (final color in next) '$color',
    ]);
    notifyListeners();
  }

  void addAccentPaletteColor(int argb) {
    if (argb <= 0) return;
    final argb32 = argb | 0xFF000000;
    if (_accentPalette.contains(argb32)) return;
    applyAccentPalette([argb32, ..._accentPalette]);
  }

  void removeAccentPaletteColor(int argb) {
    final argb32 = argb | 0xFF000000;
    if (!_accentPalette.contains(argb32)) return;
    applyAccentPalette([
      for (final color in _accentPalette)
        if (color != argb32) color,
    ]);
  }

  void clearAccentPalette() => applyAccentPalette(const []);

  void applyBlurEffects(bool value) {
    _blurEffects = value;
    _prefs.setBool('blur_effects', value);
    notifyListeners();
  }

  void applyDockGlassStyle(DockGlassPreset value) {
    if (_dockGlassStyle == value) return;
    _dockGlassStyle = value;
    _prefs.setInt('dock_glass_style', value.index);
    notifyListeners();
  }

  void applyDockFrostAmount(double value) {
    final normalized = normalizeDockGlassAmount(value);
    if ((normalized - _dockFrostAmount).abs() < 0.001) return;
    _dockFrostAmount = normalized;
    _prefs.setDouble('dock_frost_amount', normalized);
    notifyListeners();
  }

  void applyDockRefractionAmount(double value) {
    final normalized = normalizeDockGlassAmount(value);
    if ((normalized - _dockRefractionAmount).abs() < 0.001) return;
    _dockRefractionAmount = normalized;
    _prefs.setDouble('dock_refraction_amount', normalized);
    notifyListeners();
  }

  void resetDockGlass() {
    if (_dockGlassStyle == DockGlassPreset.prism &&
        (_dockFrostAmount - defaultDockFrostAmount).abs() < 0.001 &&
        (_dockRefractionAmount - defaultDockRefractionAmount).abs() < 0.001) {
      return;
    }
    _dockGlassStyle = DockGlassPreset.prism;
    _dockFrostAmount = defaultDockFrostAmount;
    _dockRefractionAmount = defaultDockRefractionAmount;
    _prefs
      ..setInt('dock_glass_style', _dockGlassStyle.index)
      ..setDouble('dock_frost_amount', _dockFrostAmount)
      ..setDouble('dock_refraction_amount', _dockRefractionAmount);
    notifyListeners();
  }

  void applyConfirmLike(bool value) {
    _confirmLike = value;
    _prefs.setBool('confirm_like', value);
    notifyListeners();
  }

  void applyFavoriteSync(bool value) {
    _favoriteSync = value;
    _prefs.setBool('favorite_sync', value);
    notifyListeners();
  }

  void applyConfirmExit(bool value) {
    _confirmExit = value;
    _prefs.setBool('confirm_exit', value);
    notifyListeners();
  }

  void applyCommentStyle(CommentStyle value) {
    if (_commentStyle == value) return;
    _commentStyle = value;
    _prefs.setString('comment_style', value.key);
    notifyListeners();
  }

  void applyCommentThreaded(bool value) {
    if (_commentThreaded == value) return;
    _commentThreaded = value;
    _prefs.setBool('comment_threaded', value);
    notifyListeners();
  }

  /// 改评论区松紧：按 5% 取整后落盘，1.0 与默认完全一致。
  void applyCommentSpacing(double value) {
    final next = normalizeCommentSpacing(value);
    if ((_commentSpacing - next).abs() < 0.001) return;
    _commentSpacing = next;
    _prefs.setDouble('comment_spacing', next);
    notifyListeners();
  }

  void applyStatusSidePadding(double value) {
    final next = value
        .clamp(minStatusSidePadding, maxStatusSidePadding)
        .roundToDouble();
    if ((_statusSidePadding - next).abs() < 0.001) return;
    _statusSidePadding = next;
    _prefs.setDouble('status_side_padding', next);
    notifyListeners();
  }

  void applyDefaultCommentSort(CommentSort value) {
    if (_defaultCommentSort == value) return;
    _defaultCommentSort = value;
    _prefs.setString('default_comment_sort', value.name);
    notifyListeners();
  }

  /// 钉住屏幕形态。只影响骨架（侧栏 / 双栏 / 内容列），主壳收到通知后当场重排。
  void applyTabletLayout(TabletLayout value) {
    if (_tabletLayout == value) return;
    _tabletLayout = value;
    _prefs.setInt('tablet_layout', value.index);
    notifyListeners();
  }

  void applyQuickSwitchAccount(bool value) {
    _quickSwitchAccount = value;
    _prefs.setBool('quick_switch_account', value);
    notifyListeners();
  }

  void applyNotifyComments(bool value) {
    if (_notifyComments == value) return;
    _notifyComments = value;
    _prefs.setBool('notify_comments', value);
    notifyListeners();
  }

  void applyNotifyLikes(bool value) {
    if (_notifyLikes == value) return;
    _notifyLikes = value;
    _prefs.setBool('notify_likes', value);
    notifyListeners();
  }

  void applyNotifyBanner(bool value) {
    if (_notifyBanner == value) return;
    _notifyBanner = value;
    _prefs.setBool('notify_banner', value);
    notifyListeners();
  }

  void applyNotifyInterval(NotifyInterval value) {
    if (_notifyInterval == value) return;
    _notifyInterval = value;
    _prefs.setInt('notify_interval', value.minutes);
    notifyListeners();
  }

  void applyProfileTabAvatar(bool value) {
    _profileTabAvatar = value;
    _prefs.setBool('profile_tab_avatar', value);
    notifyListeners();
  }

  void applyShowComposeFab(bool value) {
    if (_showComposeFab == value) return;
    _showComposeFab = value;
    _prefs.setBool('show_compose_fab', value);
    notifyListeners();
  }

  void applyClipboardDetect(bool value) {
    if (_clipboardDetect == value) return;
    _clipboardDetect = value;
    _prefs.setBool('clipboard_detect', value);
    notifyListeners();
  }

  void applyReverseBrowse(bool value) {
    if (_reverseBrowse == value) return;
    _reverseBrowse = value;
    _prefs.setBool('reverse_browse', value);
    notifyListeners();
  }

  void applyCommunityGroupPromptSeen(bool value) {
    if (_communityGroupPromptSeen == value) return;
    _communityGroupPromptSeen = value;
    _prefs.setBool('community_group_prompt_seen', value);
    notifyListeners();
  }

  void applyImageBrowseQuality(ImageBrowseQuality value) {
    _imageBrowseQuality = value;
    _prefs.setString('image_browse_quality', value.key);
    notifyListeners();
  }

  void applyDataSaverMode(DataSaverMode value) {
    if (_dataSaverMode == value) return;
    _dataSaverMode = value;
    _prefs.setString('data_saver_mode', value.key);
    notifyListeners();
  }

  void applyDataSaverHideImages(bool value) {
    if (_dataSaverHideImages == value) return;
    _dataSaverHideImages = value;
    _prefs.setBool('data_saver_hide_images', value);
    notifyListeners();
  }

  void applyVideoSpeed(VideoSpeed value) {
    _videoSpeed = value;
    _prefs.setDouble('video_speed', value.rate);
    notifyListeners();
  }

  void applyIconShape(AppIconShape value) {
    _iconShape = value;
    _prefs.setString('icon_shape', value.key);
    notifyListeners();
  }

  void applyHotBoards(Set<HotBoard> value) {
    _hotBoards = {
      for (final board in HotBoard.values)
        if (value.contains(board)) board,
    };
    _prefs.setString(
      'hot_boards',
      _hotBoards.map((b) => b.filterType).join(','),
    );
    notifyListeners();
  }

  void applyLocalFollowUid(String uid) {
    _localFollowUid = uid;
    _prefs.setString('local_follow_uid', uid);
    notifyListeners();
  }

  void applyLocalMode(bool value) {
    _localMode = value;
    _prefs.setBool('local_mode', value);
    notifyListeners();
  }

  void applyUpdateCheckedAt(int value) {
    _updateCheckedAt = value;
    _prefs.setInt('update_checked_at', value);
  }

  void applySkippedUpdate(String value) {
    _skippedUpdate = value;
    _prefs.setString('skipped_update', value);
    notifyListeners();
  }

  void applyAutoCheckUpdate(bool value) {
    _autoCheckUpdate = value;
    _prefs.setBool('auto_check_update', value);
    notifyListeners();
  }

  void applyUpdateCache(String etag, String body) {
    _updateEtag = etag;
    _updateCache = body;
    _prefs
      ..setString('update_etag', etag)
      ..setString('update_cache', body);
  }

  void applyVideoQualityPref(String value) {
    final clean = value.trim();
    if (_videoQualityPref == clean) return;
    _videoQualityPref = clean;
    if (clean.isEmpty) {
      _prefs.remove('video_quality_pref');
    } else {
      _prefs.setString('video_quality_pref', clean);
    }
    notifyListeners();
  }

  void applyEnableBlock(bool value) {
    if (_enableBlock == value) return;
    _enableBlock = value;
    _prefs.setBool('enable_block', value);
    notifyListeners();
  }

  void applyBlockVideoStatus(bool value) {
    if (_blockVideoStatus == value) return;
    _blockVideoStatus = value;
    _prefs.setBool('block_video_status', value);
    notifyListeners();
  }

  void applyBlockRetweetStatus(bool value) {
    if (_blockRetweetStatus == value) return;
    _blockRetweetStatus = value;
    _prefs.setBool('block_retweet_status', value);
    notifyListeners();
  }

  void applyBlockPromoLinks(bool value) {
    if (_blockPromoLinks == value) return;
    _blockPromoLinks = value;
    _prefs.setBool('block_promo_links', value);
    notifyListeners();
  }

  void applyBlockEmptyRetweet(bool value) {
    if (_blockEmptyRetweet == value) return;
    _blockEmptyRetweet = value;
    _prefs.setBool('block_empty_retweet', value);
    notifyListeners();
  }

  void applyBlockFastRepost(bool value) {
    if (_blockFastRepost == value) return;
    _blockFastRepost = value;
    _prefs.setBool('block_fast_repost', value);
    notifyListeners();
  }

  void applyBackgroundAudio(bool value) {
    if (_backgroundAudio == value) return;
    _backgroundAudio = value;
    _prefs.setBool('background_audio', value);
    notifyListeners();
  }

  void applyVideoAspectMode(String value) {
    final clean = value.trim().isEmpty ? 'fit' : value.trim();
    if (_videoAspectMode == clean) return;
    _videoAspectMode = clean;
    _prefs.setString('video_aspect_mode', clean);
    notifyListeners();
  }

  void applyTranslateConfig({
    String? endpoint,
    String? apiKey,
    String? model,
    String? targetLang,
  }) {
    if (endpoint != null) {
      _translateEndpoint = endpoint.trim();
      _prefs.setString('translate_endpoint', _translateEndpoint);
    }
    if (apiKey != null) {
      _translateApiKey = apiKey.trim();
      _prefs.setString('translate_api_key', _translateApiKey);
    }
    if (model != null) {
      _translateModel = model.trim();
      _prefs.setString('translate_model', _translateModel);
    }
    if (targetLang != null && targetLang.trim().isNotEmpty) {
      _translateTargetLang = targetLang.trim();
      _prefs.setString('translate_target_lang', _translateTargetLang);
    }
    notifyListeners();
  }

  void recordRecentEmoticon(String phrase) {
    final clean = phrase.trim();
    if (clean.isEmpty) return;
    final next = [
      clean,
      ..._recentEmoticons.where((item) => item != clean),
    ].take(24).toList();
    _recentEmoticons = next;
    _prefs.setStringList('recent_emoticons', next);
    notifyListeners();
  }

  void applyDarkMode(int value) {
    _darkMode = value % 3;
    _prefs.setInt('dark_mode', _darkMode);
    notifyListeners();
  }

  void applyFontScale(double value) {
    final normalized = normalizeFontScale(value);
    if ((normalized - _fontScale).abs() < 0.001) return;
    _fontScale = normalized;
    _prefs.setDouble('font_scale', normalized);
    notifyListeners();
  }

  void applyFontWeightDelta(int value) {
    final normalized = normalizeFontWeightDelta(value);
    if (normalized == _fontWeightDelta) return;
    _fontWeightDelta = normalized;
    _prefs.setInt('font_weight_delta', normalized);
    notifyListeners();
  }

  void applyLineHeightScale(double value) {
    final normalized = normalizeLineHeightScale(value);
    if ((normalized - _lineHeightScale).abs() < 0.001) return;
    _lineHeightScale = normalized;
    _prefs.setDouble('line_height_scale', normalized);
    notifyListeners();
  }

  void applyFontTuning(FontCategory category, FontTuning tuning) {
    if (tuningOf(category) == tuning) return;
    _fontTuning = normalizeFontTuning({..._fontTuning, category: tuning});
    if (isDefaultFontTuning(_fontTuning)) {
      _prefs.remove('font_tuning');
    } else {
      _prefs.setString('font_tuning', encodeFontTuning(_fontTuning));
    }
    notifyListeners();
  }

  void adjustFontTuning(
    FontCategory category, {
    int scaleSteps = 0,
    FontWeightChoice? weight,
  }) {
    final current = tuningOf(category);
    applyFontTuning(
      category,
      current.copyWith(
        scale: stepFontTuning(current.scale, scaleSteps),
        weight: weight ?? current.weight,
      ),
    );
  }

  void resetFontTuning() {
    if (isDefaultFontTuning(_fontTuning)) return;
    _fontTuning = defaultFontTuning;
    _prefs.remove('font_tuning');
    notifyListeners();
  }

  void resetTypography() {
    if ((_fontScale - 1.0).abs() < 0.001 &&
        _fontWeightDelta == 0 &&
        (_lineHeightScale - 1.0).abs() < 0.001 &&
        isDefaultFontTuning(_fontTuning)) {
      return;
    }
    _fontScale = 1.0;
    _fontWeightDelta = 0;
    _lineHeightScale = 1.0;
    _fontTuning = defaultFontTuning;
    _prefs
      ..setDouble('font_scale', 1.0)
      ..setInt('font_weight_delta', 0)
      ..setDouble('line_height_scale', 1.0)
      ..remove('font_tuning');
    notifyListeners();
  }

  void applyAccentColor(int argb) {
    final normalized = (argb == 0 || argb == accentHueCycle)
        ? argb
        : (argb | 0xFF000000);
    _accentColor = normalized;
    _prefs.setInt('accent_color', normalized);
    notifyListeners();
  }

  /// 所有 Monet 取色的总开关。关掉后保留各个子开关与已选强调色，
  /// 只停止系统壁纸取色、背景图取色与微博底色取色的生效。
  void applyMonetColorEnabled(bool value) {
    if (_monetColorEnabled == value) return;
    _monetColorEnabled = value;
    _prefs.setBool('monet_color_enabled', value);
    notifyListeners();
  }

  double cycleFontScale() {
    const scales = [0.85, 1.0, 1.15, 1.3];
    final index = scales.indexWhere((s) => (s - _fontScale).abs() < 0.01);
    final next = scales[(index < 0 ? 1 : index + 1) % scales.length];
    applyFontScale(next);
    return next;
  }

  int cycleDarkMode() {
    final next = (_darkMode + 1) % 3;
    applyDarkMode(next);
    return next;
  }

  static String _scopedScrollKey(String owner, String key) =>
      'scroll_v2_${owner.isEmpty ? 'guest' : owner}_$key';
}

/// `null` 表示从没设置过（默认全部显示）；空串表示用户明确全不勾，热搜区块隐藏。
Set<HotBoard> parseHotBoards(String? raw) {
  if (raw == null) return HotBoard.values.toSet();
  if (raw.trim().isEmpty) return {};
  final keys = raw.split(',').map((k) => k.trim()).where((k) => k.isNotEmpty).toSet();
  return {
    for (final board in HotBoard.values)
      if (keys.contains(board.filterType)) board,
  };
}

List<String> parseSearchHistoryJson(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    final out = <String>[];
    for (final item in decoded) {
      final text = item.toString().trim();
      if (text.isNotEmpty && !out.contains(text)) {
        out.add(text);
        if (out.length >= Settings.searchHistoryLimit) break;
      }
    }
    return out;
  } on Object {
    return const [];
  }
}

String encodeSearchHistoryJson(List<String> history) => jsonEncode(history);
