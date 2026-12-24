import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart' hide PredictiveBackHost;

import '../predictive_back.dart';

/// 半屏弹窗的非线性物理参数与几何计算工具（移植自 TiebaFrosted）。
abstract final class HalfSheetPhysics {
  static final SpringDescription enterSpring =
      SpringDescription.withDampingRatio(
        mass: 1.0,
        stiffness: 400.0,
        ratio: 0.82,
      );

  static final SpringDescription detentSpring =
      SpringDescription.withDampingRatio(
        mass: 1.0,
        stiffness: 420.0,
        ratio: 0.82,
      );

  static final SpringDescription velocitySpring =
      SpringDescription.withDampingRatio(
        mass: 1.0,
        stiffness: 520.0,
        ratio: 1.0,
      );

  static const Duration enterDuration = Duration(milliseconds: 440);
  static const Duration exitDuration = Duration(milliseconds: 260);

  static final Curve enterCurve = SpringCurve(
    enterSpring,
    seconds: enterDuration.inMicroseconds / Duration.microsecondsPerSecond,
  );

  static const Curve exitEase = Cubic(0.22, 1.0, 0.36, 1.0);
  static const Curve scaleCurve = Curves.easeOutQuart;
  static const Curve scrimCurve = Curves.easeOutCubic;

  static const Tolerance settleTolerance = Tolerance(
    distance: 0.001,
    velocity: 0.02,
  );

  static double rubberBand(
    double overshoot, {
    double extent = 72.0,
    double coefficient = 0.55,
  }) {
    if (overshoot <= 0 || extent <= 0) return 0;
    return (1 - 1 / (overshoot * coefficient / extent + 1)) * extent;
  }

  static double resolveVisualProgress({
    required double raw,
    required AnimationStatus status,
    required bool direct,
    required bool disableAnimations,
    double reverseStartRaw = 1.0,
    double reverseStartVisual = 1.0,
  }) {
    if (disableAnimations) {
      return raw > 0 ? 1.0 : 0.0;
    }
    if (direct) {
      return raw.clamp(0.0, 1.0);
    }
    return switch (status) {
      AnimationStatus.completed => 1.0,
      AnimationStatus.dismissed => 0.0,
      AnimationStatus.forward => enterCurve.transform(raw.clamp(0.0, 1.0)),
      AnimationStatus.reverse => () {
        if (reverseStartRaw <= precisionErrorTolerance) return 0.0;
        final u = ((reverseStartRaw - raw) / reverseStartRaw).clamp(0.0, 1.0);
        return reverseStartVisual * (1.0 - exitEase.transform(u));
      }(),
    };
  }

  static ({
    double halfHeight,
    double expandedHeight,
    double maxHeight,
    double maxWidth,
  })
  layoutMetrics({
    required Size viewport,
    required double topInset,
    required double bottomInset,
    required double keyboard,
    double initialHeightFactor = 0.54,
    double expandedHeightFactor = 0.86,
    double maxSheetWidth = 640.0,
  }) {
    final maxAllowed = math.max(
      180.0,
      viewport.height - topInset - 18.0 - keyboard,
    );
    final rawExpanded = (viewport.height * expandedHeightFactor)
        .clamp(math.min(240.0, maxAllowed), maxAllowed)
        .toDouble();
    final double rawHalf;
    if (keyboard > 60) {
      final idealAboveKeyboard = math.min(
        viewport.height * initialHeightFactor,
        math.max(248.0, (viewport.height - keyboard - topInset) * 0.62),
      );
      rawHalf = idealAboveKeyboard.clamp(
        math.min(220.0, maxAllowed),
        math.min(360.0, maxAllowed),
      );
    } else {
      final minHalf = math.min(320.0, maxAllowed);
      rawHalf = (viewport.height * initialHeightFactor + bottomInset * 0.25)
          .clamp(minHalf, maxAllowed);
    }
    final expanded = math.max(rawHalf, rawExpanded);
    final width = viewport.width >= maxSheetWidth
        ? maxSheetWidth
        : viewport.width;
    return (
      halfHeight: rawHalf,
      expandedHeight: expanded,
      maxHeight: maxAllowed,
      maxWidth: width,
    );
  }
}

class HalfSheetController {
  HalfSheetController._({
    required this.routeAnimation,
    required this.expandedListenable,
    required this.draggingListenable,
    required this.toggleExpand,
    required this.setExpanded,
    required this.dismiss,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onDragCancel,
  });

