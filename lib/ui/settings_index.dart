import 'package:flutter/widgets.dart';

import 'routes.dart';
import 'widgets/donation_dialog.dart';

/// 设置页搜索索引条目：支持中文标题、分组、说明、常用别名与拼音首字母匹配。
class SettingsSearchEntry {
  const SettingsSearchEntry({
    required this.title,
    required this.section,
    required this.subtitle,
    required this.keywords,
    required this.onOpen,
  });

  final String title;
  final String section;
  final String subtitle;
  final List<String> keywords;
  final void Function(BuildContext context) onOpen;

  bool matches(String rawQuery) {
    final q = rawQuery.trim().toLowerCase();
    if (q.isEmpty) return false;
    final parts = q.split(RegExp(r'\s+')).where((e) => e.isNotEmpty);
    final haystack = [
      title,
      section,
      subtitle,
      ...keywords,
    ].join(' ').toLowerCase();
    return parts.every(haystack.contains);
  }
}

/// 全部二级设置细项的中文 + 别名 + 拼音首字母索引。
///
/// 每个条目跳到包含该项的二级页，避免后续子页内部重排导致索引失效。
const List<SettingsSearchEntry> settingsSearchIndex = [
  // ---------------------------------------------------------------------------
  // 外观与布局 → 主题与外观（UiStyleSettingsPage）
  // ---------------------------------------------------------------------------
  SettingsSearchEntry(
    title: '主题与外观',
    section: '外观与布局',
    subtitle: 'Prism 液态玻璃 / M3 Expressive 双风格、深浅色、配色、纯黑、圆角与动效',
    keywords: [
      'zt',
      'ys',
      'wg',
      'mdglass',
      'm3',
      'prism',
      '主题',
      '外观',
      '界面风格',
      '风格',
      '双风格',
      '液态玻璃',
    ],
    onOpen: openUiStyleSettings,
  ),
  SettingsSearchEntry(
    title: '深色模式',
    section: '主题与外观',
    subtitle: '跟随系统 / 浅色 / 深色 三态切换',
    keywords: ['sm', 'ss', 'qs', '深色', '浅色', '跟随系统', '暗黑', '夜间', '主题'],
    onOpen: openUiStyleSettings,
  ),
  SettingsSearchEntry(
    title: '强调色',
    section: '主题与外观',
    subtitle: '选择整套界面的主强调色，支持自定义十六进制与 Monet 壁纸色；可一键关闭全部 Monet 取色',
    keywords: ['qds', 'qzd', 'ys', '强调色', '主题色', '颜色', '换色', 'monet', 'jeb', '关闭取色'],
    onOpen: openUiStyleSettings,
  ),
  SettingsSearchEntry(
    title: '自定义调色盘',
    section: '主题与外观',
    subtitle: '自己调任意强调色并收藏成常用色板',
    keywords: ['zdy', 'tsb', 'sp', '调色盘', '色板', '收藏', '自定义颜色', '强调色'],
    onOpen: openSettingsPalette,
  ),
  SettingsSearchEntry(
    title: '配色风格',
    section: '主题与外观',
    subtitle: '鲜明 / 微染 / 柔和 / 单色；M3 另有表现力与品牌保真',
    keywords: ['ps', 'fg', '配色', '风格', '鲜明', '微染', '柔和', '单色', '保真', '表现力'],
    onOpen: openUiStyleSettings,
  ),
  SettingsSearchEntry(
    title: 'AMOLED 纯黑深色',
    section: '主题与外观',
    subtitle: '深色模式下启用纯黑背景与分层容器（双风格共享）',
    keywords: ['ch', 'amoled', '纯黑', '黑色', '深色', '纯黑模式'],
    onOpen: openUiStyleSettings,
  ),
  SettingsSearchEntry(
    title: '对比度档位',
    section: '主题与外观',
    subtitle: '标准 / 中等 / 高对比度，双风格共享',
    keywords: ['dbd', 'db', '对比度', '对比', '无障碍', '可读性'],
    onOpen: openUiStyleSettings,
  ),
  SettingsSearchEntry(
    title: '液态玻璃档位',
    section: '主题与外观',
    subtitle: '关闭 / 标准 / 超高，顶栏与底栏共用',
    keywords: ['yt', 'bl', '档位', '液态玻璃', '玻璃', '折射'],
    onOpen: openUiStyleSettings,
  ),
  SettingsSearchEntry(
    title: '顶栏毛玻璃模糊',
    section: '主题与外观',
    subtitle: '顶栏与玻璃面的实时模糊开关',
    keywords: ['db', 'mh', '模糊', '毛玻璃', '顶栏', '玻璃', '模糊效果'],
    onOpen: openUiStyleSettings,
  ),
  SettingsSearchEntry(
    title: '顶栏玻璃描边',
    section: '主题与外观',
    subtitle: '暗色模式下顶栏下沿的一圈亮边',
    keywords: ['db', 'mb', '描边', '顶栏', '玻璃', '边线'],
    onOpen: openUiStyleSettings,
  ),
  SettingsSearchEntry(
    title: '应用图标',
    section: '主题与外观',
    subtitle: '切换圆角矩形 / 圆形桌面应用图标',
    keywords: ['yy', 'tb', '图标', '桌面图标', '圆角图标', '圆形图标'],
    onOpen: openUiStyleSettings,
  ),
  SettingsSearchEntry(
    title: 'M3 毛玻璃透明',
    section: '主题与外观',
    subtitle: 'M3 顶栏 / 底栏 / 弹窗 / 弹层的透明度、磨砂模糊度与预设',
    keywords: ['m3', 'mh', '毛玻璃', '透明', '模糊', '不透明度', '预设', '玻璃', '色调'],
    onOpen: openUiStyleSettings,
  ),
  SettingsSearchEntry(
    title: '界面圆角',
    section: '主题与外观',
    subtitle: '全局圆角比例滑杆，0% 为直角',
    keywords: ['yj', 'ym', '圆角', '直角', '形状', '圆角比例'],
    onOpen: openUiStyleSettings,
  ),
  SettingsSearchEntry(
    title: '微博正文左右边距',
    section: '主题与外观',
    subtitle: '统一调整所有微博列表与详情页正文两侧留白（0–32dp）',
    keywords: ['wb', 'zw', 'bj', '边距', '左右', '留白', '正文', '微博', '宽度'],
    onOpen: openUiStyleSettings,
  ),
  SettingsSearchEntry(
    title: '减少界面动效',
    section: '主题与外观',
    subtitle: '页面转场、底栏弹簧、刷新、横幅与液态玻璃过渡改为即时切换',
    keywords: ['jd', 'dx', '动效', '动画', '减少', '转场', '弱动画'],
    onOpen: openUiStyleSettings,
  ),

  // ---------------------------------------------------------------------------
  // 外观与布局 → 背景与头图（BackgroundSettingsPage）
  // ---------------------------------------------------------------------------
  SettingsSearchEntry(
    title: '背景与头图',
    section: '外观与布局',
    subtitle: '全局背景图、模糊度与 Monet 取色；个人页本地头图',
    keywords: ['bj', 'tt', 'mh', 'qt', '背景', '头图', '壁纸', '封面', '模糊', '取色'],
    onOpen: openBackgroundSettings,
  ),
  SettingsSearchEntry(
    title: '自定义背景',
    section: '背景与头图',
    subtitle: '从相册选择整页背景图，可调模糊度与 Monet 取色',
    keywords: ['zdy', 'bj', '背景', '背景图', '壁纸', '模糊', 'monet', '取色'],
    onOpen: openBackgroundSettings,
  ),
  SettingsSearchEntry(
    title: '个人页头图',
    section: '背景与头图',
    subtitle: '为自己的主页更换本地头图，仅本机生效、不同步到微博',
    keywords: ['gr', 'tt', '个人页', '头图', '主页', '封面', '个人主页'],
    onOpen: openBackgroundSettings,
  ),

  // ---------------------------------------------------------------------------
  // 外观与布局 → 字体与排版（FontSettingsPage）
  // ---------------------------------------------------------------------------
  SettingsSearchEntry(
    title: '字体与排版',
    section: '外观与布局',
    subtitle: '全局缩放、行距与博主名 / 正文 / 转发 / 评论 / 楼中楼分类字号字重微调',
    keywords: ['zt', 'ys', 'hj', 'hg', '字体', '排版', '字号', '字重', '缩放', '粗细', '行距', '行高'],
    onOpen: openFontSettings,
  ),
  SettingsSearchEntry(
    title: '全局缩放',
    section: '字体与排版',
    subtitle: '整体字号缩放与一键重置',
    keywords: ['qj', 'sf', '全局', '缩放', '字号', '整体'],
    onOpen: openFontSettings,
  ),
  SettingsSearchEntry(
    title: '行距',
    section: '字体与排版',
    subtitle: '80%–140% 按默认行高比例调整正文、转发与评论行距',
    keywords: ['hj', 'hg', 'jj', '行距', '行高', '间距', '排版'],
    onOpen: openFontSettings,
  ),
  SettingsSearchEntry(
    title: '分类字号微调',
    section: '字体与排版',
    subtitle: '博主名 / 正文 / 转发 / 评论 / 楼中楼 的字号与字重',
    keywords: ['fl', 'zt', 'zh', '分类', '微调', '字号', '字重', '博主', '正文', '转发', '评论', '楼中楼'],
    onOpen: openFontSettings,
  ),

  // ---------------------------------------------------------------------------
  // 外观与布局 → 布局与导航（SettingsLayoutPage）
  // ---------------------------------------------------------------------------
  SettingsSearchEntry(
    title: '布局与导航',
    section: '外观与布局',
    subtitle: '平板模式、底栏样式 / 液态玻璃 / M3 底栏形态、底栏头像、滚动显隐与手势退出',
    keywords: ['bj', 'dh', '布局', '导航', '底栏', '顶栏', '屏幕', '形态', '滚动', '头像'],
    onOpen: openSettingsLayout,
  ),
  SettingsSearchEntry(
    title: '平板模式',
    section: '布局与导航',
    subtitle: '跟随屏幕 / 总是平板 / 总是手机三态，行内开关一键钉住形态',
    keywords: ['pbms', 'pb', 'pt', 'sj', '平板', '手机', '侧栏', '双栏', '跟随屏幕'],
    onOpen: openSettingsLayout,
  ),
  SettingsSearchEntry(
    title: '底栏样式',
    section: '布局与导航',
    subtitle: 'Prism 悬浮式胶囊 / 固定式通栏',
    keywords: ['dl', 'ys', '底栏', '悬浮', '固定', '胶囊', '通栏', '导航栏'],
    onOpen: openSettingsLayout,
  ),
  SettingsSearchEntry(
    title: '底栏液态玻璃样式',
    section: '布局与导航',
    subtitle: 'Prism 磨砂 / 清透液态玻璃，磨砂与折射比例',
    keywords: ['dl', 'yt', 'bl', '液态玻璃', '磨砂', '折射', '底栏', '玻璃'],
    onOpen: openDockGlassSettings,
  ),
  SettingsSearchEntry(
    title: 'M3 底栏形态',
    section: '布局与导航',
    subtitle: 'M3 固定式通栏 / 悬浮毛玻璃胶囊',
    keywords: ['m3', 'dl', '底栏', '形态', '胶囊', '导航栏'],
    onOpen: openSettingsLayout,
  ),
  SettingsSearchEntry(
    title: '底栏「我」显示头像',
    section: '布局与导航',
    subtitle: '关闭后底栏「我」显示默认图标，不显示用户头像',
    keywords: ['dl', 'tx', 'w', 'yc', '底栏', '头像', '用户头像', '我', '不显示', '隐藏', '图标'],
    onOpen: openSettingsLayout,
  ),
  SettingsSearchEntry(
    title: '显示发帖悬浮按钮',
    section: '布局与导航',
    subtitle: '首页右下角显示发微博 FAB（长按打开草稿箱）',
    keywords: [
      'fab',
      'ft',
      'fwb',
      'xf',
      'an',
      '发帖',
      '发微博',
      '写微博',
      '悬浮按钮',
      '右下角',
      '按钮',
      '隐藏',
      '显示',
    ],
    onOpen: openSettingsLayout,
  ),
  SettingsSearchEntry(
    title: '自动隐藏顶栏',
    section: '布局与导航',
    subtitle: '向下浏览时收起顶栏，回滑或到顶时重新出现',
    keywords: ['zd', 'yc', 'db', '顶栏', '自动隐藏', '滚动', '收起'],
    onOpen: openSettingsLayout,
  ),
  SettingsSearchEntry(
    title: '自动隐藏底栏',
    section: '布局与导航',
    subtitle: '底栏跟着向下滑走，回滑或到顶时回来',
    keywords: ['zd', 'yc', 'dl', '底栏', '自动隐藏', '滚动', '收起'],
    onOpen: openSettingsLayout,
  ),
  SettingsSearchEntry(
    title: '顶栏不隐藏',
    section: '布局与导航',
    subtitle: '开启后无论怎么滚动，顶栏都常驻',
    keywords: ['db', 'bx', '顶栏', '常驻', '不隐藏', '滚动'],
    onOpen: openSettingsLayout,
  ),
  SettingsSearchEntry(
    title: '预测性返回手势',
    section: '布局与导航',
    subtitle: '边缘侧滑实时预览页面与弹层返回（兼容国产 ROM）',
    keywords: ['yc', 'fh', 'ss', '手势', '返回', '预测', '侧滑', 'android'],
    onOpen: openSettingsLayout,
  ),
  SettingsSearchEntry(
    title: '退出前二次确认',
    section: '布局与导航',
    subtitle: '开启后首次返回提示“再次返回以回到桌面”',
    keywords: ['tc', 'qr', 'ec', '退出', '二次确认', '桌面', '返回'],
    onOpen: openSettingsLayout,
  ),

  // ---------------------------------------------------------------------------
  // 内容与体验 → 浏览与显示（SettingsBrowsePage）
  // ---------------------------------------------------------------------------
  SettingsSearchEntry(
    title: '浏览与显示',
    section: '内容与体验',
    subtitle: '微博栏目、展示风格、热搜榜、图片画质、省流无图、视频播放与翻译',
    keywords: ['ll', 'xs', '浏览', '显示', '栏目', '热搜', '省流', '视频', '翻译'],
    onOpen: openSettingsBrowse,
  ),
  SettingsSearchEntry(
    title: '微博页栏目',
    section: '浏览与显示',
    subtitle: '勾选显隐并拖动排序关注 / 推荐 / 原创 / 分组等栏目',
    keywords: ['lm', 'px', '栏目', '排序', '显隐', '关注', '推荐', '分组'],
    onOpen: openSettingsBrowse,
  ),
  SettingsSearchEntry(
    title: '栏目展示方式',
    section: '浏览与显示',
    subtitle: '平铺栏目条 / 折叠双胶囊切换',
    keywords: ['lm', 'zs', 'zd', 'pp', '栏目', '折叠', '平铺', '双胶囊'],
    onOpen: openSettingsBrowse,
  ),
  SettingsSearchEntry(
    title: '微博展示风格',
    section: '浏览与显示',
    subtitle: '卡片风格 / 扁平风格切换',
    keywords: ['wb', 'zs', 'fg', '卡片', '扁平', '展示', '风格'],
    onOpen: openSettingsBrowse,
  ),
  SettingsSearchEntry(
    title: '顶栏固定按钮',
    section: '浏览与显示',
    subtitle: '首页顶栏按钮排序与显隐：超话 / 历史 / 收藏 / 搜索 / 设置',
    keywords: [
      'dy',
      'gd',
      'an',
      'dj',
      '顶栏',
      '按钮',
      '固定',
      '排序',
      '显隐',
      '增删',
      '超话',
      '历史',
      '收藏',
      '搜索',
      '设置',
    ],
    onOpen: openSettingsBrowse,
  ),
  SettingsSearchEntry(
    title: '逆序浏览',
    section: '浏览与显示',
    subtitle: '刷新后新微博插在当前微博上方，从下往上浏览',
    keywords: ['nx', 'dl', 'll', '逆序', '倒序', '浏览', '从下往上', '新微博', '刷新'],
    onOpen: openSettingsBrowse,
  ),
  SettingsSearchEntry(
    title: '微博底色跟随 Monet',
    section: '浏览与显示',
    subtitle: '微博列表 / 详情页底色按主题取色，关掉恢复中性底色',
    keywords: ['wb', 'ds', 'ms', 'monet', '底色', '取色', '微博', '配色'],
    onOpen: openSettingsBrowse,
  ),
  SettingsSearchEntry(
    title: '附近城市',
    section: '浏览与显示',
    subtitle: '跟随设备定位或手动选择附近城市',
    keywords: ['fj', 'cs', '附近', '城市', '定位', '位置'],
    onOpen: openNearby,
  ),
  SettingsSearchEntry(
    title: '热搜榜',
    section: '浏览与显示',
    subtitle: '选择发现页要显示的热搜榜单分类',
    keywords: ['rs', 'rb', '热搜', '榜单', '发现', '热榜'],
    onOpen: openSettingsBrowse,
  ),
  SettingsSearchEntry(
    title: '看图默认画质',
    section: '浏览与显示',
    subtitle: '设置打开大图查看器时的默认清晰度',
    keywords: ['kt', 'hz', 'tp', '画质', '原图', '大图', '清晰度', '图片'],
    onOpen: openSettingsBrowse,
  ),
  SettingsSearchEntry(
    title: '省流 / 无图模式',
    section: '浏览与显示',
    subtitle: '关闭 / 仅移动网络 / 始终开启，可选择隐藏图片点按加载',
    keywords: ['sl', 'wt', 'tp', '省流', '无图', '流量', '隐藏图片', '点按加载'],
    onOpen: openSettingsBrowse,
  ),
  SettingsSearchEntry(
    title: '视频倍速',
    section: '浏览与显示',
    subtitle: '设置视频播放器默认播放倍速',
    keywords: ['sp', 'bs', '视频', '倍速', '速度', '播放'],
    onOpen: openSettingsBrowse,
  ),
  SettingsSearchEntry(
    title: '视频默认清晰度',
    section: '浏览与显示',
    subtitle: '自动 / 1080P / 720P / 480P / 360P',
    keywords: ['sp', 'qxd', '视频', '清晰度', '1080', '720', '超清', '高清'],
    onOpen: openSettingsBrowse,
  ),
  SettingsSearchEntry(
    title: '后台音频播放',
    section: '浏览与显示',
    subtitle: '切到后台或息屏时保持视频声音继续播放',
    keywords: ['ht', 'yp', 'bf', '后台', '音频', '听声音', '息屏', '视频'],
    onOpen: openSettingsBrowse,
  ),
  SettingsSearchEntry(
    title: '翻译引擎设置',
    section: '浏览与显示',
    subtitle: '优先微博翻译，可自定义 OpenAI 兼容或 DeepL 端点',
    keywords: ['fy', 'yq', '翻译', 'openai', 'deepl', '接口', 'api', '目标语言'],
    onOpen: openSettingsBrowse,
  ),
  SettingsSearchEntry(
    title: '默认评论排序',
    section: '浏览与显示',
    subtitle: '按热度（默认） / 按时间（最新在前）',
    keywords: ['px', 'pl', '评论', '排序', '热度', '最新', '时间'],
    onOpen: openSettingsBrowse,
  ),

  // ---------------------------------------------------------------------------
  // 内容与体验 → 评论区样式（SettingsCommentPage）
  // ---------------------------------------------------------------------------
  SettingsSearchEntry(
    title: '评论区样式',
    section: '内容与体验',
    subtitle: '卡片 / 融合版式、线程式 / 平铺楼中楼切换，附实时预览',
    keywords: ['plq', 'ys', '评论', '样式', '卡片', '融合', '线程', '平铺', '楼中楼', '预览', '评论区'],
    onOpen: openSettingsComment,
  ),
  SettingsSearchEntry(
    title: '评论行距与留白',
    section: '评论区样式',
    subtitle: '70%–160% 实时调整楼层间距与留白',
    keywords: ['hj', 'lb', 'jj', '行距', '留白', '间距', '楼距', '评论'],
    onOpen: openSettingsComment,
  ),

  // ---------------------------------------------------------------------------
  // 内容与体验 → 互动与习惯（SettingsInteractionPage）
  // ---------------------------------------------------------------------------
  SettingsSearchEntry(
    title: '互动与习惯',
    section: '内容与体验',
    subtitle: '点赞确认、收藏同步、长按切号、剪贴板与本地关注取数账号',
    keywords: ['hd', 'xg', '互动', '习惯', '点赞', '收藏', '切号', '剪贴板'],
    onOpen: openSettingsInteraction,
  ),
  SettingsSearchEntry(
    title: '点赞前确认',
    section: '内容与体验',
    subtitle: '点爱心后先问一句，避免手滑',
    keywords: ['dz', 'qr', '点赞', '确认', '防误触', '爱心'],
    onOpen: openSettingsInteraction,
  ),
  SettingsSearchEntry(
    title: '收藏同步到微博',
    section: '内容与体验',
    subtitle: '收藏时同时写进微博收藏夹',
    keywords: ['sc', 'tb', '收藏', '同步', '微博'],
    onOpen: openSettingsInteraction,
  ),
  SettingsSearchEntry(
    title: '长按「我」快捷切号',
    section: '内容与体验',
    subtitle: '长按底部「我」快速切换已保存账号',
    keywords: ['ca', 'qh', '长按', '切号', '切换账号', '多账号'],
    onOpen: openSettingsInteraction,
  ),
  SettingsSearchEntry(
    title: '剪贴板微博链接检测',
    section: '内容与体验',
    subtitle: '切回前台时检测剪贴板中的微博链接并提示打开',
    keywords: ['jtb', 'lj', '剪贴板', '链接', '检测', '微博', '快跳'],
    onOpen: openSettingsInteraction,
  ),
  SettingsSearchEntry(
    title: '本地关注取数账号',
    section: '内容与体验',
    subtitle: '指定纯本地关注流借用哪个账号读取关注列表',
    keywords: ['bd', 'gz', '本地关注', '取数', '关注账号'],
    onOpen: openSettingsInteraction,
  ),

  // ---------------------------------------------------------------------------
  // 内容与体验 → 屏蔽与净化（SettingsBlockPage）
  // ---------------------------------------------------------------------------
  SettingsSearchEntry(
    title: '屏蔽与净化',
    section: '内容与体验',
    subtitle: '关键词 / 正则 / 用户 / 话题过滤、白名单优先与微博线上黑名单',
    keywords: ['pb', 'jh', '屏蔽', '净化', '过滤', '白名单', '关键词', '正则', '黑名单'],
    onOpen: openBlockSettings,
  ),
  SettingsSearchEntry(
    title: '屏蔽视频 / 转发 / 推广 / 快转',
    section: '屏蔽与净化',
    subtitle: '自动隐藏视频、转发、推广外链、空转发或快转微博',
    keywords: ['pb', 'sp', 'zf', 'tg', 'kz', '视频', '转发', '推广', '空转发', '快转'],
    onOpen: openBlockSettings,
  ),
  SettingsSearchEntry(
    title: '微博线上黑名单',
    section: '屏蔽与净化',
    subtitle: '查看并一键解除账号线上拉黑的用户',
    keywords: ['xs', 'hmd', '黑名单', '拉黑', '解除', '线上'],
    onOpen: openBlacklist,
  ),

  // ---------------------------------------------------------------------------
  // 通知与数据 → 通知与提醒（SettingsNoticePage）
  // ---------------------------------------------------------------------------
  SettingsSearchEntry(
    title: '通知与提醒',
    section: '通知与数据',
    subtitle: '通知中心入口、评论 / 点赞开关、横幅、系统通知与自动检查频率',
    keywords: ['tz', 'tx', '通知', '提醒', '横幅', '系统通知', '自动检查'],
    onOpen: openSettingsNotice,
  ),
  SettingsSearchEntry(
    title: '通知中心',
    section: '通知与数据',
    subtitle: '评论与赞的通知集中在这里查看',
    keywords: ['tz', 'zx', '通知中心', '未读', '消息', '通知'],
    onOpen: openNoticeCenter,
  ),
  SettingsSearchEntry(
    title: '评论通知',
    section: '通知与提醒',
    subtitle: '别人评论你的微博时提醒',
    keywords: ['pl', 'tz', '评论', '通知'],
    onOpen: openSettingsNotice,
  ),
  SettingsSearchEntry(
    title: '点赞通知',
    section: '通知与提醒',
    subtitle: '别人赞你的微博或评论时提醒',
    keywords: ['dz', 'tz', '点赞', '赞', '通知'],
    onOpen: openSettingsNotice,
  ),
  SettingsSearchEntry(
    title: '新通知横幅',
    section: '通知与提醒',
    subtitle: '应用在前台时从顶上弹一条提示',
    keywords: ['hf', 'qt', '横幅', '前台', '通知'],
    onOpen: openSettingsNotice,
  ),
  SettingsSearchEntry(
    title: '自动检查通知',
    section: '通知与提醒',
    subtitle: '设置后台自动拉取通知的间隔频率',
    keywords: ['zd', 'jc', '自动检查', '频率', '间隔', '通知'],
    onOpen: openSettingsNotice,
  ),
  SettingsSearchEntry(
    title: '系统通知权限与测试通知',
    section: '通知与提醒',
    subtitle: '管理 Android 通知栏权限并发送测试通知',
    keywords: ['xt', 'qx', 'cs', '系统通知', '权限', '测试通知', '通知栏'],
    onOpen: openSettingsNotice,
  ),

  // ---------------------------------------------------------------------------
  // 通知与数据 → 数据、缓存与网络（SettingsDataPage）
  // ---------------------------------------------------------------------------
  SettingsSearchEntry(
    title: '数据、缓存与网络',
    section: '通知与数据',
    subtitle: '收藏 / 浏览历史 / 草稿箱、本地备份恢复与缓存清理',
    keywords: ['sj', 'bf', 'hc', '数据', '缓存', '备份', '恢复', '清理'],
    onOpen: openSettingsData,
  ),
  SettingsSearchEntry(
    title: '收藏',
    section: '数据、缓存与网络',
    subtitle: '查看本地与微博在线收藏夹',
    keywords: ['sc', '收藏', '收藏夹'],
    onOpen: openFavorites,
  ),
  SettingsSearchEntry(
    title: '浏览历史',
    section: '数据、缓存与网络',
    subtitle: '查看或清空浏览记录',
    keywords: ['ls', 'll', '历史', '浏览历史', '记录', '清空'],
    onOpen: openHistory,
  ),
  SettingsSearchEntry(
    title: '草稿箱',
    section: '数据、缓存与网络',
    subtitle: '继续编辑发微博、评论、回复、转发或私信草稿',
    keywords: ['cg', 'cgx', '草稿', '草稿箱'],
    onOpen: openDrafts,
  ),
  SettingsSearchEntry(
    title: '本地备份与恢复',
    section: '数据、缓存与网络',
    subtitle: '导出或从 JSON 恢复设置、备注、规则、收藏与草稿（不含 Cookie）',
    keywords: ['bf', 'hf', 'dc', 'dr', '备份', '恢复', '导出', '导入', 'json'],
    onOpen: openSettingsData,
  ),
  SettingsSearchEntry(
    title: '清除接口与图片缓存',
    section: '数据、缓存与网络',
    subtitle: '只清网络与图片缓存，不动登录态',
    keywords: ['qc', 'hc', '清除', '清理', '接口', '图片', '缓存'],
    onOpen: openSettingsData,
  ),

  // ---------------------------------------------------------------------------
  // 系统与关于 → 应用更新（SettingsUpdatePage）
  // ---------------------------------------------------------------------------
  SettingsSearchEntry(
    title: '应用更新',
    section: '系统与关于',
    subtitle: '自动检查更新、手动检测、下载安装进度与 GitHub 发布页',
    keywords: ['yy', 'gx', '更新', '版本', '检查更新', '下载', '安装', 'release'],
    onOpen: openSettingsUpdate,
  ),
  SettingsSearchEntry(
    title: '自动检查更新',
    section: '应用更新',
    subtitle: '启动时检测 GitHub 新版本并在首页提醒',
    keywords: ['zd', 'jc', 'gx', '自动', '更新', '启动检查'],
    onOpen: openSettingsUpdate,
  ),
  SettingsSearchEntry(
    title: '检查更新',
    section: '应用更新',
    subtitle: '检测最新版本并在应用内下载安装',
    keywords: ['jc', 'gx', '检查', '更新', '新版本', '下载', '安装'],
    onOpen: openSettingsUpdate,
  ),
  SettingsSearchEntry(
    title: 'GitHub 发布页',
    section: '应用更新',
    subtitle: '查看最新版本说明与安装包',
    keywords: ['fb', 'github', '发布页', '版本说明', '下载'],
    onOpen: openSettingsUpdate,
  ),

  // ---------------------------------------------------------------------------
  // 系统与关于 → 关于 Hobo（AboutPage） / 捐赠 / 账号
  // ---------------------------------------------------------------------------
  SettingsSearchEntry(
    title: '关于 Hobo',
    section: '系统与关于',
    subtitle: '版本信息、开源组件、项目主页、隐私说明与重温 2.0 欢迎页',
    keywords: ['gy', 'bb', '关于', '版本', '开源', '隐私', 'hobo'],
    onOpen: openAbout,
  ),
  SettingsSearchEntry(
    title: '重温 2.0 欢迎页与使用指南',
    section: '关于 Hobo',
    subtitle: '重新体验 MD Glass 双风格实时对比与效率小贴士',
    keywords: ['cw', '2.0', '2', '欢迎页', '指南', '使用指南', '重温', '欢迎'],
    onOpen: openV2Onboarding,
  ),
  SettingsSearchEntry(
    title: '捐赠与支持',
    section: '系统与关于',
    subtitle: '赞赏码 · 自愿赠予，感谢支持',
    keywords: ['jz', 'zc', '捐赠', '支持', '赞赏', '赞赏码', '打赏'],
    onOpen: showDonationDialog,
  ),
  SettingsSearchEntry(
    title: '软件交流群',
    section: '系统与关于',
    subtitle: 'AAAsoft深入交流 · QQ 群号 1015923440，可查看并复制群号',
    keywords: ['rj', 'jlq', 'qq', '软件', '交流群', '交流', '群号', '1015923440'],
    onOpen: openCommunityGroup,
  ),
  SettingsSearchEntry(
    title: '账号管理与退出登录',
    section: '账号与支持',
    subtitle: '多账号切换、添加账号、纯本地模式与退出登录',
    keywords: ['zh', 'dl', 'tc', '账号', '登录', '多账号', '切换', '退出', '本地模式'],
    onOpen: openAccounts,
  ),
];

List<SettingsSearchEntry> searchSettingsIndex(String query) {
  final q = query.trim();
  if (q.isEmpty) return const [];
  return [
    for (final entry in settingsSearchIndex)
      if (entry.matches(q)) entry,
  ];
}
