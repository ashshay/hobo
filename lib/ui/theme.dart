import 'package:flutter/widgets.dart';
import 'package:prism_ui/hct/hct.dart';
import 'package:prism_ui/prism_ui.dart';

import '../data/settings.dart';

/// 默认强调色：prism 的蓝。
const defaultAccent = Color(0xFF0A84FF);

/// 应用启动时采到的系统 Monet 壁纸种子色，供外观设置页与欢迎页展示真实预览色点。
Color? systemMonetLightSeed;
Color? systemMonetDarkSeed;

Color? systemMonetSeed({required bool dark}) =>
    dark ? systemMonetDarkSeed : systemMonetLightSeed;

/// 浅色模式的页面底色跟着 prism 的 surfaceContainer 走，这里只在系统色偏暗时兜底。
///
/// 色相循环的周期与步长：36 秒走完一整圈，每 600ms 走 6°。
/// 周期是步长的整数倍，一格正好是一圈里的等分点——量化到格之后，同一拍里
/// 无论 build 多少次拿到的都是同一档颜色，不会「重新算一次时间」就换掉主题
/// 身份（[ThemeData] 没有 ==，身份一变就等于全树重建 + 一次主题过渡）。
const hueCyclePeriodMs = 36000;
const hueCycleStepMs = 600;
const hueCycleSteps = hueCyclePeriodMs ~/ hueCycleStepMs;

/// 色相循环现在走到第几格（`0 .. hueCycleSteps - 1`）。
int hueCycleStepAt(DateTime now) =>
    (now.millisecondsSinceEpoch % hueCyclePeriodMs) ~/ hueCycleStepMs;

/// 色相循环第 [step] 格的强调色。
int hueCycleArgb(int step, {required bool dark}) {
  final hue = (step % hueCycleSteps) / hueCycleSteps * 360;
  return argbFromHsv(hue, dark ? 0.78 : 0.82, dark ? 0.94 : 0.88);
}

/// 强调色：预设值 / 自定义 ARGB / 色相缓慢循环（Jeb_）。
int accentArgbAt(
  int configured, {
  required bool dark,
  DateTime? now,
  bool monetEnabled = true,
}) {
  if (configured == accentHueCycle) {
    return hueCycleArgb(hueCycleStepAt(now ?? DateTime.now()), dark: dark);
  }
  if (configured == 0) {
    final seed = monetEnabled ? systemMonetSeed(dark: dark) : null;
    return (seed ?? defaultAccent).toARGB32();
  }
  return configured | 0xFF000000;
}

Color accentColorAt(
  int configured, {
  required bool dark,
  DateTime? now,
  bool monetEnabled = true,
}) => Color(
  accentArgbAt(
    configured,
    dark: dark,
    now: now,
    monetEnabled: monetEnabled,
  ),
);

/// HSV → 0xAARRGGBB；[hue] 接受任意实数，会规整到一圈之内。
///
/// 调色盘滑杆与色相循环共用这一份实现：两条路径取出来的颜色必须是同一个算法，
/// 否则「色相循环停在某个角度」和「手动调到同一个角度」会跳出两个色。
int argbFromHsv(double hue, double saturation, double value) {
  final s = saturation.clamp(0.0, 1.0);
  final v = value.clamp(0.0, 1.0);
  final h = ((hue % 360) + 360) % 360;
  final c = v * s;
  final x = c * (1 - ((h / 60) % 2 - 1).abs());
  final m = v - c;
  final (double r, double g, double b) = switch (h ~/ 60) {
    0 => (c, x, 0),
    1 => (x, c, 0),
    2 => (0, c, x),
    3 => (0, x, c),
    4 => (x, 0, c),
    _ => (c, 0, x),
  };
  int channel(double v) => ((v + m) * 255).round().clamp(0, 255);
  return (0xFF << 24) | (channel(r) << 16) | (channel(g) << 8) | channel(b);
}

