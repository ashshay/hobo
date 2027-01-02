import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/settings.dart';
import 'glyphs.dart';
import 'press_scale.dart';

/// 轻提示：走 prism 的通知横幅，和系统通知同一套观感。
void showHoboToast(
  BuildContext context,
  String message, {
  BannerLevel level = BannerLevel.info,
}) {
  if (message.trim().isEmpty) return;
  BannerHost.maybeOf(context)?.show(message, level: level);
}

Future<bool?> showHoboConfirm(
  BuildContext context, {
  required String title,
  String? message,
  String confirmText = '确定',
  String cancelText = '取消',
  bool destructive = false,
}) {
  return showFloatingDialog<bool>(
    context: context,
    child: AlertDialog(
      title: title,
      showRim: false,
      destructive: destructive,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(cancelText),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(confirmText),
        ),
      ],
      child: message == null
          ? null
          : Text(
              message,
              style: AppTextStyle.subheadline
                  .of(context)
                  .copyWith(color: context.colorScheme.onSurfaceVariant),
            ),
    ),
  );
}

Future<void> showHoboAlert(
  BuildContext context, {
  required String title,
  String? message,
}) async {
  await showFloatingDialog<void>(
    context: context,
    child: AlertDialog(
      title: title,
      showRim: false,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('知道了'),
        ),
      ],
      child: message == null ? null : Text(message),
    ),
  );
}

/// 一个输入框的弹窗，返回用户输入；取消返回 null。
Future<String?> showHoboInputDialog(
  BuildContext context, {
  required String title,
  String initial = '',
  String hint = '',
  bool multiline = false,
  String confirmText = '确定',
}) {
  return showFloatingDialog<String>(
    context: context,
    child: _InputDialog(
      title: title,
      initial: initial,
      hint: hint,
      multiline: multiline,
      confirmText: confirmText,
    ),
  );
}

class _InputDialog extends StatefulWidget {
  const _InputDialog({
    required this.title,
    required this.initial,
    required this.hint,
    required this.multiline,
    required this.confirmText,
  });

  final String title;
  final String initial;
  final String hint;
  final bool multiline;
  final String confirmText;

  @override
  State<_InputDialog> createState() => _InputDialogState();
}

class _InputDialogState extends State<_InputDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    Navigator.of(context).pop(_controller.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: widget.title,
      showRim: false,
      hasFields: true,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        TextButton(onPressed: _submit, child: Text(widget.confirmText)),
      ],
      child: TextField(
        controller: _controller,
        autofocus: true,
        minLines: widget.multiline ? 3 : 1,
        maxLines: widget.multiline ? 6 : 1,
        decoration: InputDecoration(hintText: widget.hint),
        onSubmitted: (_) => _submit(),
      ),
    );
  }
}

/// 顶栏与折叠头共用的 Prism 液态玻璃材质计算：与底栏保持同一套风格、磨砂与折射参数。
LiquidGlassStyle hoboBarGlassStyle(
  ColorScheme scheme, {
  required DockGlassPreset dockGlassStyle,
  required double dockFrostAmount,
  required double dockRefractionAmount,
  required bool topBarGlassEdge,
}) {
  final base = dockGlassStyle == DockGlassPreset.crystal
      ? LiquidGlassStyle.crystalBar(
          scheme,
          frost: dockFrostAmount,
          refraction: dockRefractionAmount,
          haze: 0.45,
          hazeBlur: 12,
        )
      : LiquidGlassStyle.pill(scheme);
  // 贴边栏默认不要描边：暗色下全宽玻璃的折射/斜面会在沿边拉出一条亮线。
  return topBarGlassEdge ? base : base.withoutEdge();
}

/// 顶栏的液态玻璃壳：与底栏共用同一套档位、风格、磨砂与折射。
///
/// Material 3 Expressive 下绕过液态玻璃，改走轻雾色调毛玻璃（[M3GlassSurface]）；
/// 关闭 M3 毛玻璃时退回 Scrolled-Under Tonal 变色。
/// 关闭液态玻璃、没有 [LiquidGlassHost]、或关掉「顶栏毛玻璃模糊」时，
/// 退回原来的模糊 / 纯色底：省电模式和低端设备仍有一条清晰可读的顶栏。
class HoboBlurBar extends StatelessWidget {
  const HoboBlurBar({
    super.key,
    required this.child,
    this.scrolledUnder,
    this.isBottomBar = false,
  });

  final Widget child;

  /// 为空时自动读取 [ScrolledUnderScope.of]；首页等自管理滚动的页面可显式传入。
  final bool? scrolledUnder;

  /// 底部栏（输入栏等）走顶边描边与更高不透明度，不随 scrolledUnder 退化为全透明。
  final bool isBottomBar;

  @override
  Widget build(BuildContext context) {
    // 浮在滚动正文上方的顶栏 / 选项卡 / 底栏必须拦截自身区域的指针命中，
    // 否则 LiquidGlass / M3GlassSurface / DecoratedBox 的空白区域会穿透点击到被遮挡的列表内容。
    return Listener(
      behavior: HitTestBehavior.opaque,
      child: _buildSurface(context),
    );
  }

