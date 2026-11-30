import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// 按下即缩小的容器，给卡片、图片、视频这类没有 prism 按压面的整块内容用。
///
/// 只挂 [Listener]，不进手势竞技场：里面的 tap / 长按 / 列表滚动都照常识别，
/// 这里只负责"按住不放的那一帧就有反馈"。
///
/// 缩放在可滚动区域里是**延迟**触发并且中途会放弃的：手指按下后先等
/// [inScrollHold]，这段时间里手指移动超过 [_cancelSlop]、或者外层 [Scrollable]
/// 开始滚动，就立刻回弹，连第一帧都不缩。快速滑动列表因此完全不会看到卡片一缩一缩，
/// 只有按住 / 长按才有缩小；点按的即时反馈由 prism 的墨水与星点负责。
/// 不在滚动区域里的按钮（顶栏图标这类）没有延迟感，按下就缩。
class PressScale extends StatefulWidget {
  const PressScale({
    super.key,
    this.scale = 0.97,
    this.enabled = true,
    this.holdDelay,
    required this.child,
  });

  /// 按下时缩到多小。
  final double scale;
  final bool enabled;

  /// 按下后等多久才开始缩。null 表示自动：在可滚动区域里用 [inScrollHold]，
  /// 其余场景立即缩。
  final Duration? holdDelay;

  /// 可滚动区域里按下后等这么久才缩，比一般手指开始滑动的时刻稍晚一点。
  static const inScrollHold = Duration(milliseconds: 60);

  final Widget child;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale>
    with SingleTickerProviderStateMixin {
  static const _down = Duration(milliseconds: 90);
  static const _up = Duration(milliseconds: 140);

  /// 比 kTouchSlop（18）更早：手指一动就回弹，不等手势竞技场判负。
  static const _cancelSlop = 10.0;

  late final _press = AnimationController(
    vsync: this,
    duration: _down,
    reverseDuration: _up,
  );
  late final _curve = CurvedAnimation(parent: _press, curve: Curves.easeOutCubic);

  int? _pointer;
  Offset? _origin;
  Timer? _hold;
  ScrollPosition? _scroll;
  double _pixels = 0;
  double _downPixels = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scroll = Scrollable.maybeOf(context)?.position;
    if (identical(scroll, _scroll)) return;
    _scroll?.removeListener(_onScroll);
    _scroll = scroll;
    _pixels = scroll?.pixels ?? 0;
    scroll?.addListener(_onScroll);
  }

  @override
  void dispose() {
    _hold?.cancel();
    _scroll?.removeListener(_onScroll);
    _curve.dispose();
    _press.dispose();
    super.dispose();
  }

  bool get _active => widget.enabled && !context.disableAnimations;

  Duration get _delay =>
      widget.holdDelay ?? (_scroll == null ? Duration.zero : PressScale.inScrollHold);

  /// 位置真的动了才叫滚动：`isScrollingNotifier` 在按下当帧就会被 hold 活动点亮，
  /// 拿它判断等于所有列表按压一律作废，所以看偏移量。
  void _onScroll() {
    final pixels = _scroll?.pixels ?? 0;
    if ((pixels - _pixels).abs() <= 0.5) return;
    _pixels = pixels;
    _release();
  }

  /// 按下之后列表有没有动过：按住不放时手指没移，偏移量不会变。
  bool get _scrolledSinceDown {
    final scroll = _scroll;
    return scroll != null && (scroll.pixels - _downPixels).abs() > 0.5;
  }

  void _onDown(PointerDownEvent event) {
    if (!_active || _pointer != null) return;
    _pointer = event.pointer;
    _origin = event.position;
    _downPixels = _scroll?.pixels ?? 0;
    final delay = _delay;
    if (delay <= Duration.zero) {
      _press.forward();
      return;
    }
    _hold = Timer(delay, () {
      _hold = null;
      if (!mounted || _pointer == null || _scrolledSinceDown) return;
      _press.forward();
    });
  }

  void _onMove(PointerMoveEvent event) {
    if (event.pointer != _pointer) return;
    final origin = _origin;
    if (origin == null) return;
    if ((event.position - origin).distance > _cancelSlop) _release();
  }

  void _release() {
    _hold?.cancel();
    _hold = null;
    final pressed = _pointer != null;
    _pointer = null;
    _origin = null;
    if (pressed) _press.reverse();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: _onDown,
      onPointerMove: _onMove,
      onPointerUp: (_) => _release(),
      onPointerCancel: (_) => _release(),
      child: AnimatedBuilder(
        animation: _curve,
        builder: (context, child) => Transform.scale(
          scale: 1 - (1 - widget.scale) * _curve.value,
          child: child,
        ),
        child: widget.child,
      ),
    );
  }
}
