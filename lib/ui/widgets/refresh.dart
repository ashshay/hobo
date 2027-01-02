import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import 'glyphs.dart';

/// prism 风格的下拉刷新。
///
/// 列表用的是夹边滚动（没有回弹），所以这里不位移内容，只在顶部浮出一颗小药丸：
/// 下拉时随手指淡入放大，松手超过阈值就转圈刷新，刷新完再收回去。
class HoboRefresh extends StatefulWidget {
  const HoboRefresh({
    super.key,
    required this.onRefresh,
    required this.child,
    this.topInset = 0,
    this.refreshing = false,
  });

  final Future<void> Function() onRefresh;
  final Widget child;

  /// 指示器落点：列表内容顶部留白（顶栏高度），免得被顶栏盖住。
  final double topInset;

  /// 外部触发的刷新态（如点击底栏「微博」回顶刷新）：无需下拉手势也会浮出旋转药丸。
  final bool refreshing;

  @override
  State<HoboRefresh> createState() => _HoboRefreshState();
}

class _HoboRefreshState extends State<HoboRefresh>
    with SingleTickerProviderStateMixin {
  static const _threshold = 72.0;
  static const _maxPull = 132.0;
  static const _hold = 52.0;

  late final AnimationController _settle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  );
  late final Animation<double> _curve = CurvedAnimation(
    parent: _settle,
    curve: Curves.easeOutCubic,
  );

  double _pull = 0;
  double _from = 0;
  double _to = 0;
  bool _refreshing = false;
  bool _atTop = true;
  bool _tracking = false;
  int? _pointer;
  double _startY = 0;
  double _startPull = 0;

  @override
  void initState() {
    super.initState();
    _settle.addListener(_tick);
    if (widget.refreshing) {
      _pull = _hold;
    }
  }

  @override
  void didUpdateWidget(covariant HoboRefresh oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.refreshing != oldWidget.refreshing && !_refreshing) {
      _animateTo(widget.refreshing ? _hold : 0);
    }
  }

  @override
  void dispose() {
    _settle.dispose();
    super.dispose();
  }

  void _tick() {
    final value = _from + (_to - _from) * _curve.value;
    if (value == _pull) return;
    setState(() => _pull = value);
  }

  void _animateTo(double target) {
    _from = _pull;
    _to = target;
    _settle
      ..stop()
      ..value = 0
      ..forward();
  }

  void _updateTopFromMetrics(ScrollMetrics metrics) {
    if (metrics.axis != Axis.vertical) return;
    _atTop = metrics.extentBefore <= 0;
    if (!_atTop && _tracking) {
      _tracking = false;
      if (_pull > 0) _animateTo(0);
    }
  }

  bool _onNotification(Notification notification) {
    if (notification is ScrollNotification) {
      _updateTopFromMetrics(notification.metrics);
    } else if (notification is ScrollMetricsNotification) {
      _updateTopFromMetrics(notification.metrics);
    }
    return false;
  }

  void _onPointerDown(PointerDownEvent event) {
    if (_refreshing || widget.refreshing || _pointer != null) return;
    _pointer = event.pointer;
    _tracking = _atTop;
    _startY = event.position.dy;
    _startPull = _pull;
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (!_tracking || event.pointer != _pointer) return;
    final dy = event.position.dy - _startY;
    final next = (_startPull + dy * 0.5).clamp(0.0, _maxPull);
    if (next == _pull) return;
    _settle.stop();
    setState(() => _pull = next);
  }

  void _onPointerEnd(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    final tracking = _tracking;
    _tracking = false;
    if (!tracking) return;
    if (_pull >= _threshold) {
      _start();
    } else if (_pull > 0) {
      _animateTo(0);
    }
  }

  Future<void> _start() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    _animateTo(_hold);
    try {
      await widget.onRefresh();
    } on Object {
      // 失败由调用方提示，这里只负责把指示器收回去。
    } finally {
      if (mounted) {
        setState(() => _refreshing = false);
        _animateTo(0);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = _refreshing || widget.refreshing;
    final progress = (_pull / _threshold).clamp(0.0, 1.0);
    final shown = active ? 1.0 : progress;
    final visible = _pull > 0.5 || active;
    final isM3 = context.isM3;
    final scheme = context.colorScheme;
    return Stack(
      children: [
        Positioned.fill(
          child: NotificationListener<Notification>(
            onNotification: _onNotification,
            child: Listener(
              onPointerDown: _onPointerDown,
              onPointerMove: _onPointerMove,
              onPointerUp: _onPointerEnd,
              onPointerCancel: _onPointerEnd,
              child: widget.child,
            ),
          ),
        ),
        if (visible)
          Positioned(
            left: 0,
            right: 0,
            top: widget.topInset + 6 + _pull * 0.55,
            child: IgnorePointer(
              child: Center(
                child: Opacity(
                  opacity: shown,
                  child: Transform.scale(
                    scale: 0.72 + 0.28 * shown,
                    child: isM3
                        ? Container(
                            width: 40,
                            height: 40,
                            alignment: Alignment.center,
                            decoration: ShapeDecoration(
                              color: scheme.surfaceContainerLow,
                              shadows: [
                                BoxShadow(
                                  color: scheme.shadow.withValues(alpha: 0.16),
                                  blurRadius: 10,
                                  offset: const Offset(0, 3),
                                ),
                              ],
                              shape: const CircleBorder(),
                            ),
                            child: active
                                ? const ExpressiveLoadingIndicator(size: 24)
                                : Transform.rotate(
                                    angle: progress * 4.4,
                                    child: GlyphIcon(
                                      HoboGlyphs.refresh,
                                      size: 20,
                                      color: progress >= 1.0
                                          ? scheme.primary
                                          : scheme.onSurfaceVariant,
                                    ),
                                  ),
                          )
                        : Container(
                            width: 34,
                            height: 34,
                            alignment: Alignment.center,
                            decoration: ShapeDecoration(
                              color: SurfaceLevel.floatingOf(
                                scheme,
                              ).colorOf(scheme),
                              shadows: dockShadows(scheme),
                              shape: AppShape.full,
                            ),
                            child: active
                                ? const ActivityIndicator(size: 16)
                                : GlyphIcon(
                                    HoboGlyphs.refresh,
                                    size: 16,
                                    color: scheme.onSurfaceVariant,
                                  ),
                          ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