  Widget _buildSurface(BuildContext context) {
    final scheme = context.colorScheme;
    if (context.isM3) {
      final hasBackdrop = context.hasBackdrop;
      final under =
          isBottomBar || (scrolledUnder ?? ScrolledUnderScope.of(context));
      if (context.isM3GlassOn) {
        return M3GlassSurface(
          tier: M3GlassTier.chrome,
          baseColor: under ? scheme.surfaceContainer : scheme.surface,
          baseAlpha: isBottomBar
              ? 0.76
              : (under ? 0.74 : (hasBackdrop ? 0.60 : null)),
          baseSigma: isBottomBar
              ? 18.0
              : (under ? 16.0 : (hasBackdrop ? 10.0 : 0.0)),
          active: isBottomBar || under || hasBackdrop,
          borderEdges: isBottomBar
              ? M3GlassBorderEdges.top
              : M3GlassBorderEdges.bottom,
          enableSheen: false,
          child: child,
        );
      }
      final target = under ? scheme.surfaceContainer : scheme.surface;
      final side = under && target.a < 0.999
          ? Border(
              top: isBottomBar
                  ? BorderSide(
                      color: scheme.outlineVariant.withValues(alpha: 0.25),
                    )
                  : BorderSide.none,
              bottom: !isBottomBar
                  ? BorderSide(
                      color: scheme.outlineVariant.withValues(alpha: 0.25),
                    )
                  : BorderSide.none,
            )
          : null;
      return AnimatedContainer(
        duration: context.motionDuration(M3Motion.scrolledUnderDuration),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(color: target, border: side),
        child: child,
      );
    }
    final (
      :liquidGlass,
      :blurEffects,
      :dockGlassStyle,
      :dockFrostAmount,
      :dockRefractionAmount,
      :topBarGlassEdge,
    ) = context
        .select<
          Settings,
          ({
            LiquidGlassLevel liquidGlass,
            bool blurEffects,
            DockGlassPreset dockGlassStyle,
            double dockFrostAmount,
            double dockRefractionAmount,
            bool topBarGlassEdge,
          })
        >(
          (s) => (
            liquidGlass: s.liquidGlass,
            blurEffects: s.blurEffects,
            dockGlassStyle: s.dockGlassStyle,
            dockFrostAmount: s.dockFrostAmount,
            dockRefractionAmount: s.dockRefractionAmount,
            topBarGlassEdge: s.topBarGlassEdge,
          ),
        );
    final glassHost = LiquidGlassScope.of(context);
    if (!glassHost || !blurEffects || liquidGlass == LiquidGlassLevel.off) {
      return _HoboFrostedFallbackBar(child: child);
    }
    final style = hoboBarGlassStyle(
      scheme,
      dockGlassStyle: dockGlassStyle,
      dockFrostAmount: dockFrostAmount,
      dockRefractionAmount: dockRefractionAmount,
      topBarGlassEdge: topBarGlassEdge,
    );
    // 顶栏/底栏贴住屏幕边缘，四条边都是直角：它是一条栏，不是卡片。
    // 底栏阴影朝上投到正文上，顶栏朝下。
    return RepaintBoundary(
      child: LiquidGlass(
        style: style,
        borderRadius: BorderRadius.zero,
        shadows: [
          BoxShadow(
            color: scheme.shadow.withValues(
              alpha: scheme.brightness == Brightness.dark ? 0.22 : 0.08,
            ),
            blurRadius: 18,
            offset: Offset(0, isBottomBar ? -4 : 4),
          ),
        ],
        child: child,
      ),
    );
  }
}

