import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/app_icon.dart';
import '../../data/custom_images.dart';
import '../../data/settings.dart';
import '../../platform_support.dart';
import '../routes.dart';
import '../widgets/app_icon.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';
import 'onboarding_page.dart';

/// 主题与外观：双风格预览与切换、深浅色 / 强调色 / 调色盘 / 配色 / 纯黑 / 对比度、
/// Prism 液态玻璃档位与顶栏玻璃开关、应用图标、圆角与动效、M3 毛玻璃透明。
class UiStyleSettingsPage extends StatefulWidget {
  const UiStyleSettingsPage({super.key});

  @override
  State<UiStyleSettingsPage> createState() => _UiStyleSettingsPageState();
}

class _UiStyleSettingsPageState extends State<UiStyleSettingsPage> {
  bool _previewChip = true;
  bool _previewSwitch = true;

  String _colorStyleLabel(ColorStyle style) => switch (style) {
    ColorStyle.vivid => '鲜明 (Vivid)',
    ColorStyle.tinted => '微染 (Tinted)',
    ColorStyle.soft => '柔和 (Soft)',
    ColorStyle.monochrome => '单色 (Monochrome)',
    ColorStyle.expressive => '表现力 (Expressive)',
    ColorStyle.fidelity => '品牌保真 (Fidelity)',
  };