/// 0xAARRGGBB → HSV。调色盘拿它把当前强调色回填到三根滑杆上。
({double hue, double saturation, double value}) hsvFromArgb(int argb) {
  final r = ((argb >> 16) & 0xFF) / 255;
  final g = ((argb >> 8) & 0xFF) / 255;
  final b = (argb & 0xFF) / 255;
  final max = [r, g, b].reduce((a, b) => a > b ? a : b);
  final min = [r, g, b].reduce((a, b) => a < b ? a : b);
  final delta = max - min;
  final hue = switch (delta) {
    0 => 0.0,
    _ when max == r => (60 * ((g - b) / delta)) % 360,
    _ when max == g => 60 * ((b - r) / delta) + 120,
    _ => 60 * ((r - g) / delta) + 240,
  };
  return (
    hue: (hue % 360 + 360) % 360,
    saturation: max == 0 ? 0.0 : delta / max,
    value: max,
  );
}

/// `#RRGGBB` 文本；强调色永远不透明，alpha 不进这一份展示（也进不了输入）。
String argbToHex(int argb) =>
    '#${(argb & 0xFFFFFF).toRadixString(16).toUpperCase().padLeft(6, '0')}';

/// 解析用户输入的十六进制颜色：`RRGGBB` / `#RRGGBB` / `#RGB` / `0xRRGGBB`，
/// 也容忍把 alpha 一起粘进来（`#AARRGGBB`，只取后六位）。
///
/// 非法输入返回 null，由调用方决定提示方式。
int? parseArgbHex(String text) {
  var raw = text.trim().toUpperCase();
  if (raw.startsWith('#')) raw = raw.substring(1);
  if (raw.startsWith('0X')) raw = raw.substring(2);
  if (!RegExp(r'^[0-9A-F]+$').hasMatch(raw)) return null;
  raw = switch (raw.length) {
    3 => '${raw[0]}${raw[0]}${raw[1]}${raw[1]}${raw[2]}${raw[2]}',
    6 => raw,
    8 => raw.substring(2),
    _ => '',
  };
  if (raw.isEmpty) return null;
  return int.parse(raw, radix: 16) | 0xFF000000;
}

/// 应用主题。light / dark 各一份；强调色变了就是新的一份。
///
/// [style] 是 MD Glass 配色风格；Prism 默认 [ColorStyle.soft]，M3 默认 [ColorStyle.expressive]。
///
/// [exactAccent] 是 Monet 从壁纸取到的强调色：Prism 下直接当 `primary` 用，
/// M3 下交由 HCT `DynamicScheme` 推导，避免破坏 `primaryContainer` / `onPrimary` 对比度。
///
/// [backdrop] 为真表示全局正铺着自定义背景图：页面 / 卡片各层表面转成半透明，
/// 让底下的背景图透出来。M3 下使用纯半透明 5 阶 Tonal 色阶（72%–92%），不叠加组件级模糊。
ThemeData hoboTheme({
  required Brightness brightness,
  required int accentArgb,
  ColorStyle style = ColorStyle.soft,
  UiStyle uiStyle = UiStyle.prism,
  double contrastLevel = 0.0,
  bool pureBlack = false,
  M3GlassConfig m3Glass = M3GlassConfig.subtle,
  Color? exactAccent,
  bool backdrop = false,
}) {
  final isM3 = uiStyle == UiStyle.material3;
  var scheme = seededColorScheme(
    seedColor: Color(accentArgb),
    brightness: brightness,
    style: style,
    uiStyle: uiStyle,
    contrastLevel: contrastLevel,
    pureBlack: pureBlack,
  );
  if (!isM3 && exactAccent != null && style != ColorStyle.monochrome) {
    // 只换强调色本身：容器色仍由同一颗种子推出来，和它同色相，不会打架。
    scheme = scheme.copyWith(
      primary: exactAccent,
      onPrimary: _onAccent(exactAccent),
      surfaceTint: exactAccent,
    );
  }
  if (backdrop) {
    scheme = _withBackdropSurfaces(
      scheme,
      isM3: isM3,
      m3Glass: m3Glass,
      contrastLevel: contrastLevel >= 1.0
          ? M3ContrastLevel.high
          : (contrastLevel >= 0.5
                ? M3ContrastLevel.medium
                : M3ContrastLevel.standard),
      pureBlack: pureBlack,
    );
  }
  return ThemeData(
    colorScheme: scheme,
    uiStyle: uiStyle,
    scaffoldBackgroundColor: SurfaceLevel.page.colorOf(scheme, m3: isM3),
    fontFamily: null,
    fontFamilyFallback: const [
      'PingFang SC',
      'Noto Sans CJK SC',
      'Source Han Sans SC',
      'Microsoft YaHei',
      'sans-serif',
    ],
  );
}