/// 没有液态玻璃时的顶栏底：毛玻璃模糊（或实色）。
class _HoboFrostedFallbackBar extends StatelessWidget {
  const _HoboFrostedFallbackBar({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final tint = SurfaceLevel.page.colorOf(scheme);
    // 设置里的「模糊效果」就是给顶栏和玻璃面用的，关掉时退回实色。
    if (!context.select<Settings, bool>((settings) => settings.blurEffects)) {
      return ColoredBox(color: tint, child: child);
    }
    // sigma 12 在高分屏上仍有柔和毛玻璃感，同时显著降低逐帧回读模糊开销；
    // 外层隔离 RepaintBoundary，减少顶栏与滚动列表之间的重绘扩散。
    return RepaintBoundary(
      child: ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
          child: ColoredBox(
            color: tint.withValues(
              alpha: scheme.brightness == Brightness.dark ? 0.72 : 0.76,
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// 可滑出隐藏的顶栏壳：完全移出视口后自动 [Offstage]，把内部 [BackdropFilter]
/// 从合成树中撤掉，避免隐藏期间仍参与每帧光栅合成。
class HoboSlideHidden extends StatefulWidget {
  const HoboSlideHidden({
    super.key,
    required this.hidden,
    required this.child,
    this.offset = const Offset(0, -1),
    this.duration = const Duration(milliseconds: 220),
    this.curve = Curves.easeOutCubic,
  });

  final bool hidden;
  final Widget child;
  final Offset offset;
  final Duration duration;
  final Curve curve;

  @override
  State<HoboSlideHidden> createState() => _HoboSlideHiddenState();
}

class _HoboSlideHiddenState extends State<HoboSlideHidden> {
  late bool _offstage = widget.hidden;

  @override
  void didUpdateWidget(covariant HoboSlideHidden oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.hidden && _offstage) {
      _offstage = false;
    } else if (widget.hidden &&
        widget.duration == Duration.zero &&
        !_offstage) {
      _offstage = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Offstage(
      offstage: _offstage,
      child: AnimatedSlide(
        offset: widget.hidden ? widget.offset : Offset.zero,
        duration: widget.duration,
        curve: widget.curve,
        onEnd: () {
          if (widget.hidden && !_offstage && mounted) {
            setState(() => _offstage = true);
          }
        },
        child: widget.child,
      ),
    );
  }
}

/// prism 的��内顶栏。`PrismScaffold.bar` 要的是 [PreferredSizeWidget]，
/// 而 prism 的 [AppBar] 只是普通组件，这里补上首选高度。
class HoboAppBar extends StatelessWidget implements PreferredSizeWidget {
  const HoboAppBar({
    super.key,
    required this.title,
    this.leading,
    this.actions = const [],
    this.bottom,
    this.titleTextStyle,
    this.toolbarHeight,
    this.titleSpacing,
    this.centerTitle = false,
    this.hidden = false,
  });

  final Widget? title;
  final Widget? leading;
  final List<Widget> actions;

  /// 挂在标题栏下方的选项卡 / 筛选栏 / 搜索框，与标题栏共用一整块 [HoboBlurBar]。
  final PreferredSizeWidget? bottom;
  final TextStyle? titleTextStyle;
  final double? toolbarHeight;

  /// 标题与 leading 之间的间距：放搜索框时用它把输入框贴到返回键边上。
  final double? titleSpacing;

  /// 标题在整条顶栏里居中，而不是排在 leading 与 actions 之间那块空档里。
  ///
  /// 中间放胶囊这类等宽控件时要用它：默认布局的「中间」右边被 actions 占掉一块，
  /// 控件看上去会偏左。
  final bool centerTitle;

  /// 滚动信息流时整条顶栏向上滑走。
  final bool hidden;

  @override
  Size get preferredSize => Size.fromHeight(
    (toolbarHeight ?? pageToolbarHeight) + (bottom?.preferredSize.height ?? 0),
  );

  double _resolvedHeight(BuildContext context) =>
      toolbarHeight ?? (context.isM3 ? m3ToolbarHeight : pageToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final disabled = context.disableAnimations;
    final hiddenByScroll =
        hidden &&
        context.select<Settings, bool>((settings) => settings.topBarHidesOnScroll);
    final bar = AppBar(
      leading: leading,
      // 有返回键时，44dp 的 leading 槽位紧挨标题；默认 76dp 槽位会把
      // 返回按钮和标题/搜索框拉开一大截。
      leadingWidth: leading == null ? null : 44,
      title: title,
      actions: actions,
      centerTitle: centerTitle,
      titleTextStyle: titleTextStyle,
      toolbarHeight: _resolvedHeight(context),
      titleSpacing: titleSpacing ?? (leading == null ? null : 4),
      // 不裁掉自己，向上滑出的部分才不会被 ClipRect 截断。
      clipBehavior: Clip.none,
    );
    final bottom = this.bottom;
    return HoboSlideHidden(
      hidden: hiddenByScroll,
      duration: disabled ? Duration.zero : const Duration(milliseconds: 220),
      // 毛玻璃：列表滚到顶栏（含选项卡）下面时只透出模糊的一层，和底栏是同一套观感。
      // 始终保留 Column 包裹，避免 bottom 在 null / 非 null 间切换时卸载重建 bar，
      // 导致搜索页编辑已提交的搜索词时 SearchField 失焦并关闭输入法。
      child: HoboBlurBar(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [bar, ?bottom],
        ),
      ),
    );
  }
}

/// 液态玻璃主题下的悬浮操作按钮。
///
/// Prism 下跟随液态玻璃档位与底栏玻璃风格：
/// - 关闭液态玻璃（或模糊总开关关闭）或切到 M3 / MD Glass 时退回实色 [FloatingActionButton]；
/// - 「清透液态玻璃」跟随磨砂与折射滑块启用通透液态玻璃；
/// - 「Prism 磨砂 + 超高档」启用低模糊通透液态玻璃；
/// - 「Prism 磨砂 + 标准档」使用与底栏磨砂一致的更高不透明度、强模糊玻璃态。
class HoboGlassFab extends StatelessWidget {
  const HoboGlassFab({
    super.key,
    required this.onPressed,
    required this.icon,
    this.label,
    this.extended = true,
    this.onLongPress,
    this.tooltip,
  });

  static const double height = 56;
  static const double radius = 28;

  /// Prism 磨砂 + 标准档的 FAB 玻璃不透明度（与 [LiquidGlassStyle.tinted] 对齐）。
  static const double standardFrostAlpha = 0.82;

  /// Prism 磨砂 + 标准档的 FAB 模糊强度（与 [LiquidGlassStyle.pill] 的 hazeBlur 对齐）。
  static const double standardFrostBlur = 15.6;

  /// 超高档 / 清透液态玻璃下的通透底色不透明度。
  static const double clearTintAlpha = 0.46;

  final VoidCallback? onPressed;
  final Widget icon;

  /// 有文案时是 extended FAB；滚动时可借 [extended] 收起成圆钮。
  final Widget? label;
  final bool extended;
  final VoidCallback? onLongPress;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final prefs = _readFabGlassSettings(context);
    final glassOn =
        !context.isM3 &&
        LiquidGlassScope.of(context) &&
        prefs.blurEffects &&
        prefs.liquidGlass != LiquidGlassLevel.off;
    if (!glassOn) {
      final label = this.label;
      if (label != null) {
        return FloatingActionButton.extended(
          onPressed: onPressed,
          onLongPress: onLongPress,
          tooltip: tooltip,
          extended: extended,
          icon: icon,
          label: label,
        );
      }
      return FloatingActionButton(
        onPressed: onPressed,
        onLongPress: onLongPress,
        tooltip: tooltip,
        icon: icon,
      );
    }
    return _HoboGlassFabSurface(
      onPressed: onPressed,
      icon: icon,
      label: label,
      extended: extended,
      onLongPress: onLongPress,
      tooltip: tooltip,
      dockGlassStyle: prefs.dockGlassStyle,
      dockFrostAmount: prefs.dockFrostAmount,
      dockRefractionAmount: prefs.dockRefractionAmount,
    );
  }
}

typedef _FabGlassSettings = ({
  LiquidGlassLevel? liquidGlass,
  bool blurEffects,
  DockGlassPreset dockGlassStyle,
  double dockFrostAmount,
  double dockRefractionAmount,
});

_FabGlassSettings _readFabGlassSettings(BuildContext context) {
  try {
    return context.select<Settings, _FabGlassSettings>(
      (s) => (
        liquidGlass: s.liquidGlass,
        blurEffects: s.blurEffects,
        dockGlassStyle: s.dockGlassStyle,
        dockFrostAmount: s.dockFrostAmount,
        dockRefractionAmount: s.dockRefractionAmount,
      ),
    );
  } on ProviderNotFoundException {
    // 独立组件单测可能未挂载 Settings：仅依据 LiquidGlassScope 决定档位，风格按 Prism 磨砂默认。
    return (
      liquidGlass: null,
      blurEffects: true,
      dockGlassStyle: DockGlassPreset.prism,
      dockFrostAmount: defaultDockFrostAmount,
      dockRefractionAmount: defaultDockRefractionAmount,
    );
  }
}

class _HoboGlassFabSurface extends StatefulWidget {
  const _HoboGlassFabSurface({
    required this.onPressed,
    required this.icon,
    this.label,
    this.extended = true,
    this.onLongPress,
    this.tooltip,
    this.dockGlassStyle = DockGlassPreset.prism,
    this.dockFrostAmount = defaultDockFrostAmount,
    this.dockRefractionAmount = defaultDockRefractionAmount,
  });

  final VoidCallback? onPressed;
  final Widget icon;
  final Widget? label;
  final bool extended;
  final VoidCallback? onLongPress;
  final String? tooltip;
  final DockGlassPreset dockGlassStyle;
  final double dockFrostAmount;
  final double dockRefractionAmount;

  @override
  State<_HoboGlassFabSurface> createState() => _HoboGlassFabSurfaceState();
}

class _HoboGlassFabSurfaceState extends State<_HoboGlassFabSurface> {
  final WidgetStatesController _states = WidgetStatesController();

  @override
  void dispose() {
    _states.dispose();
    super.dispose();
  }

  LiquidGlassStyle _styleOf(
    ColorScheme scheme,
    LiquidGlassQuality quality,
  ) {
    final dark = scheme.brightness == Brightness.dark;
    if (widget.dockGlassStyle == DockGlassPreset.crystal) {
      final f = widget.dockFrostAmount.isFinite
          ? widget.dockFrostAmount.clamp(0.0, 1.0)
          : 0.0;
      final r = widget.dockRefractionAmount.isFinite
          ? widget.dockRefractionAmount.clamp(0.0, 1.0)
          : 0.0;
      return LiquidGlassStyle(
        tint: scheme.primary.withValues(alpha: HoboGlassFab.clearTintAlpha),
        blur: 24 * f,
        refraction: 40 * r,
        bevel: 24 * r,
        saturation: 1.12,
        rim: 0,
        rimWidth: 1.15,
        deepRefraction: true,
        diagonalRim: dark ? 0.36 : 0.56,
      );
    }
    final isUltra = quality == LiquidGlassQuality.ultra;
    return LiquidGlassStyle(
      // Prism 标准档 + Prism 磨砂用更实磨砂玻璃，超高档用低模糊通透液态玻璃。
      tint: scheme.primary.withValues(
        alpha: isUltra
            ? HoboGlassFab.clearTintAlpha
            : HoboGlassFab.standardFrostAlpha,
      ),
      blur: isUltra ? 2.5 : HoboGlassFab.standardFrostBlur,
      saturation: 1.2,
      rim: dark ? 0.14 : 0.2,
      rimWidth: 1.2,
      rimTail: 0.17,
      rimFocus: 1,
      rimAdded: 0.38,
      hairline: dark ? 0 : 0.34,
      hairlineSide: dark ? 0.73 : 0.5,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final radius = BorderRadius.circular(HoboGlassFab.radius);
    final hasLabel = widget.label != null;
    final isExtended = hasLabel && widget.extended;
    final style = _styleOf(scheme, LiquidGlassScope.qualityOf(context));
    final duration = context.motionDuration(M3Motion.defaultSpatialDuration);
    final curve = M3Motion.springCurve(
      M3Motion.defaultSpatial,
      M3Motion.defaultSpatialDuration,
    );
    final Widget content = hasLabel
        ? AnimatedSize(
            duration: duration,
            curve: curve,
            alignment: AlignmentDirectional.centerStart,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconTheme.merge(
                    data: IconThemeData(size: 24, color: scheme.onPrimary),
                    child: widget.icon,
                  ),
                  if (isExtended) ...[
                    const SizedBox(width: 8),
                    DefaultTextStyle(
                      style: AppTextStyle.footnote
                          .of(context, emphasized: true)
                          .copyWith(color: scheme.onPrimary),
                      child: widget.label!,
                    ),
                  ],
                ],
              ),
            ),
          )
        : Center(
            child: IconTheme.merge(
              data: IconThemeData(size: 24, color: scheme.onPrimary),
              child: widget.icon,
            ),
          );
    Widget button = ValueListenableBuilder<Set<WidgetState>>(
      valueListenable: _states,
      builder: (context, states, child) => LiquidGlass(
        style: style,
        borderRadius: radius,
        pressed: states.contains(WidgetState.pressed),
        shadows: [
          BoxShadow(
            color: scheme.shadow.withValues(alpha: dark ? 0.35 : 0.2),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
        child: child,
      ),
      child: PressSurface(
        fill: const Color(0x00000000),
        shape: RoundedRectangleBorder(borderRadius: radius),
        look: PressLook.none,
        foreground: scheme.onPrimary,
        minimum: hasLabel
            ? const BoxConstraints(
                minWidth: HoboGlassFab.height,
                minHeight: HoboGlassFab.height,
              )
            : const BoxConstraints.tightFor(
                width: HoboGlassFab.height,
                height: HoboGlassFab.height,
              ),
        onPressed: widget.onPressed,
        statesController: _states,
        clipsChild: true,
        child: SizedBox(
          height: HoboGlassFab.height,
          width: hasLabel ? null : HoboGlassFab.height,
          child: content,
        ),
      ),
    );
    if (widget.onLongPress != null) {
      button = GestureDetector(
        onLongPress: widget.onLongPress,
        child: button,
      );
    }
    final tooltip = widget.tooltip;
    if (tooltip != null && tooltip.isNotEmpty) {
      button = Semantics(
        container: true,
        button: true,
        excludeSemantics: true,
        label: tooltip,
        onTap: widget.onPressed,
        child: button,
      );
    }
    return button;
  }
}

/// 页面骨架：浮动标题栏 + 内容。内容自己处理顶部留白（见 [pageTopInset]）。
class HoboPage extends StatelessWidget {
  const HoboPage({
    super.key,
    required this.title,
    required this.body,
    this.actions = const [],
    this.leading,
    this.titleWidget,
    this.titleTextStyle,
    this.bottom,
    this.foot,
    this.footActions,
    this.floatingActionButton,
    this.backgroundColor,
    this.resizeToAvoidBottomInset,
    this.hidden = false,
  });

  final String title;
  final Widget body;
  final List<Widget> actions;
  final Widget? leading;
  final Widget? titleWidget;
  final TextStyle? titleTextStyle;

  /// 挂在标题栏下方并与之共用一块 [HoboBlurBar] 的选项卡 / 搜索栏 / 筛选条。
  final PreferredSizeWidget? bottom;
  final Widget? foot;
  final Widget? footActions;
  final Widget? floatingActionButton;
  final Color? backgroundColor;
  final bool? resizeToAvoidBottomInset;

  /// 滚动内容时整条顶栏向上滑走，和首页信息流一致。
  final bool hidden;

  @override
  Widget build(BuildContext context) {
    return PrismScaffold(
      backgroundColor: backgroundColor,
      resizeToAvoidBottomInset: resizeToAvoidBottomInset,
      bar: HoboAppBar(
        leading: leading,
        title: titleWidget ?? Text(title),
        titleTextStyle:
            titleTextStyle ??
            AppTextStyle.title3
                .of(context, emphasized: true)
                .copyWith(color: context.colorScheme.onSurface),
        actions: actions,
        bottom: bottom,
        hidden: hidden,
      ),
      body: body,
      foot: foot,
      footActions: footActions,
      floatingActionButton: floatingActionButton,
    );
  }
}

/// 返回按钮：和 prism 的页内导航一致的细箭头。
class HoboBackButton extends StatelessWidget {
  const HoboBackButton({super.key, this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onPressed ?? () => Navigator.of(context).maybePop(),
      tooltip: '返回',
      icon: const GlyphIcon(Glyphs.chevronBack, size: 26),
    );
  }
}

/// 副标题小按钮（顶栏右侧的「搜索」「更多」这类）。
class HoboBarAction extends StatelessWidget {
  const HoboBarAction({
    super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onPressed,
      child: Text(
        label,
        style: AppTextStyle.footnote
            .of(context, emphasized: true)
            .copyWith(color: context.colorScheme.primary),
      ),
    );
  }
}

/// 可点选、也可单独点右侧「×」删除的胶囊标签。
///
/// `prism_ui` 的 [Chip] 把整枚胶囊的点击绑成了 `onDeleted ?? onPressed`，
/// 同时传入两个回调时会吞掉点选动作；这里把标签主体和删除键拆成两个独立命中区。
class HoboRemovableChip extends StatelessWidget {
  const HoboRemovableChip({
    super.key,
    required this.label,
    this.onPressed,
    this.onDeleted,
  });

  final String label;
  final VoidCallback? onPressed;
  final VoidCallback? onDeleted;

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final deletable = onDeleted != null;
    final isM3 = context.isM3;
    final chipShape = styleShape(
      context,
      isM3 ? M3Corner.sm : AppCorner.full,
      isFull: !isM3,
      side: isM3 ? BorderSide(color: colorScheme.outlineVariant) : BorderSide.none,
    );
    return SizedBox(
      height: isM3 ? 32 : TonalButtonSize.section.button,
      child: PressSurface(
        fill: isM3
            ? colorScheme.surfaceContainerLow
            : context.surfaceLevel.next.colorOf(colorScheme),
        shape: chipShape,
        padding: EdgeInsets.only(left: isM3 ? 12 : 16, right: deletable ? 4 : (isM3 ? 12 : 16)),
        onPressed: onPressed,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.subheadline
                    .of(context, emphasized: true)
                    .copyWith(
                      color: colorScheme.onSurface,
                      fontSize: isM3 ? 13 : null,
                    ),
              ),
            ),
            if (deletable) ...[
              const SizedBox(width: 2),
              Semantics(
                container: true,
                button: true,
                label: '删除$label',
                child: PressSurface(
                  fill: const Color(0x00000000),
                  shape: styleShape(context, AppCorner.full, isFull: true),
                  padding: const EdgeInsets.all(6),
                  onPressed: onDeleted,
                  child: GlyphIcon(
                    Glyphs.close,
                    size: isM3 ? 15 : 16,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 页面内容顶部留白：浮动标题栏的高度。
double pageTopInset(BuildContext context) => context.appBarInset + 8;

/// 底部导航占掉的高度：手机是悬浮底栏，平板是左侧侧栏（底部只剩手势条）。
///
/// 平板上还沿用底栏那 100dp 留白就会在正文底下空出一条白边。
double shellBottomInset(BuildContext context) {
  if (context.usesNavigationRail) return MediaQuery.paddingOf(context).bottom;
  if (context.isM3) return m3NavigationInsetOf(context, hasFab: false);
  var style = NavigationDockStyle.floating;
  try {
    style = context.select<Settings, NavigationDockStyle>(
      (settings) => settings.navigationDockStyle,
    );
  } on ProviderNotFoundException {
    // 组件单测可能没挂 Settings：按默认悬浮底栏算即可。
  }
  return NavigationDock.insetOf(context, style: style);
}

/// 滚动内容底部留白：避开悬浮底栏与系统手势条。
double pageBottomInset(BuildContext context) => shellBottomInset(context) + 24;

/// 微博正文左右边距：跟随设置；独立预览 / 单测未挂 [Settings] 时回退默认 16dp。
double statusSideOf(BuildContext context) {
  try {
    return context.select<Settings, double>(
      (settings) => settings.statusSidePadding,
    );
  } on ProviderNotFoundException {
    return Settings.defaultStatusSidePadding;
  }
}

/// 卡片的圆角，和 prism 的列表卡一致。
const hoboCardRadius = AppCorner.lg;

/// 卡片按下时缩到 98.5%：整卡够大，缩太多会显得在抖。
const hoboCardPressScale = 0.985;

/// 图片、视频这类整块内容按下时缩到 97%，比卡片明显一档。
const hoboMediaPressScale = 0.97;

/// 一张圆角卡片，可点。卡片内边距默认 16。
class HoboCard extends StatelessWidget {
  const HoboCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.onPressed,
    this.onLongPress,
    this.fill,
    this.radius = hoboCardRadius,
    this.border,
    this.pressScale = hoboCardPressScale,
    this.selected = false,
    this.quietPress = false,
  });

  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final Color? fill;
  final double radius;
  final BorderSide? border;

  /// 按下时整张卡缩到多小。1 表示不动。滑动列表时不缩，只有按住 / 长按才缩。
  final double pressScale;

  /// 平板双栏里「就是右边这条」的那一张：描一圈主色细边，不抢正文的对比度。
  final bool selected;

  /// 关闭卡片自己的按压缩放 / 按压色块，只保留点击与长按手势。
  /// 扁平列表由外层负责通栏长按高亮，这时卡片不能再画一层圆角按压块。
  final bool quietPress;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final isM3 = context.isM3;
    final effectiveRadius = isM3 && radius == hoboCardRadius
        ? M3Corner.md
        : radius;
    final edge = border ??
        (selected
            ? BorderSide(
                color: scheme.primary.withValues(alpha: isM3 ? 0.72 : 0.55),
                width: 1.5,
              )
            : null);
    final resolvedFill = fill ??
        (isM3
            ? scheme.surfaceContainerLow
            : context.surfaceLevel.next.colorOf(scheme));
    final shape = styleShape(
      context,
      effectiveRadius,
      side:
          edge ??
          (isM3
              ? m3ReadingBorderSide(context, fill: resolvedFill)
              : BorderSide.none),
    );
    final card = PressSurface(
      fill: resolvedFill,
      shape: shape,
      look: quietPress ? PressLook.none : PressLook.ink,
      padding: padding,
      onPressed: onPressed,
      child: child,
    );
    // M3 模式下信息流卡片保持克制稳重，不叠加整体弹性缩放。
    // Prism 下缩放放在按压面外面：滚动区域里只在按住 / 长按时才缩。
    final pressable = onPressed != null || onLongPress != null;
    final scaled = !isM3 && pressable && pressScale != 1
        ? PressScale(scale: pressScale, child: card)
        : card;
    if (onLongPress == null) return scaled;
    return GestureDetector(
      onLongPress: () {
        Feedback.forLongPress(context);
        onLongPress!();
      },
      behavior: HitTestBehavior.opaque,
      child: scaled,
    );
  }
}

/// 一行「标题 + 副标题 + 右侧箭头/开关」的设置项。
///
/// **别同时给 [trailing] 一个开关、又给整行 [onPressed]**：整行的按压面会在按下时
/// 先接住点击，里面的开关永远收不到。需要两者都行时，把整行包一层
/// `GestureDetector`（行本身不传 [onPressed]），开关就能自己吃掉自己那一块。
class HoboRow extends StatelessWidget {
  const HoboRow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onPressed,
    this.showChevron = false,
    this.danger = false,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onPressed;
  final bool showChevron;
  final bool danger;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final color = danger
        ? context.colorScheme.error
        : context.colorScheme.onSurface;
    return PressSurface(
      fill: const Color(0x00000000),
      shape: AppShape.none,
      padding: padding,
      onPressed: onPressed,
      child: Row(
        children: [
          if (leading != null) ...[
            IconTheme.merge(
              data: IconThemeData(
                color: danger
                    ? context.colorScheme.error
                    : context.colorScheme.primary,
                size: 22,
              ),
              child: leading!,
            ),
            const SizedBox(width: 14),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: AppTextStyle.body.of(context).copyWith(color: color),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: AppTextStyle.footnote
                        .of(context)
                        .copyWith(color: context.colorScheme.onSurfaceVariant),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 12), trailing!],
          if (showChevron)
            GlyphIcon(
              Glyphs.chevronForward,
              size: 18,
              color: context.colorScheme.onSurfaceVariant,
            ),
        ],
      ),
    );
  }
}

/// 一组设置项：Prism 为整块卡片 + 分隔线；M3 Expressive 为独立分段圆角卡片（2dp 缝隙 + 按压形变）。
class HoboSection extends StatelessWidget {
  const HoboSection({
    super.key,
    required this.title,
    required this.children,
    this.footer,
  });

  final String? title;
  final List<Widget> children;
  final String? footer;

  @override
  Widget build(BuildContext context) {
    final isM3 = context.isM3;
    final scheme = context.colorScheme;
    final Widget group;
    if (isM3) {
      group = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) const SizedBox(height: 2),
              _M3SegmentedRowFrame(
                index: i,
                count: children.length,
                color: scheme.surfaceContainer,
                child: children[i],
              ),
            ],
          ],
        ),
      );
    } else {
      final rows = <Widget>[];
      for (var i = 0; i < children.length; i++) {
        if (i > 0) rows.add(const _Hairline());
        rows.add(children[i]);
      }
      group = Container(
        margin: const EdgeInsets.symmetric(horizontal: 16),
        decoration: ShapeDecoration(
          color: context.surfaceLevel.next.colorOf(scheme),
          shape: AppShape.all(context.corner(hoboCardRadius)),
        ),
        child: ClipRSuperellipse(
          borderRadius: BorderRadius.circular(context.corner(hoboCardRadius)),
          child: Column(children: rows),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 18, 16, 8),
            child: Text(
              title!,
              style: AppTextStyle.footnote
                  .of(context, emphasized: true)
                  .copyWith(
                    color: isM3 ? scheme.primary : scheme.onSurfaceVariant,
                  ),
            ),
          ),
        group,
        if (footer != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 8, 28, 0),
            child: Text(
              footer!,
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
      ],
    );
  }
}