  final Animation<double> routeAnimation;
  final ValueListenable<bool> expandedListenable;
  final ValueListenable<bool> draggingListenable;

  bool get isExpanded => expandedListenable.value;

  final VoidCallback toggleExpand;
  final ValueChanged<bool> setExpanded;
  final void Function([Object? result]) dismiss;
  final VoidCallback onDragStart;
  final ValueChanged<double> onDragUpdate;
  final ValueChanged<double> onDragEnd;
  final VoidCallback onDragCancel;
}

class HalfSheetScope extends InheritedWidget {
  const HalfSheetScope({
    super.key,
    required this.controller,
    required super.child,
  });

  final HalfSheetController controller;

  static HalfSheetController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<HalfSheetScope>()?.controller;

  @override
  bool updateShouldNotify(HalfSheetScope oldWidget) =>
      !identical(controller, oldWidget.controller);
}

Future<T?> showFrostedHalfSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double initialHeightFactor = 0.56,
  double expandedHeightFactor = 0.88,
  double maxWidth = 640.0,
  bool barrierDismissible = true,
  bool useRootNavigator = true,
}) {
  final disableAnimations =
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
  return navigator.push<T>(
    FrostedHalfSheetRoute<T>(
      builder: builder,
      barrierColor: context.isM3
          ? context.colorScheme.m3Scrim
          : context.colorScheme.modalScrim,
      barrierLabel: UiLocalizations.of(context).close,
      barrierDismissible: barrierDismissible,
      initialHeightFactor: initialHeightFactor,
      expandedHeightFactor: expandedHeightFactor,
      maxWidth: maxWidth,
      disableAnimations: disableAnimations,
    ),
  );
}