/// 楼中楼背景的 Monet 取色：在「磨砂」式的浅色底上薄薄叠一层由主题种子色生成的
/// 灰调容器（[ColorScheme.secondaryContainer]）。
///
/// 以前直接取抬升一级的容器阶（浅色下 `block` 是 surfaceContainer，比卡面暗一档），
/// 再叠 42% 的 secondaryContainer，Monet 取色后整块会发灰发深，像压了一块深色砖。
/// 现在改成：
/// - 浅色：从最亮的容器阶（surfaceBright）起调，只掺淡薄一层（Prism 0.30、M3 0.24），
///   得到偏白的毛玻璃色，不再落在比卡面暗一档的容器阶上；
/// - 深色：底色抬到最亮的容器阶（surfaceContainerHighest）再薄叠一点主题色，
///   不往更暗里压；叠加比例 Prism 0.20、M3 0.16，只留一点壁纸色调。
/// 壁纸 Monet、自定义强调色、色相循环与背景图取色都会通过当前 [ColorScheme] 自动带入。
///
/// [level] 保留给调用方按表面层级传参，磨砂样式下不再按层级压暗底色。
Color monetSubPostSurface(
  ColorScheme scheme,
  SurfaceLevel level, {
  bool isM3 = false,
  bool monetEnabled = true,
}) {
  final dark = scheme.brightness == Brightness.dark;
  final base = dark ? scheme.surfaceContainerHighest : scheme.surfaceBright;
  if (!monetEnabled) return base;
  final alpha = dark
      ? (isM3 ? 0.16 : 0.20)
      : (isM3 ? 0.24 : 0.30);
  return Color.alphaBlend(
    scheme.secondaryContainer.withValues(alpha: alpha),
    base,
  );
}

/// 微博列表 / 详情页的底色：卡片与扁平两种展示风格共用，换强调色（含
/// Monet 壁纸取色与背景图取色）、配色风格或浅深色时都能跟着变。
Color statusSurface(ColorScheme scheme, {bool isM3 = false}) {
  final page = SurfaceLevel.page.colorOf(scheme, m3: isM3);
  return _monetStatusTint(scheme, page);
}

/// 把 [base] 的色相换成主题强调色，明度保持不变，彩度抬到克制的下限。
///
/// 之前扁平页在页面底色上叠 32% 的 primaryContainer，Monet 高饱和强调色
/// 会把整页压深、压绿；改成 HCT 只染色相后，浅色仍亮、深色不往更暗里压。
/// 半透明表面（背景图模式）直接保留原色，避免再叠一层把底图盖住。
Color _monetStatusTint(ColorScheme scheme, Color base) {
  if (base.a < 1) return base;
  final pureBlack =
      scheme.brightness == Brightness.dark &&
      scheme.surface == const Color(0xFF000000);
  if (pureBlack) return base;
  final origin = Hct.fromInt(base.toARGB32());
  final accent = Hct.fromInt(scheme.primary.toARGB32());
  // 单色主题（Monochrome）的 primary 几乎没有彩度，不能把底色染出色相。
  if (accent.chroma < 4) return base;
  final chroma = origin.chroma < _statusSurfaceChroma
      ? _statusSurfaceChroma
      : origin.chroma;
  return Color(
    Hct.from(accent.hue, chroma, origin.tone).toInt(),
  ).withValues(alpha: base.a);
}