class _M3SegmentedRowFrame extends StatefulWidget {
  const _M3SegmentedRowFrame({
    required this.index,
    required this.count,
    required this.color,
    required this.child,
  });

  final int index;
  final int count;
  final Color color;
  final Widget child;

  @override
  State<_M3SegmentedRowFrame> createState() => _M3SegmentedRowFrameState();
}

class _M3SegmentedRowFrameState extends State<_M3SegmentedRowFrame> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final side = m3ReadingBorderSide(context, fill: widget.color);
    final shape = m3SegmentedRowShape(
      context,
      index: widget.index,
      count: widget.count,
      pressed: _pressed,
    ).copyWith(side: side);
    return Listener(
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: AnimatedContainer(
        duration: context.motionDuration(M3Motion.fastSpatialDuration),
        curve: M3Motion.springCurve(
          M3Motion.fastSpatial,
          M3Motion.fastSpatialDuration,
        ),
        decoration: ShapeDecoration(color: widget.color, shape: shape),
        clipBehavior: Clip.antiAlias,
        child: widget.child,
      ),
    );
  }
}

/// 空态 / 错误态。
class HoboEmpty extends StatelessWidget {
  const HoboEmpty({
    super.key,
    required this.title,
    this.message,
    this.action,
    this.icon = HoboGlyphs.list,
  });