  String _colorStyleSubtitle(ColorStyle style) => switch (style) {
    ColorStyle.vivid => '高饱和强调色，界面底色保持中性',
    ColorStyle.tinted => '增强中性面主题色微染，氛围沉浸',
    ColorStyle.soft => '克制柔和色调，护眼耐看',
    ColorStyle.monochrome => '纯黑白灰极简单色',
    ColorStyle.expressive => 'M3 Expressive 默认：大胆互补色相搭配，层次更具张力',
    ColorStyle.fidelity => '忠实还原种子原色（微博橙等品牌色）',
  };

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
    if (!settings.monetColorEnabled) {
      return settings.accentColor == 0
          ? '默认强调色 · Monet 取色已关闭'
          : '$label · Monet 取色已关闭';
    }
    if (settings.backgroundMonetActive &&
        settings.backgroundSeed != 0 &&
        storedImageExists(settings.backgroundImagePath)) {
      return '$label · 当前由背景图 Monet 覆盖';
    }
    return label;
  }

  String _liquidGlassLabel(LiquidGlassLevel level) => switch (level) {
    LiquidGlassLevel.off => '关闭',
    LiquidGlassLevel.standard => '标准',
    LiquidGlassLevel.ultra => '超高',
  };

  Future<void> _pickDarkMode(Settings settings) async {
    await showHoboActionSheet(
      context,
      title: '深色模式',
      actions: [
        ('跟随系统', () => settings.applyDarkMode(0)),
        ('浅色', () => settings.applyDarkMode(1)),
        ('深色', () => settings.applyDarkMode(2)),
      ],
    );
  }

  Future<void> _pickAccent(Settings settings) async {
    final picked = await showFloatingDialog<int>(
      context: context,
      child: _AccentDialog(current: settings.accentColor),
    );
    if (picked != null) settings.applyAccentColor(picked);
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

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    final scheme = context.colorScheme;
    final isM3 = settings.isM3;
    final availableStyles = isM3
        ? ColorStyle.values
        : const [
            ColorStyle.vivid,
            ColorStyle.tinted,
            ColorStyle.soft,
            ColorStyle.monochrome,
          ];

    return HoboPage(
      title: '主题与外观',
      leading: const HoboBackButton(),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          0,
          pageTopInset(context),
          0,
          pageBottomInset(context),
        ),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _LivePreviewSandbox(
              previewChip: _previewChip,
              previewSwitch: _previewSwitch,
              onChipChanged: (v) => setState(() => _previewChip = v),
              onSwitchChanged: (v) => setState(() => _previewSwitch = v),
            ),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: HoboCard(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: _StyleOptionTile(
                          selected: !isM3,
                          title: 'Prism 液态玻璃',
                          subtitle: '默认 · 磨砂折射',
                          icon: Glyphs.palette,
                          onTap: () => settings.applyUiStyle(UiStyle.prism),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _StyleOptionTile(
                          selected: isM3,
                          title: 'M3 Expressive',
                          subtitle: '2.0 · 色调毛玻璃',
                          icon: Glyphs.sparkles,
                          onTap: () => settings.applyUiStyle(UiStyle.material3),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '配色方案按风格各自独立存档，来回切换互不串味，全部液态玻璃参数无损保留。',
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          HoboSection(
            title: isM3 ? 'M3 配色与视觉' : 'Prism 配色与材质',
            children: [
              HoboRow(
                title: '深色模式',
                subtitle: switch (settings.darkMode) {
                  1 => '浅色',
                  2 => '深色',
                  _ => '跟随系统',
                },
                leading: const GlyphIcon(SettingsGlyphs.darkMode, size: 20),
                showChevron: true,
                onPressed: () => _pickDarkMode(settings),
              ),
              HoboRow(
                title: '强调色',
                subtitle: _accentSummary(settings),
                leading: const GlyphIcon(SettingsGlyphs.colorSwatch, size: 20),
                showChevron: true,
                onPressed: () => _pickAccent(settings),
              ),
              HoboRow(
                title: 'Monet 取色总开关',
                subtitle: settings.monetColorEnabled
                    ? '允许从系统壁纸、背景图与微博底色生成动态配色'
                    : '已全部关闭：改用固定强调色与中性底色',
                leading: const GlyphIcon(SettingsGlyphs.colorSwatch, size: 20),
                trailing: Switch(
                  key: const ValueKey('monet-color-switch'),
                  value: settings.monetColorEnabled,
                  onChanged: settings.applyMonetColorEnabled,
                ),
              ),
              HoboRow(
                title: '自定义调色盘',
                subtitle: settings.accentPalette.isEmpty
                    ? '自己调任意强调色，收藏成常用色板'
                    : '已收藏 ${settings.accentPalette.length} 色 · 点按即可换回',
                leading: const GlyphIcon(SettingsGlyphs.colorSwatch, size: 20),
                showChevron: true,
                onPressed: () => openSettingsPalette(context),
              ),
              HoboRow(
                title: isM3 ? '配色风格（M3 独立存档）' : '配色风格（Prism 独立存档）',
                subtitle: _colorStyleLabel(settings.activeColorStyle),
                leading: const GlyphIcon(SettingsGlyphs.colorSwatch, size: 20),
                showChevron: true,
                onPressed: () async {
                  final picked = await showHoboChoices<ColorStyle>(
                    context,
                    title: '配色风格',
                    choices: [
                      for (final style in availableStyles)
                        HoboChoice(
                          value: style,
                          label: _colorStyleLabel(style),
                          subtitle: _colorStyleSubtitle(style),
                          selected: style == settings.activeColorStyle,
                        ),
                    ],
                  );
                  if (picked != null) settings.applyActiveColorStyle(picked);
                },
              ),
              HoboRow(
                title: 'AMOLED 纯黑深色',
                subtitle: '深色模式下启用纯黑背景与分层容器（双风格共享）',
                leading: const GlyphIcon(SettingsGlyphs.darkMode, size: 20),
                trailing: Switch(
                  value: settings.pureBlack,
                  onChanged: settings.applyPureBlack,
                ),
              ),
              HoboRow(
                title: '对比度档位',
                subtitle: '当前：${settings.contrastLevel.label}（双风格共享）',
                leading: const GlyphIcon(SettingsGlyphs.contrast, size: 20),
                showChevron: true,
                onPressed: () async {
                  final picked = await showHoboChoices<M3ContrastLevel>(
                    context,
                    title: '选择对比度档位',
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
                          selected: settings.contrastLevel == level,
                        ),
                    ],
                  );
                  if (picked != null) settings.applyContrastLevel(picked);
                },
              ),
              if (!isM3) ...[
                HoboRow(
                  title: '液态玻璃档位',
                  subtitle:
                      '当前：${_liquidGlassLabel(settings.liquidGlass)}（顶栏与底栏共用）',
                  leading: const GlyphIcon(SettingsGlyphs.glass, size: 20),
                  showChevron: true,
                  onPressed: () => _pickLiquidGlass(settings),
                ),
                HoboRow(
                  title: '顶栏毛玻璃模糊',
                  subtitle: '顶栏与玻璃面的实时模糊',
                  leading: const GlyphIcon(SettingsGlyphs.glass, size: 20),
                  trailing: Switch(
                    value: settings.blurEffects,
                    onChanged: settings.applyBlurEffects,
                  ),
                ),
                HoboRow(
                  title: '顶栏玻璃描边',
                  subtitle: '暗色模式下顶栏下沿的一圈亮边；关掉更干净，底栏胶囊不受影响',
                  leading: const GlyphIcon(SettingsGlyphs.glass, size: 20),
                  trailing: Switch(
                    value: settings.topBarGlassEdge,
                    onChanged: settings.applyTopBarGlassEdge,
                  ),
                ),
              ],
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
              _StatusSidePaddingRow(settings: settings),
              HoboRow(
                title: '减少界面动效',
                subtitle:
                    '页面转场、底栏弹簧、刷新、横幅与液态玻璃过渡改为即时切换；'
                    '系统「移除动画」开启时同样生效',
                leading: const GlyphIcon(SettingsGlyphs.motion, size: 20),
                trailing: Switch(
                  value: settings.reduceMotion,
                  onChanged: settings.applyReduceMotion,
                ),
              ),
            ],
          ),
          if (isM3)
            HoboSection(
              title: 'M3 毛玻璃透明',
              children: [_M3GlassControls(settings: settings)],
            ),
        ],
      ),
    );
  }
}