class FrostedHalfSheetRoute<T> extends PopupRoute<T>
    with SheetCoverRouteMixin<T>, PredictiveBackMotion<T> {
  FrostedHalfSheetRoute({
    required this.builder,
    required this._barrierColor,
    required this.barrierLabel,
    this.barrierDismissible = true,
    this.initialHeightFactor = 0.56,
    this.expandedHeightFactor = 0.88,
    this.maxWidth = 640.0,
    this.disableAnimations = false,
  });

  final WidgetBuilder builder;
  final Color _barrierColor;
  final double initialHeightFactor;
  final double expandedHeightFactor;
  final double maxWidth;
  final bool disableAnimations;

  @override
  final bool barrierDismissible;

  @override
  final String barrierLabel;

  @override
  Color? get barrierColor => _barrierColor;

  @override
  Duration get transitionDuration =>
      disableAnimations ? Duration.zero : HalfSheetPhysics.enterDuration;

  @override
  Duration get reverseTransitionDuration =>
      disableAnimations ? Duration.zero : HalfSheetPhysics.exitDuration;

  bool _interactiveDrag = false;
  bool _physicsMotion = false;
  double? _pendingDismissVelocity;
  double _reverseStartRaw = 1.0;
  double _reverseStartVisual = 1.0;
  AnimationStatus _lastStatus = AnimationStatus.dismissed;

  bool get _useDirectProgress => _interactiveDrag || _physicsMotion;

  double visualProgress() {
    final anim = animation;
    if (anim == null) return 0.0;
    return HalfSheetPhysics.resolveVisualProgress(
      raw: anim.value,
      status: anim.status,
      direct: _useDirectProgress,
      disableAnimations: disableAnimations,
      reverseStartRaw: _reverseStartRaw,
      reverseStartVisual: _reverseStartVisual,
    );
  }

  void _handleStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.reverse && !_physicsMotion) {
      final raw = animation?.value ?? 1.0;
      _reverseStartRaw = raw;
      _reverseStartVisual = _lastStatus == AnimationStatus.forward
          ? HalfSheetPhysics.enterCurve.transform(raw.clamp(0.0, 1.0))
          : raw.clamp(0.0, 1.0);
    } else if (status == AnimationStatus.completed ||
        status == AnimationStatus.dismissed) {
      _interactiveDrag = false;
      _physicsMotion = false;
      _pendingDismissVelocity = null;
      _reverseStartRaw = 1.0;
      _reverseStartVisual = status == AnimationStatus.completed ? 1.0 : 0.0;
    }
    _lastStatus = status;
  }

  @override
  void install() {
    super.install();
    animation!.addStatusListener(_handleStatusChanged);
  }

  @override
  void dispose() {
    animation?.removeStatusListener(_handleStatusChanged);
    super.dispose();
  }

  void _setDragProgress(double value) {
    final ctrl = controller;
    if (ctrl == null) return;
    _interactiveDrag = true;
    _physicsMotion = false;
    ctrl.value = value.clamp(0.002, 1.0);
  }

  void _restoreFromDrag(double normalizedVelocity) {
    final ctrl = controller;
    if (ctrl == null) return;
    _interactiveDrag = false;
    if (disableAnimations || ctrl.value >= 1.0 - precisionErrorTolerance) {
      _physicsMotion = false;
      ctrl.value = 1.0;
      return;
    }
    _physicsMotion = true;
    final v = math.max(normalizedVelocity, 0.0);
    final sim = ArrivingSimulation(
      SpringSimulation(
        HalfSheetPhysics.velocitySpring,
        ctrl.value,
        1.0,
        v,
        tolerance: HalfSheetPhysics.settleTolerance,
        snapToEnd: true,
      ),
      end: 1.0,
    );
    ctrl.animateWith(sim);
  }

  void _dismissFromDrag(double normalizedDownVelocity) {
    final ctrl = controller;
    if (ctrl == null || !isCurrent) return;
    _interactiveDrag = false;
    if (disableAnimations) {
      navigator?.pop();
      return;
    }
    _physicsMotion = true;
    _pendingDismissVelocity = -math.max(normalizedDownVelocity.abs(), 1.4);
    navigator?.pop();
  }

  @override
  Simulation? createSimulation({required bool forward}) {
    if (disableAnimations) return null;
    if (!forward && _pendingDismissVelocity != null) {
      final velocity = _pendingDismissVelocity!;
      _pendingDismissVelocity = null;
      final from = controller!.value;
      if (from <= precisionErrorTolerance) return null;
      return ArrivingSimulation(
        SpringSimulation(
          HalfSheetPhysics.velocitySpring,
          from,
          0.0,
          velocity,
          tolerance: HalfSheetPhysics.settleTolerance,
          snapToEnd: true,
        ),
        end: 0.0,
      );
    }
    return null;
  }

  // 系统预测手势和页内拖拽走同一套物理：手势期间绕开非线性曲线 1:1 跟手，
  // 松手把真实速度交给弹簧，取消回弹、提交按速度收尾。
  @override
  bool get predictiveReduceMotion => disableAnimations;

  @override
  void predictiveStart(PredictiveBackSample sample) {
    _interactiveDrag = true;
    _physicsMotion = false;
    super.predictiveStart(sample);
  }

  @override
  void predictiveUpdate(PredictiveBackSample sample) {
    _interactiveDrag = true;
    super.predictiveUpdate(sample);
  }

  @override
  void predictiveCommit(PredictiveBackSample sample) {
    _interactiveDrag = false;
    if (isCurrent) {
      if (!disableAnimations) {
        _physicsMotion = true;
        _pendingDismissVelocity = -math.max(
          sample.velocity.abs() * 0.9 + 1.4,
          1.4,
        );
      }
      navigator?.pop();
    }
    navigator?.didStopUserGesture();
  }

  @override
  void predictiveCancel(PredictiveBackSample sample) {
    _interactiveDrag = false;
    _restoreFromDrag(sample.velocity.abs() * 0.9 + 1.8);
    navigator?.didStopUserGesture();
  }

  @override
  Widget buildModalBarrier() {
    final color = barrierColor;
    if (color == null || color.a == 0 || offstage) {
      return ModalBarrier(
        dismissible: barrierDismissible,
        semanticsLabel: barrierLabel,
        barrierSemanticsDismissible: semanticsDismissible,
      );
    }
    final anim = animation!;
    return AnimatedBuilder(
      animation: anim,
      builder: (context, _) {
        final progress = visualProgress().clamp(0.0, 1.0);
        final t = _useDirectProgress
            ? progress
            : HalfSheetPhysics.scrimCurve.transform(progress);
        return ModalBarrier(
          color: color.withValues(alpha: color.a * t),
          dismissible: barrierDismissible,
          semanticsLabel: barrierLabel,
          barrierSemanticsDismissible: semanticsDismissible,
        );
      },
    );
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return ElevatedSurfaceTheme(
      child: _FrostedHalfSheetHost<T>(route: this),
    );
  }
}

