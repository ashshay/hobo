import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../chrome.dart';
import 'glyphs.dart';

/// 首页底栏 / 侧栏的动态指示器图标：
/// - [HomeIndicatorMode.refresh]：刷新图标；
/// - [HomeIndicatorMode.refreshing]：连续旋转的刷新图标；
/// - [HomeIndicatorMode.count]：刷新出的微博数量数字（无底色，超过 99 显示 `99+`）。
///
/// 发现页复用同一套形态，只是默认图标换成「发现」、语义名词换成「推荐」。
class HomeNavIndicatorIcon extends StatefulWidget {
  const HomeNavIndicatorIcon({
    super.key,
    required this.mode,
    required this.count,
    required this.isM3,
    this.homeGlyph = HoboGlyphs.home,
    this.homeSemantics = '微博',
    this.noun = '微博',
  });

  final HomeIndicatorMode mode;
  final int count;
  final bool isM3;

  /// 默认（[HomeIndicatorMode.home]）形态的图标：首页用 home，发现页用 explore。
  final Glyph homeGlyph;

  /// 默认形态的语义标签。
  final String homeSemantics;

  /// 刷新相关语义里的名词：首页是「微博」，发现页是「推荐」。
  final String noun;

  @override
  State<HomeNavIndicatorIcon> createState() => _HomeNavIndicatorIconState();
}

class _HomeNavIndicatorIconState extends State<HomeNavIndicatorIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 850),
  );
  bool _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = context.disableAnimations;
    _syncSpin();
  }

  @override
  void didUpdateWidget(covariant HomeNavIndicatorIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncSpin();
  }

  void _syncSpin() {
    final shouldSpin =
        widget.mode == HomeIndicatorMode.refreshing && !_reduceMotion;
    if (shouldSpin) {
      if (!_spin.isAnimating) _spin.repeat();
    } else if (_spin.isAnimating || _spin.value != 0) {
      _spin
        ..stop()
        ..reset();
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final inherited = IconTheme.of(context);
    final slotHeight = widget.isM3 ? 24.0 : 28.0;
    final glyphSize = widget.isM3 ? (inherited.size ?? 22.0) : 24.0;
    final glyphColor = widget.isM3
        ? (inherited.color ?? scheme.onSecondaryContainer)
        : scheme.primary;

    final Widget content;
    final String semanticsLabel;
    switch (widget.mode) {
      case HomeIndicatorMode.home:
        semanticsLabel = widget.homeSemantics;
        content = SizedBox(
          key: const ValueKey('home-indicator-home'),
          width: slotHeight,
          height: slotHeight,
          child: Center(
            child: GlyphIcon(
              widget.homeGlyph,
              size: glyphSize,
              color: glyphColor,
              fill: 1,
            ),
          ),
        );
      case HomeIndicatorMode.refresh:
        semanticsLabel = '刷新${widget.noun}';
        content = SizedBox(
          key: const ValueKey('home-indicator-refresh'),
          width: slotHeight,
          height: slotHeight,
          child: Center(
            child: GlyphIcon(
              HoboGlyphs.refresh,
              size: glyphSize,
              color: glyphColor,
            ),
          ),
        );
      case HomeIndicatorMode.refreshing:
        semanticsLabel = '正在刷新${widget.noun}';
        content = SizedBox(
          key: const ValueKey('home-indicator-refreshing'),
          width: slotHeight,
          height: slotHeight,
          child: Center(
            child: RotationTransition(
              turns: _spin,
              child: GlyphIcon(
                HoboGlyphs.refresh,
                size: glyphSize,
                color: glyphColor,
              ),
            ),
          ),
        );
      case HomeIndicatorMode.count:
        final label = ChromeController.formatRefreshedCount(widget.count);
        final hasNew = widget.count > 0;
        semanticsLabel = hasNew
            ? '刷新出 $label 条新${widget.noun}'
            : '已是最新${widget.noun}';
        final textColor = hasNew
            ? glyphColor
            : glyphColor.withValues(alpha: 0.72);
        final compact = label.length >= 3;
        final fontSize = widget.isM3
            ? (compact ? 15.0 : 18.5)
            : (compact ? 16.0 : 20.0);
        content = SizedBox(
          key: ValueKey('home-indicator-count-$label'),
          height: slotHeight,
          child: Center(
            child: FittedBox(
              key: const ValueKey('home-indicator-count-value'),
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  fontSize: fontSize,
                  height: 1.0,
                  fontWeight: FontWeight.w700,
                  color: textColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        );
    }

    return Semantics(
      label: semanticsLabel,
      child: AnimatedSwitcher(
        duration: _reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 220),
        switchInCurve: Curves.easeOutBack,
        switchOutCurve: Curves.easeIn,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.78, end: 1.0).animate(animation),
            child: child,
          ),
        ),
        child: content,
      ),
    );
  }
}
