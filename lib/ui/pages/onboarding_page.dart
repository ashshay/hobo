import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../routes.dart';
import '../theme.dart';
import '../widgets/app_icon.dart';
import '../widgets/glyphs.dart';
import '../widgets/status_card.dart';

/// Hobo 2.0 MD Glass 全员统一 4 屏欢迎页与首次使用指南。
class OnboardingPage extends StatelessWidget {
  const OnboardingPage({super.key, this.onCompleted, this.isModal = false});

  final VoidCallback? onCompleted;
  final bool isModal;

  void _finish(BuildContext context, Settings settings) {
    settings.applyV2WelcomeShown(true);
    if (onCompleted != null) {
      onCompleted!();
    } else if (isModal) {
      Navigator.of(context).maybePop();
    }
  }

  void _skip(BuildContext context, Settings settings, UiStyle initialStyle) {
    // 跳过时严格保持进入前的风格（新装/老用户升级默认 Prism），永不反复弹出。
    if (!isModal && settings.uiStyle != initialStyle) {
      settings.applyUiStyle(initialStyle);
    }
    _finish(context, settings);
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    final repo = context.watch<Repo>();
    final dark = context.isDark;
    final initialStyle = isModal ? settings.uiStyle : UiStyle.prism;

    final colorStyleOptions = settings.isM3
        ? const [
            (ColorStyle.expressive, 'Expressive'),
            (ColorStyle.fidelity, '品牌保真'),
            (ColorStyle.vivid, '鲜明'),
            (ColorStyle.tinted, '微染'),
            (ColorStyle.soft, '柔和'),
            (ColorStyle.monochrome, '单色'),
          ]
        : const [
            (ColorStyle.soft, '柔和'),
            (ColorStyle.vivid, '鲜明'),
            (ColorStyle.tinted, '微染'),
            (ColorStyle.monochrome, '单色'),
          ];

    final accentOptions = <OnboardingAccentOption>[
      for (final preset in accentPresets.take(6))
        OnboardingAccentOption(
          value: preset.argb,
          label: preset.argb == 0 ? '壁纸取色' : preset.label,
          color: Color(accentArgbAt(preset.argb, dark: dark)),
          isCycle: preset.argb == accentHueCycle,
        ),
    ];

    const destinations = [
      NavigationDockDestination(glyph: HoboGlyphs.home, label: '微博'),
      NavigationDockDestination(glyph: HoboGlyphs.explore, label: '发现'),
      NavigationDockDestination(glyph: HoboGlyphs.messages, label: '消息'),
      NavigationDockDestination(glyph: HoboGlyphs.person, label: '我'),
    ];

    return OnboardingFlow(
      appName: 'Hobo',
      appIcon: HoboAppIcon(size: 68, shape: settings.iconShape),
      currentStyle: settings.uiStyle,
      onStyleChanged: settings.applyUiStyle,
      darkMode: settings.darkMode,
      onDarkModeChanged: settings.applyDarkMode,
      pureBlack: settings.pureBlack,
      onPureBlackChanged: settings.applyPureBlack,
      accentColor: settings.accentColor,
      accentOptions: accentOptions,
      onAccentChanged: settings.applyAccentColor,
      colorStyle: settings.activeColorStyle,
      colorStyleOptions: colorStyleOptions,
      onColorStyleChanged: settings.applyActiveColorStyle,
      isLoggedIn: repo.hasSession(),
      sampleCardBuilder: (_) => const HoboSampleStatusCard(),
      previewDestinations: destinations,
      highlights: const [
        OnboardingHighlight(
          icon: Glyphs.sparkles,
          title: 'Material 3 Expressive',
          subtitle: '动态色阶、分段圆角卡片、Expressive 交互与弹性弹簧',
        ),
        OnboardingHighlight(
          icon: Glyphs.palette,
          title: 'AMOLED 纯黑与高对比',
          subtitle: '双风格皆可开启纯黑深色与无障碍对比度',
        ),
        OnboardingHighlight(
          icon: HoboGlyphs.edit,
          title: '预测性返回与高效创作',
          subtitle: '原生预测性返回手势 + 智能避让 FAB，长按即可直达草稿箱',
        ),
      ],
      tips: const [
        OnboardingTipCard(
          icon: HoboGlyphs.home,
          title: '底栏效率手势',
          description: '单击当前栏回顶，双击首页刷新，长按「我」快速切号。',
        ),
        OnboardingTipCard(
          icon: Glyphs.tune,
          title: '排版与个性自由',
          description: '支持自定义背景图与 Monet 取色、5 分类独立字号字重、卡片/融合双评论样式与滚动自动隐藏。',
        ),
        OnboardingTipCard(
          icon: HoboGlyphs.tablet,
          title: '平板双栏 · 长按存图 · 超话签到',
          description: '平板/横屏自动切左侧栏 + 可拖拽双栏；长按图片/视频保存原文件，支持本地用户备注与超话一键签到。',
        ),
      ],
      onSkip: () => _skip(context, settings, initialStyle),
      onFinish: () => _finish(context, settings),
      onLoginFirst: () {
        settings.applyV2WelcomeShown(true);
        if (onCompleted != null) {
          onCompleted!();
        } else if (isModal) {
          Navigator.of(context).maybePop();
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) {
            unawaited(Future<void>.microtask(() {
              if (context.mounted) openLogin(context);
            }));
          }
        });
      },
    );
  }
}

/// 欢迎页与「MD Glass 界面风格」子页共用的真实微博样板卡片。
class HoboSampleStatusCard extends StatelessWidget {
  const HoboSampleStatusCard({super.key});

  static const Status _sampleStatus = Status(
    id: 'preview-md-glass',
    mid: 'preview-md-glass',
    textHtml: '轻点下方风格卡，即时感受 Prism 液态玻璃与 Material 3 Expressive 的色彩、圆角与控件反馈差异。',
    createdAt: '刚刚',
    source: 'MD Glass 2.0',
    reposts: 18,
    comments: 42,
    attitudes: 128,
    liked: true,
    user: User(id: 'preview-u', name: 'Hobo 设计预览'),
    retweeted: Status(
      id: 'preview-rt',
      mid: 'preview-rt',
      textHtml: '两套风格各自记住配色方案，液态玻璃参数无损保留，随时一秒无痛互切。',
      createdAt: '刚刚',
      source: 'MD Glass 2.0',
      user: User(id: 'preview-rt-u', name: 'MD Glass'),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return const StatusCard(
      status: _sampleStatus,
      showActions: false,
    );
  }
}