class _FrostedHalfSheetHost<T> extends StatefulWidget {
  const _FrostedHalfSheetHost({required this.route});

  final FrostedHalfSheetRoute<T> route;

  @override
  State<_FrostedHalfSheetHost<T>> createState() =>
      _FrostedHalfSheetHostState<T>();
}

class _FrostedHalfSheetHostState<T> extends State<_FrostedHalfSheetHost<T>>
    with SingleTickerProviderStateMixin {
  static const double _overshootSkirt = 64.0;
  static const double _dismissRatio = 0.28;
  static const double _dismissFlingVelocity = 650.0;
  static const double _expandFlingVelocity = 420.0;

  late final AnimationController _expandController =
      AnimationController.unbounded(vsync: this, value: 0.0);

  final ValueNotifier<bool> _expanded = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _dragging = ValueNotifier<bool>(false);
  final ValueNotifier<double> _overpull = ValueNotifier<double>(0.0);

  late final HalfSheetController _sheetController = HalfSheetController._(
    routeAnimation: widget.route.animation!,
    expandedListenable: _expanded,
    draggingListenable: _dragging,
    toggleExpand: _toggleExpand,
    setExpanded: _animateExpandTo,
    dismiss: _dismiss,
    onDragStart: _handleDragStart,
    onDragUpdate: _handleDragUpdate,
    onDragEnd: _handleDragEnd,
    onDragCancel: _handleDragCancel,
  );

  double _halfHeight = 420.0;
  double _expandedHeight = 680.0;

  double get _expandSpan => math.max(_expandedHeight - _halfHeight, 1.0);

  @override
  void dispose() {
    _expandController.dispose();
    _expanded.dispose();
    _dragging.dispose();
    _overpull.dispose();
    super.dispose();
  }

  void _dismiss([Object? result]) {
    if (!mounted) return;
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop(result);
  }

  void _toggleExpand() => _animateExpandTo(!_expanded.value);

  void _animateExpandTo(bool expand, {double velocity = 0.0}) {
    _expanded.value = expand;
    _overpull.value = 0.0;
    final target = expand ? 1.0 : 0.0;
    if (widget.route.disableAnimations) {
      _expandController.value = target;
      return;
    }
    final sim = SpringSimulation(
      HalfSheetPhysics.detentSpring,
      _expandController.value,
      target,
      velocity,
      tolerance: HalfSheetPhysics.settleTolerance,
    );
    _expandController.animateWith(sim);
  }

  void _handleDragStart() {
    _expandController.stop();
    _overpull.value = 0.0;
    _dragging.value = true;
  }

  void _handleDragUpdate(double dy) {
    final route = widget.route;
    if (route.animation!.status == AnimationStatus.reverse) return;
    final upDelta = -dy;
    final routeProgress = route.animation!.value;

    if (upDelta < 0) {
      var down = -upDelta;
      if (_overpull.value > 0) {
        final release = math.min(down, _overpull.value);
        _overpull.value -= release;
        down -= release;
      }
      if (down > 0 && _expandController.value > 0 && routeProgress >= 1.0) {
        final span = _expandSpan;
        final currentPx = _expandController.value * span;
        final shrink = math.min(down, currentPx);
        _expandController.value = (currentPx - shrink) / span;
        down -= shrink;
      }
      if (down > 0) {
        if (_expanded.value) _expanded.value = false;
        final denom = math.max(_halfHeight, 200.0);
        route._setDragProgress(routeProgress - down / denom);
      }
    } else if (upDelta > 0) {
      var up = upDelta;
      if (routeProgress < 1.0) {
        final denom = math.max(_halfHeight, 200.0);
        final restore = math.min(up, (1.0 - routeProgress) * denom);
        route._setDragProgress(routeProgress + restore / denom);
        up -= restore;
      }
      if (up > 0 && _expandedHeight > _halfHeight + 4.0) {
        final span = _expandSpan;
        final remaining = math.max(0.0, (1.0 - _expandController.value) * span);
        final grow = math.min(up, remaining);
        _expandController.value =
            (_expandController.value * span + grow) / span;
        up -= grow;
      }
      if (up > 0) {
        _overpull.value += up;
      }
    }
  }

  void _handleDragEnd(double velocityDy) {
    _dragging.value = false;
    final route = widget.route;
    final routeProgress = route.animation!.value;
    final hasTwoDetents = _expandedHeight > _halfHeight + 24.0;

    if (routeProgress < 1.0) {
      final denom = math.max(_halfHeight, 200.0);
      final draggedFraction = 1.0 - routeProgress;
      final shouldDismiss =
          velocityDy > _dismissFlingVelocity ||
          (draggedFraction > _dismissRatio && velocityDy > -250.0);
      if (shouldDismiss) {
        FocusManager.instance.primaryFocus?.unfocus();
        route._dismissFromDrag(velocityDy / denom);
      } else {
        route._restoreFromDrag(-velocityDy / denom);
        _expanded.value = false;
        _expandController.value = 0.0;
      }
      return;
    }

    final currentExpand = _expandController.value;
    if (velocityDy > _dismissFlingVelocity && currentExpand < 0.35) {
      FocusManager.instance.primaryFocus?.unfocus();
      route._dismissFromDrag(velocityDy / math.max(_halfHeight, 200.0));
      return;
    }

    if (!hasTwoDetents) {
      _animateExpandTo(false);
      return;
    }

    final span = _expandSpan;
    if (_overpull.value > 0) {
      final visualExtra = HalfSheetPhysics.rubberBand(_overpull.value);
      _overpull.value = 0.0;
      _expandController.value = 1.0 + visualExtra / span;
    }

    final upVelocity = -velocityDy;
    final targetExpand = upVelocity > _expandFlingVelocity
        ? true
        : upVelocity < -_expandFlingVelocity
        ? false
        : currentExpand >= 0.45;
    final normalizedVelocity = (upVelocity / span).clamp(-8.0, 8.0);
    _animateExpandTo(targetExpand, velocity: normalizedVelocity);
  }

  void _handleDragCancel() {
    _dragging.value = false;
    _overpull.value = 0.0;
    final route = widget.route;
    if (route.animation!.value < 1.0) {
      route._restoreFromDrag(0.0);
    } else {
      _animateExpandTo(_expanded.value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final route = widget.route;
    final scheme = context.colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final metrics = HalfSheetPhysics.layoutMetrics(
      viewport: mq.size,
      topInset: mq.padding.top,
      bottomInset: mq.padding.bottom,
      keyboard: mq.viewInsets.bottom,
      initialHeightFactor: route.initialHeightFactor,
      expandedHeightFactor: route.expandedHeightFactor,
      maxSheetWidth: route.maxWidth,
    );
    _halfHeight = metrics.halfHeight;
    _expandedHeight = metrics.expandedHeight;

    final isM3 = context.isM3;
    final sheetSurfaceColor = isM3
        ? scheme.surfaceContainerLow
        : (isDark
              ? SurfaceLevel.page.colorOf(scheme)
              : SurfaceLevel.card.colorOf(scheme));
    final borderColor = isM3
        ? const Color(0x00000000)
        : scheme.outlineVariant.withValues(alpha: isDark ? 0.36 : 0.28);
    final shadowColor = Color.fromARGB(isDark ? 92 : 34, 0, 0, 0);

    final sheetChild = RepaintBoundary(
      child: MediaQuery.removeViewInsets(
        context: context,
        removeBottom: true,
        child: PredictiveBackHost(
          child: HalfSheetScope(
            controller: _sheetController,
            child: SurfaceScope(
              level: SurfaceLevel.page,
              child: Builder(builder: route.builder),
            ),
          ),
        ),
      ),
    );

    final mergedMotion = Listenable.merge([
      route.animation!,
      _expandController,
      _overpull,
    ]);

    return Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      child: Padding(
        padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
        child: ClipRect(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: AnimatedBuilder(
              animation: mergedMotion,
              child: sheetChild,
              builder: (context, child) {
                final visualP = route.visualProgress();
                final clampedP = visualP.clamp(0.0, 1.0);
                final expandT = _expandController.value;
                final expandClamped = expandT.clamp(0.0, 1.0);

                final extraRubber = HalfSheetPhysics.rubberBand(
                  _overpull.value,
                );
                final targetHeight =
                    _halfHeight +
                    expandT * (_expandedHeight - _halfHeight) +
                    extraRubber;
                final sheetHeight = targetHeight
                    .clamp(
                      math.min(180.0, metrics.maxHeight),
                      metrics.maxHeight + 56.0,
                    )
                    .toDouble();

                final dy = (1.0 - visualP) * sheetHeight;
                final scaleT = route._useDirectProgress
                    ? clampedP
                    : HalfSheetPhysics.scaleCurve.transform(clampedP);
                final scale = lerpDouble(0.955, 1.0, scaleT)!;

                final restCorner = lerpDouble(
                  context.corner(AppCorner.xxl),
                  context.corner(AppCorner.xl),
                  expandClamped,
                )!;
                final topCorner = lerpDouble(
                  context.corner(18),
                  restCorner,
                  clampedP,
                )!;
                final contentOpacity = route.disableAnimations
                    ? (clampedP > 0 ? 1.0 : 0.0)
                    : (clampedP / 0.45).clamp(0.0, 1.0);

                final shape = isM3
                    ? RoundedRectangleBorder(
                        borderRadius: BorderRadius.vertical(
                          top: Radius.circular(
                            lerpDouble(
                              context.corner(20),
                              context.corner(M3Corner.xl),
                              clampedP,
                            )!,
                          ),
                        ),
                      )
                    : RoundedSuperellipseBorder(
                        borderRadius: BorderRadius.vertical(
                          top: Radius.circular(topCorner),
                        ),
                        side: BorderSide(color: borderColor, width: 0.6),
                      );

                return ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: metrics.maxWidth),
                  child: SizedBox(
                    width: double.infinity,
                    height: sheetHeight,
                    child: Transform(
                      alignment: Alignment.bottomCenter,
                      transform: Matrix4.identity()
                        ..translateByDouble(0.0, dy, 0.0, 1.0)
                        ..scaleByDouble(scale, scale, 1.0, 1.0),
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: -_overshootSkirt,
                            height: _overshootSkirt + 4,
                            child: ColoredBox(color: sheetSurfaceColor),
                          ),
                          Positioned.fill(
                            child: DecoratedBox(
                              key: const ValueKey('hobo-half-sheet-card'),
                              decoration: ShapeDecoration(
                                color: sheetSurfaceColor,
                                shape: shape,
                                shadows: [
                                  BoxShadow(
                                    color: shadowColor,
                                    blurRadius: 28,
                                    offset: const Offset(0, -4),
                                  ),
                                ],
                              ),
                              child: ClipPath(
                                clipper: ShapeBorderClipper(shape: shape),
                                child: Listener(
                                  behavior: HitTestBehavior.opaque,
                                  child: Opacity(
                                    opacity: contentOpacity,
                                    child: child,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class FrostedHalfSheetHandle extends StatelessWidget {
  const FrostedHalfSheetHandle({super.key});

  @override
  Widget build(BuildContext context) {
    final sheet = HalfSheetScope.maybeOf(context);
    final scheme = context.colorScheme;
    final disableAnimations = context.disableAnimations;

    final isM3 = context.isM3;
    Widget buildPill(bool dragging) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 6),
          child: AnimatedContainer(
            duration: disableAnimations
                ? Duration.zero
                : const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            width: isM3 ? (dragging ? 44 : 32) : (dragging ? 46 : 36),
            height: 4,
            decoration: ShapeDecoration(
              color: scheme.onSurfaceVariant.withValues(
                alpha: isM3 ? (dragging ? 0.65 : 0.40) : (dragging ? 0.58 : 0.32),
              ),
              shape: AppShape.full,
            ),
          ),
        ),
      );
    }

    if (sheet == null) return buildPill(false);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: (_) => sheet.onDragStart(),
      onVerticalDragUpdate: (d) => sheet.onDragUpdate(d.delta.dy),
      onVerticalDragEnd: (d) => sheet.onDragEnd(d.primaryVelocity ?? 0.0),
      onVerticalDragCancel: sheet.onDragCancel,
      onDoubleTap: sheet.toggleExpand,
      child: ValueListenableBuilder<bool>(
        valueListenable: sheet.draggingListenable,
        builder: (_, dragging, _) => buildPill(dragging),
      ),
    );
  }
}

class FrostedHalfSheetDragArea extends StatelessWidget {
  const FrostedHalfSheetDragArea({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final sheet = HalfSheetScope.maybeOf(context);
    if (sheet == null) return child;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragStart: (_) => sheet.onDragStart(),
      onVerticalDragUpdate: (d) => sheet.onDragUpdate(d.delta.dy),
      onVerticalDragEnd: (d) => sheet.onDragEnd(d.primaryVelocity ?? 0.0),
      onVerticalDragCancel: sheet.onDragCancel,
      child: child,
    );
  }
}