  final String title;
  final String? message;
  final Widget? action;
  final Glyph icon;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GlyphIcon(
              icon,
              size: 44,
              color: context.colorScheme.onSurfaceVariant.withValues(
                alpha: 0.5,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: AppTextStyle.headline
                  .of(context)
                  .copyWith(color: context.colorScheme.onSurface),
            ),
            if (message != null) ...[
              const SizedBox(height: 6),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: AppTextStyle.footnote
                    .of(context)
                    .copyWith(color: context.colorScheme.onSurfaceVariant),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 18), action!],
          ],
        ),
      ),
    );
  }
}

/// 首屏加载。
class HoboLoading extends StatelessWidget {
  const HoboLoading({super.key, this.label});

  final String? label;

  @override
  Widget build(BuildContext context) {
    final isM3 = context.isM3;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          isM3
              ? const ExpressiveLoadingIndicator(size: 36)
              : const ActivityIndicator(size: 24),
          if (label != null) ...[
            const SizedBox(height: 10),
            Text(
              label!,
              style: AppTextStyle.footnote
                  .of(context)
                  .copyWith(color: context.colorScheme.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }
}

/// 列表底部「正在加载更多 / 到底了」。
class HoboListFooter extends StatelessWidget {
  const HoboListFooter({super.key, required this.loading, required this.atEnd});

  final bool loading;
  final bool atEnd;

  @override
  Widget build(BuildContext context) {
    if (!loading && !atEnd) return const SizedBox(height: 24);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 20),
      child: Center(
        child: loading
            ? (context.isM3
                  ? const ExpressiveLoadingIndicator(size: 22)
                  : const ActivityIndicator(size: 18))
            : Text(
                '没有更多了',
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: context.colorScheme.onSurfaceVariant),
              ),
      ),
    );
  }
}