class _LivePreviewSandbox extends StatelessWidget {
  const _LivePreviewSandbox({
    required this.previewChip,
    required this.previewSwitch,
    required this.onChipChanged,
    required this.onSwitchChanged,
  });

  final bool previewChip;
  final bool previewSwitch;
  final ValueChanged<bool> onChipChanged;
  final ValueChanged<bool> onSwitchChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final isM3 = context.isM3;
    final settings = context.watch<Settings>();
    if (isM3) {
      final barRadius = settings.m3DockLayout == M3DockLayout.floating
          ? BorderRadius.circular(M3Corner.full)
          : BorderRadius.zero;
      return ClipRRect(
        borderRadius: BorderRadius.circular(context.corner(M3Corner.xl)),
        child: Stack(
          children: [
            const Positioned.fill(child: M3GlassPreviewBackdrop()),
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                M3GlassSurface(
                  tier: M3GlassTier.chrome,
                  baseAlpha: 0.74,
                  baseSigma: 16.0,
                  borderEdges: M3GlassBorderEdges.bottom,
                  grouped: false,
                  enableSheen: false,
                  animate: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'MD3 毛玻璃 · ${settings.m3GlassMode.label}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.footnote
                                .of(context, emphasized: true)
                                .copyWith(color: scheme.onSurface),
                          ),
                        ),
                        Text(
                          settings.m3GlassMode == M3GlassMode.off
                              ? '纯色实底'
                              : '${(settings.m3GlassOpacity * 100).round()}% · 模糊 ${(settings.m3GlassBlur * 100).round()}%',
                          style: AppTextStyle.caption1
                              .of(context, emphasized: true)
                              .copyWith(color: scheme.primary),
                        ),
                        const SizedBox(width: 8),
                        Switch(
                          value: previewSwitch,
                          onChanged: onSwitchChanged,
                        ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const HoboSampleStatusCard(),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          FilterChip(
                            label: '实时筛选',
                            selected: previewChip,
                            onSelected: onChipChanged,
                          ),
                          FilledButton(
                            onPressed: () {},
                            child: const Text('主按钮'),
                          ),
                          FilledTonalButton(
                            onPressed: () {},
                            child: const Text('次按钮'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: settings.m3DockLayout == M3DockLayout.floating
                      ? const EdgeInsets.fromLTRB(16, 0, 16, 12)
                      : EdgeInsets.zero,
                  child: M3GlassSurface(
                    tier: M3GlassTier.chrome,
                    baseAlpha: settings.m3DockLayout == M3DockLayout.floating
                        ? 0.72
                        : 0.76,
                    baseSigma: settings.m3DockLayout == M3DockLayout.floating
                        ? 20.0
                        : 18.0,
                    borderRadius: barRadius,
                    borderEdges: settings.m3DockLayout == M3DockLayout.floating
                        ? M3GlassBorderEdges.all
                        : M3GlassBorderEdges.top,
                    grouped: false,
                    enableSheen: settings.m3DockLayout == M3DockLayout.floating,
                    animate: false,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          for (final (i, label) in const [
                            '首页',
                            '动态',
                            '消息',
                            '我的',
                          ].indexed)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 4,
                              ),
                              decoration: ShapeDecoration(
                                color: i == 0
                                    ? scheme.secondaryContainer.withValues(
                                        alpha: 0.90,
                                      )
                                    : const Color(0x00000000),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(
                                    M3Corner.full,
                                  ),
                                ),
                              ),
                              child: Text(
                                label,
                                style: AppTextStyle.caption2
                                    .of(context, emphasized: i == 0)
                                    .copyWith(
                                      color: i == 0
                                          ? scheme.onSecondaryContainer
                                          : scheme.onSurfaceVariant,
                                    ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: SurfaceLevel.page.colorOf(scheme),
        shape: styleShape(
          context,
          AppCorner.xl,
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.35)),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(
                  'Prism 液态玻璃 实时预览',
                  style: AppTextStyle.footnote
                      .of(context, emphasized: true)
                      .copyWith(color: scheme.onSurfaceVariant),
                ),
                const Spacer(),
                Switch(value: previewSwitch, onChanged: onSwitchChanged),
              ],
            ),
            const SizedBox(height: 10),
            const HoboSampleStatusCard(),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilterChip(
                  label: '实时筛选',
                  selected: previewChip,
                  onSelected: onChipChanged,
                ),
                FilledButton(
                  onPressed: () {},
                  child: const Text('主按钮'),
                ),
                FilledTonalButton(
                  onPressed: () {},
                  child: const Text('次按钮'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _M3GlassControls extends StatelessWidget {
  const _M3GlassControls({required this.settings});

  final Settings settings;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final caption = AppTextStyle.caption1
        .of(context)
        .copyWith(color: scheme.onSurfaceVariant);
    final config = settings.m3GlassConfig;
    final opacityPct = (settings.m3GlassOpacity * 100).round();
    final blurPct = (settings.m3GlassBlur * 100).round();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedControl<M3GlassMode>(
            value: settings.m3GlassMode,
            onChanged: settings.applyM3GlassMode,
            segments: const [
              (M3GlassMode.off, '关闭'),
              (M3GlassMode.subtle, '轻雾通透'),
              (M3GlassMode.full, '沉浸毛玻璃'),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('一键预设', style: caption),
              for (final preset in M3GlassPreset.values)
                FilterChip(
                  label: preset.label,
                  selected: preset.matches(config),
                  onSelected: (_) => settings.applyM3GlassPreset(preset),
                ),
            ],
          ),
          if (settings.m3GlassMode != M3GlassMode.off) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                Text(
                  '表面不透明度',
                  style: AppTextStyle.subheadline
                      .of(context)
                      .copyWith(fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                Text(
                  '$opacityPct%',
                  style: AppTextStyle.subheadline.of(context).copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            Slider(
              value: settings.m3GlassOpacity,
              min: M3GlassConfig.minOpacity,
              max: M3GlassConfig.maxOpacity,
              divisions: 55,
              label: '$opacityPct%',
              onChanged: settings.applyM3GlassOpacity,
            ),
            if (settings.m3GlassOpacity < 0.62)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  '极低透明度在复杂背景图下可能降低文字清晰度',
                  style: caption.copyWith(color: scheme.error),
                ),
              ),
            const SizedBox(height: 6),
            Row(
              children: [
                Text(
                  '磨砂模糊度',
                  style: AppTextStyle.subheadline
                      .of(context)
                      .copyWith(fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                Text(
                  '$blurPct%',
                  style: AppTextStyle.subheadline.of(context).copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            Slider(
              value: settings.m3GlassBlur,
              min: M3GlassConfig.minBlurScale,
              max: M3GlassConfig.maxBlurScale,
              divisions: 15,
              label: '$blurPct%',
              onChanged: settings.applyM3GlassBlur,
            ),
            Text(
              '仅作用于顶栏、底栏、弹窗与弹层；滚动列表卡片永不挂独立模糊。',
              style: caption,
            ),
          ],
        ],
      ),
    );
  }
}

class _StyleOptionTile extends StatelessWidget {
  const _StyleOptionTile({
    required this.selected,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
  });

  final bool selected;
  final String title;
  final String subtitle;
  final Glyph icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final bg = selected ? scheme.primaryContainer : scheme.surfaceContainerHigh;
    final fg = selected ? scheme.onPrimaryContainer : scheme.onSurface;
    final subFg = selected
        ? scheme.onPrimaryContainer.withValues(alpha: 0.8)
        : scheme.onSurfaceVariant;
    final shape = styleShape(
      context,
      context.isM3 ? M3Corner.md : AppCorner.md,
      side: selected
          ? BorderSide(color: scheme.primary, width: 1.5)
          : BorderSide.none,
    );
    return PressSurface(
      onPressed: onTap,
      shape: shape,
      fill: bg,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              GlyphIcon(icon, size: 17, color: selected ? scheme.primary : fg),
              const Spacer(),
              if (selected)
                GlyphIcon(Glyphs.check, size: 16, color: scheme.primary),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.footnote
                .of(context, emphasized: true)
                .copyWith(color: fg),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.caption2.of(context).copyWith(color: subFg),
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
              GlyphIcon(
                SettingsGlyphs.corners,
                size: 20,
                color: context.colorScheme.primary,
              ),
              const SizedBox(width: 14),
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

/// 微博正文左右边距：0–32dp，步进 1dp，作用于所有微博列表与详情页。
class _StatusSidePaddingRow extends StatelessWidget {
  const _StatusSidePaddingRow({required this.settings});

  final Settings settings;

  @override
  Widget build(BuildContext context) {
    final dp = settings.statusSidePadding.round();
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
              GlyphIcon(
                SettingsGlyphs.typography,
                size: 20,
                color: context.colorScheme.primary,
              ),
              const SizedBox(width: 14),
              Text(
                '微博正文左右边距',
                style: AppTextStyle.body
                    .of(context)
                    .copyWith(fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              Text(
                '$dp dp',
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
            value: settings.statusSidePadding,
            min: Settings.minStatusSidePadding,
            max: Settings.maxStatusSidePadding,
            divisions: 32,
            label: '$dp dp',
            onChanged: settings.applyStatusSidePadding,
          ),
          Row(
            children: [
              Text('贴边', style: caption),
              const Spacer(),
              Text('默认', style: caption),
              const Spacer(),
              Text('更宽', style: caption),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '作用于首页、详情、搜索、个人页、消息 @、附近、超话与收藏等所有微博列表；'
            '默认 16dp，范围 0–32dp。',
            style: caption,
          ),
        ],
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
