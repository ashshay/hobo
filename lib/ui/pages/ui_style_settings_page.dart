import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/settings.dart';
import '../routes.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';
import 'onboarding_page.dart';

/// MD Glass 界面风格预览与切换子页（由设置 → 外观组首进入）。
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
      title: 'MD Glass 界面风格',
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
                          subtitle: '2.0 新增 · 动态色阶',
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
                title: isM3 ? '配色风格（M3 独立存档）' : '配色风格（Prism 独立存档）',
                subtitle: _colorStyleLabel(settings.activeColorStyle),
                leading: const GlyphIcon(HoboGlyphs.palette, size: 20),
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
              if (isM3)
                const HoboRow(
                  title: '液态玻璃与底栏样式已保留',
                  subtitle: 'M3 统一采用 76dp 贴底标准底栏（无液态折射开销），切回 Prism 后自动无损恢复',
                  leading: GlyphIcon(Glyphs.eye, size: 20),
                )
              else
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
            ],
          ),
          HoboSection(
            title: '2.0 指南',
            children: [
              HoboRow(
                title: '重温 2.0 欢迎页与使用指南',
                subtitle: '重新体验 MD Glass 双风格实时对比与效率小贴士',
                leading: const GlyphIcon(Glyphs.sparkles, size: 20),
                showChevron: true,
                onPressed: () => openV2Onboarding(context),
              ),
            ],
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
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: isM3
            ? scheme.surfaceContainer
            : SurfaceLevel.page.colorOf(scheme),
        shape: styleShape(
          context,
          isM3 ? M3Corner.xl : AppCorner.xl,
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
                  isM3 ? 'Material 3 Expressive 实时预览' : 'Prism 液态玻璃 实时预览',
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