/// 底部弹层的内容：`SingleChildScrollView` + 高度收缩的 Column。
class HoboSheetBody extends StatelessWidget {
  const HoboSheetBody({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        16,
        pageTopInset(context),
        16,
        16 + MediaQuery.paddingOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

/// 一个选项。
class HoboChoice<T> {
  const HoboChoice({
    required this.value,
    required this.label,
    this.subtitle,
    this.leading,
    this.selected = false,
  });

  final T value;
  final String label;
  final String? subtitle;
  final Widget? leading;
  final bool selected;
}

/// 选择一项：浮动对话框里的选项卡。返回选中的值，取消返回 null。
///
/// 这里刻意用 `showFloatingDialog` 而不是 `showSheet`：prism 的 SnapSheet 在内容比
/// 初始 detent 高时会停在「hold」状态，整块内容不接收点击（表现为点了没反应）。
Future<T?> showHoboChoices<T>(
  BuildContext context, {
  required String title,
  required List<HoboChoice<T>> choices,
  String cancelText = '取消',
}) {
  return showFloatingDialog<T>(
    context: context,
    child: _ChoiceCard<T>(
      title: title,
      choices: choices,
      cancelText: cancelText,
    ),
  );
}

class _ChoiceCard<T> extends StatelessWidget {
  const _ChoiceCard({
    required this.title,
    required this.choices,
    required this.cancelText,
  });

  final String title;
  final List<HoboChoice<T>> choices;
  final String cancelText;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: title,
      showRim: false,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(cancelText),
        ),
      ],
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.5,
          minWidth: 240,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final choice in choices)
                if (context.isM3 && choice.selected)
                  DecoratedBox(
                    decoration: ShapeDecoration(
                      color: context.colorScheme.secondaryContainer,
                      shape: styleShape(context, M3Corner.md),
                    ),
                    child: HoboRow(
                      title: choice.label,
                      subtitle: choice.subtitle,
                      leading: choice.leading,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 10,
                      ),
                      trailing: GlyphIcon(
                        HoboGlyphs.check,
                        size: 18,
                        color: context.colorScheme.onSecondaryContainer,
                      ),
                      onPressed: () => Navigator.of(context).pop(choice.value),
                    ),
                  )
                else
                  HoboRow(
                    title: choice.label,
                    subtitle: choice.subtitle,
                    leading: choice.leading,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 10,
                    ),
                    trailing: choice.selected
                        ? GlyphIcon(
                            HoboGlyphs.check,
                            size: 18,
                            color: context.colorScheme.primary,
                          )
                        : null,
                    onPressed: () => Navigator.of(context).pop(choice.value),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 动作菜单：一组「文字 → 动作」，点完自动收起。