/// 微博底色保留的最低彩度：够看出主题色相，又不会像 32% 容器色那样压暗。
const _statusSurfaceChroma = 6.0;

/// 背景图模式下的半透明表面：
/// - Prism：页 < 卡片 < 浮层依次更实，保证底图可见且文字对比度不靠纯色硬撑；
/// - M3 Expressive：交由 [m3BackdropColorScheme] 按用户不透明度与对比度联锁计算，卡片保持零模糊。
ColorScheme _withBackdropSurfaces(
  ColorScheme scheme, {
  bool isM3 = false,
  M3GlassConfig m3Glass = M3GlassConfig.subtle,
  M3ContrastLevel contrastLevel = M3ContrastLevel.standard,
  bool pureBlack = false,
}) {
  Color a(Color color, double alpha) =>
      color.withValues(alpha: (color.a * alpha).clamp(0.0, 1.0));
  if (isM3) {
    return m3BackdropColorScheme(
      scheme,
      glass: m3Glass,
      contrastLevel: contrastLevel,
      pureBlack: pureBlack,
    );
  }
  return scheme.copyWith(
    surface: a(scheme.surface, 0.70),
    surfaceDim: a(scheme.surfaceDim, 0.68),
    surfaceBright: a(scheme.surfaceBright, 0.86),
    surfaceContainerLowest: a(scheme.surfaceContainerLowest, 0.62),
    surfaceContainerLow: a(scheme.surfaceContainerLow, 0.66),
    surfaceContainer: a(scheme.surfaceContainer, 0.72),
    surfaceContainerHigh: a(scheme.surfaceContainerHigh, 0.82),
    surfaceContainerHighest: a(scheme.surfaceContainerHighest, 0.88),
  );
}

/// 强调色上的文字：亮底用近黑，暗底用白。
Color _onAccent(Color color) => color.computeLuminance() > 0.55
    ? const Color(0xE6000000)
    : const Color(0xFFFFFFFF);

/// 正文颜色、次要色、分隔线这些到处都在用的角色。
extension HoboColors on BuildContext {
  ColorScheme get scheme => Theme.of(this).colorScheme;

  Color get ink => scheme.onSurface;

  Color get inkSecondary => scheme.onSurfaceVariant;

  Color get inkTertiary => scheme.onSurfaceVariant.withValues(alpha: 0.7);

  Color get accent => scheme.primary;

  Color get danger => scheme.error;

  Color get success => const Color(0xFF30D158);

  Color get cardFill => surfaceLevel.next.colorOf(scheme);

  Color get cardPressed => surfaceLevel.next.next.colorOf(scheme);

  Color get pageFill => SurfaceLevel.page.colorOf(scheme);

  bool get isDark => scheme.brightness == Brightness.dark;
}

/// 「N 万 / N 亿」这种展示数字。微博接口本身也会给这种串，统一在这里格式化。
String formatCount(int value) {
  if (value < 10000) return '$value';
  if (value < 100000000) {
    final wan = value / 10000;
    return '${_trim(wan)}万';
  }
  final yi = value / 100000000;
  return '${_trim(yi)}亿';
}

String _trim(double value) {
  final text = value >= 1000
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(1);
  return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
}

/// 小圆点分隔的副标题：`11-16 · 来自 iPhone`。
String joinMeta(List<String> parts) =>
    parts.where((part) => part.trim().isNotEmpty).join(' · ');

/// 图片地址按显示宽度挑画质档位（[width] 是**像素**宽，调用方自己乘 DPR）。
///
/// 微博的 `/large/` 是原图，列表里不需要；档位只用确认可用的三档，
/// 免得拼出不存在的尺寸让图直接 404。原图只在看图页加载。
String sizedImageUrl(String url, int width) {
  if (url.isEmpty) return url;
  if (!url.contains('sinaimg.cn/large/')) return url;
  final tier = width <= 360
      ? 'orj360'
      : width <= 690
      ? 'mw690'
      : 'large';
  return url.replaceFirst('/large/', '/$tier/');
}
