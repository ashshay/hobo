import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/custom_images.dart';
import '../../data/monet_color.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../theme.dart' show argbToHex;
import '../widgets/app_background.dart';
import '../widgets/common.dart';
import '../widgets/custom_cover_actions.dart';

/// 自定义背景图：选图 / 移除、模糊度滑杆、从背景图 Monet 取色开关。
///
/// 图只复制到 App 私有目录并在本机保存路径，不上传也不跟账号同步。
class BackgroundSettingsPage extends StatefulWidget {
  const BackgroundSettingsPage({super.key});

  @override
  State<BackgroundSettingsPage> createState() =>
      _BackgroundSettingsPageState();
}

class _BackgroundSettingsPageState extends State<BackgroundSettingsPage> {
  bool _busy = false;

  Future<void> _pick() async {
    if (_busy) return;
    setState(() => _busy = true);
    final settings = context.read<Settings>();
    final old = settings.backgroundImagePath;
    try {
      final path = await pickAndStoreImage(
        category: 'background',
        name: 'bg',
        maxWidth: 2400,
      );
      if (path == null) return;
      if (!mounted) {
        unawaited(deleteStoredImage(path));
        return;
      }
      settings.applyBackgroundImage(path);
      unawaited(deleteStoredImage(old));
      showHoboToast(context, '背景图已更新');
    } on Object catch (e) {
      if (mounted) {
        showHoboToast(context, '选择图片失败：$e', level: BannerLevel.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove() async {
    if (_busy) return;
    final settings = context.read<Settings>();
    final old = settings.backgroundImagePath;
    if (old.isEmpty) return;
    settings.applyBackgroundImage('');
    unawaited(deleteStoredImage(old));
    if (mounted) showHoboToast(context, '已移除自定义背景图');
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    final repo = _maybeRepo(context);
    final session = repo?.session;
    final scheme = context.colorScheme;
    final hasImage = storedImageExists(settings.backgroundImagePath);
    final hasCustomCover =
        session != null &&
        storedImageExists(settings.profileCoverFor(session.uid));
    final blur = settings.backgroundBlur;
    final seeds = settings.backgroundSeed == 0
        ? null
        : monetSeedsFromArgb(settings.backgroundSeed);
    final caption = AppTextStyle.caption1
        .of(context)
        .copyWith(color: scheme.onSurfaceVariant);

    return HoboPage(
      title: '背景与头图',
      leading: const HoboBackButton(),
      actions: [
        if (hasImage)
          HoboBarAction(
            label: '移除',
            onPressed: _busy ? null : _remove,
          ),
      ],
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          pageTopInset(context),
          16,
          pageBottomInset(context) + 24,
        ),
        children: [
          const _SectionTitle('自定义背景'),
          AspectRatio(
            aspectRatio: 16 / 9,
            child: ClipRSuperellipse(
              borderRadius: BorderRadius.circular(context.corner(hoboCardRadius)),
              child: ColoredBox(
                color: scheme.surfaceContainerHighest,
                child: hasImage
                    ? HoboImageBackdrop(
                        path: settings.backgroundImagePath,
                        blur: blur,
                        decodeWidth: 1080,
                      )
                    : Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            GlyphIcon(
                              SettingsGlyphs.wallpaper,
                              size: 34,
                              color: scheme.onSurfaceVariant.withValues(
                                alpha: 0.6,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '还没有选择背景图',
                              style: AppTextStyle.footnote.of(context).copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  key: const ValueKey('background-pick-button'),
                  onPressed: _busy ? null : _pick,
                  child: Text(hasImage ? '更换背景图' : '从相册选择'),
                ),
              ),
              if (hasImage) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton(
                    key: const ValueKey('background-remove-button'),
                    onPressed: _busy ? null : _remove,
                    child: const Text('移除'),
                  ),
                ),
              ],
            ],
          ),
          const _SectionTitle('背景图设置'),
          HoboCard(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      '模糊度',
                      style: AppTextStyle.subheadline
                          .of(context, emphasized: true)
                          .copyWith(color: scheme.onSurface),
                    ),
                    const Spacer(),
                    Text(
                      '$blur',
                      style: AppTextStyle.footnote
                          .of(context, emphasized: true)
                          .toTabular
                          .copyWith(color: scheme.primary),
                    ),
                  ],
                ),
                Slider(
                  key: const ValueKey('background-blur-slider'),
                  value: blur.toDouble(),
                  min: minBackgroundBlur.toDouble(),
                  max: maxBackgroundBlur.toDouble(),
                  divisions: maxBackgroundBlur - minBackgroundBlur,
                  label: '$blur',
                  onChanged: (value) =>
                      settings.applyBackgroundBlur(value.round()),
                ),
                Row(
                  children: [
                    Text('0 · 原图', style: caption),
                    const Spacer(),
                    Text('15 · 柔和', style: caption),
                    const Spacer(),
                    Text('30 · 最模糊', style: caption),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '整页背景图统一按这一档实时模糊，0 表示保持原图清晰。',
                  style: caption,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          HoboCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                HoboRow(
                  title: '从背景图 Monet 取色',
                  subtitle: !hasImage
                      ? '先选择一张背景图，再开启从图中取色'
                      : !settings.monetColorEnabled
                      ? '已被「Monet 取色总开关」关闭'
                      : '用背景图的主色生成整套界面配色；关闭后回到当前强调色',
                  leading: const GlyphIcon(SettingsGlyphs.colorSwatch, size: 20),
                  trailing: Switch(
                    key: const ValueKey('background-monet-switch'),
                    value: settings.backgroundMonetActive,
                    onChanged: hasImage && settings.monetColorEnabled
                        ? settings.applyBackgroundMonet
                        : null,
                  ),
                ),
                if (hasImage && settings.backgroundMonetActive)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 14),
                    child: seeds == null
                        ? Text(
                            settings.backgroundSeedFailed
                                ? '未能从这张图取色，继续使用当前强调色'
                                : '正在从背景图取色…',
                            style: caption,
                          )
                        : Row(
                            children: [
                              _SeedDot(
                                argb: settings.backgroundSeed,
                                label: '原色',
                              ),
                              const SizedBox(width: 12),
                              _SeedDot(argb: seeds.light, label: '浅色主色'),
                              const SizedBox(width: 12),
                              _SeedDot(argb: seeds.dark, label: '深色主色'),
                              const Spacer(),
                              Text(argbToHex(seeds.light), style: caption),
                            ],
                          ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
            child: Text(
              '背景图与取色结果只保存在本机，不会上传或同步到微博。',
              style: caption,
            ),
          ),
          const _SectionTitle('个人页头图'),
          HoboCard(
            padding: EdgeInsets.zero,
            child: HoboRow(
              title: '个人页头图',
              subtitle: session == null
                  ? '登录后可为自己的主页更换头图'
                  : hasCustomCover
                  ? '已设置自定义头图 · 仅本机，不同步到微博'
                  : '从相册选择 · 仅本机，不同步到微博',
              leading: const GlyphIcon(SettingsGlyphs.wallpaper, size: 20),
              showChevron: true,
              onPressed: session == null
                  ? () => showHoboToast(context, '请先登录再设置个人页头图')
                  : () => chooseProfileCover(context, session.uid),
            ),
          ),
        ],
      ),
    );
  }
}

/// 背景页可能被单测单独挂起而没有 `Repo`；缺省按未登录处理。
Repo? _maybeRepo(BuildContext context) {
  try {
    return context.watch<Repo>();
  } on ProviderNotFoundException {
    return null;
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 18, 12, 8),
      child: Text(
        title,
        style: AppTextStyle.footnote
            .of(context, emphasized: true)
            .copyWith(color: context.colorScheme.onSurfaceVariant),
      ),
    );
  }
}

/// 一颗取色结果色点：圆点 + 下方小字。
class _SeedDot extends StatelessWidget {
  const _SeedDot({required this.argb, required this.label});

  final int argb;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 26,
          height: 26,
          decoration: ShapeDecoration(
            color: Color(argb),
            shape: CircleBorder(
              side: BorderSide(
                color: scheme.outlineVariant.withValues(alpha: 0.6),
              ),
            ),
          ),
        ),
        const SizedBox(height: 3),
        Text(
          label,
          style: AppTextStyle.caption2
              .of(context)
              .copyWith(color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }
}