///
/// 每个动作左侧统一带单线图标；文案语义由 [actionGlyphForLabel] 决定。
/// 具体规则（复制链接 / 私信 / 转发链 / 归档 / 图片分享）必须排在
/// 「复制 / 发送 / 分享」这类通用词之前，避免被抢走。
Glyph actionGlyphForLabel(String label) {
  final text = label.trim().toLowerCase();
  bool has(String word) => text.contains(word);

  // 归档要排在复制 / 导出之前；复制链接要排在复制之前。
  if (has('归档') || has('archive')) return HoboGlyphs.archive;
  if (has('复制链接') || has('copy link')) return HoboGlyphs.copyLink;
  if (has('私信') ||
      has('发给') ||
      has('send dm') ||
      has('send message')) {
    return HoboGlyphs.sendDm;
  }
  if (has('转发链') || has('repost chain')) return HoboGlyphs.repostChain;
  if (has('图片分享') || has('分享图片')) return HoboGlyphs.image;
  if (has('长图') || has('long image')) return HoboGlyphs.longImage;
  if (has('取消收藏')) return HoboGlyphs.bookmarkOutline;
  if (has('收藏') || has('favorite') || has('bookmark')) {
    return HoboGlyphs.bookmark;
  }
  if (has('复制') || has('copy')) return Glyphs.copy;
  if (has('分享') || has('share')) return HoboGlyphs.share;
  // 「删除评论」要先于「评论」命中，否则会被当成评论动作。
  if (has('删除') || has('delete') || has('remove')) return HoboGlyphs.delete;
  if (has('回复') || has('评论') || has('reply') || has('comment')) {
    return HoboGlyphs.comment;
  }
  if (has('屏蔽') || has('拉黑') || has('block')) return HoboGlyphs.block;
  if (has('举报') || has('report')) return HoboGlyphs.shield;
  if (has('翻译') || has('translate')) return HoboGlyphs.textSize;
  if (has('下载') ||
      has('保存') ||
      has('download') ||
      has('save')) {
    return HoboGlyphs.download;
  }
  if (has('编辑') || has('修改') || has('edit')) return HoboGlyphs.edit;
  if (has('链接') || has('link')) return HoboGlyphs.link;
  if (has('浏览器') ||
      has('外部打开') ||
      has('open in browser') ||
      has('open external')) {
    return HoboGlyphs.openExternal;
  }
  if (has('刷新') || has('重试') || has('refresh') || has('retry')) {
    return HoboGlyphs.refresh;
  }
  if (has('图片') || has('image') || has('photo')) return HoboGlyphs.image;
  if (has('视频') || has('video')) return HoboGlyphs.play;
  if (has('关注') || has('follow')) return HoboGlyphs.person;
  return HoboGlyphs.more;
}

Future<void> showHoboActionSheet(
  BuildContext context, {
  required String title,
  required List<(String, VoidCallback)> actions,
}) async {
  final index = await showHoboChoices<int>(
    context,
    title: title,
    choices: [
      for (final (i, action) in actions.indexed)
        HoboChoice(
          value: i,
          label: action.$1,
          leading: GlyphIcon(
            actionGlyphForLabel(action.$1),
            size: 18,
            color: context.colorScheme.onSurfaceVariant,
          ),
        ),
    ],
  );
  if (index == null || index < 0 || index >= actions.length) return;
  actions[index].$2();
}

/// 把一次异步操作的异常统一转成 banner，避免每条调用都写一遍 try/catch。
Future<void> runGuarded(
  BuildContext context,
  Future<void> Function() action, {
  void Function(Object error)? onError,
}) async {
  try {
    await action();
  } on Object catch (error) {
    final message = error.toString();
    if (!context.mounted) return;
    onError?.call(error);
    showHoboToast(
      context,
      message.isEmpty ? '操作失败' : message,
      level: BannerLevel.error,
    );
  }
}

/// 0.5dp 的分隔线：prism 的 Divider 没有 color 参数，这里自己画一条。
class _Hairline extends StatelessWidget {
  const _Hairline();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 0.5,
      margin: const EdgeInsets.only(left: 16),
      color: context.colorScheme.outlineVariant.withValues(alpha: 0.4),
    );
  }
}
