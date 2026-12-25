import 'package:flutter/widgets.dart';

/// 视频进度条：一条整宽的轨道 + 白色圆点，整个高度都是命中区。
///
/// 这里有一条不能省的规矩：**必须自己声明横向拖动**。
/// 视频页走的是 prism 的 `CardPageRoute`，整页外面套着 `DragBackRouteMixin`
/// 的横向拖拽识别器（跟手返回）。进度条原来只有 `onTapDown`，
/// 手指一横向移动就没有任何成员接管，竞技场里只剩跟手返回 ——
/// 于是「拖进度条」变成「把整页往右拖」，点一下也几乎点不中（旧的高度只有 4dp）。
///
/// 声明 `onHorizontalDrag*` 之后，进度条在命中测试里比整页那层更深、
/// 更早进竞技场，横向拖动归它、页面不动；命中区抬到 32dp，点哪跳哪。
class VideoSeekBar extends StatefulWidget {
  const VideoSeekBar({
    super.key,
    required this.position,
    required this.duration,
    required this.onSeek,
    required this.onScrubChanged,
    this.trackHeight = 4,
    this.height = 32,
  });

  /// 控制器当前进度（没在拖动时按它画）。
  final Duration position;

  /// 总时长；为 0 时（还没拿到时长）不响应手势。
  final Duration duration;

  /// 按下 / 拖动中持续回调目标位置。
  final ValueChanged<Duration> onSeek;

  /// 开始拖动（true）与松手 / 取消（false），外层据此暂停控件自动隐藏。
  final ValueChanged<bool> onScrubChanged;

  final double trackHeight;
  final double height;

  @override
  State<VideoSeekBar> createState() => _VideoSeekBarState();
}

class _VideoSeekBarState extends State<VideoSeekBar> {
  /// 按住 / 拖动中的比例；非空时以它为准，不被控制器的滞后进度拉回去。
  double? _scrubRatio;

  double _ratioAt(double dx, double width) {
    if (width <= 0) return 0;
    return (dx / width).clamp(0.0, 1.0).toDouble();
  }

  Duration _target(double ratio) {
    final total = widget.duration.inMilliseconds;
    return Duration(milliseconds: (total * ratio).round());
  }

  void _start(double dx, double width) {
    if (widget.duration <= Duration.zero) return;
    final ratio = _ratioAt(dx, width);
    setState(() => _scrubRatio = ratio);
    widget.onScrubChanged(true);
  }

  void _update(double dx, double width) {
    if (_scrubRatio == null) return;
    final ratio = _ratioAt(dx, width);
    setState(() => _scrubRatio = ratio);
  }

  void _end() {
    if (_scrubRatio == null) return;
    final target = _target(_scrubRatio!);
    if (mounted) setState(() => _scrubRatio = null);
    widget.onScrubChanged(false);
    // 拖动过程中只改预览位置，松手才真正 seek 一次。以前每一帧都发 seekTo，
    // 快速拖动会把 ExoPlayer 连续打进缓冲，松手后画面很久不动（点击只 seek
    // 一次所以没事）。一次手势只提交一次，和点击的路径一致。
    widget.onSeek(target);
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.duration.inMilliseconds;
    final ratio = _scrubRatio ??
        (total <= 0
            ? 0.0
            : (widget.position.inMilliseconds / total)
                .clamp(0.0, 1.0)
                .toDouble());
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final track = widget.trackHeight;
        final trackTop = (widget.height - track) / 2;
        final thumb = _scrubRatio == null ? 10.0 : 14.0;
        final fill = (width * ratio).clamp(0.0, width).toDouble();
        final thumbLeft =
            (fill - thumb / 2).clamp(0.0, (width - thumb).clamp(0.0, width)).toDouble();
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          // 横向拖动归自己，别让整页的跟手返回抢走。
          onHorizontalDragStart: (d) => _start(d.localPosition.dx, width),
          onHorizontalDragUpdate: (d) => _update(d.localPosition.dx, width),
          onHorizontalDragEnd: (_) => _end(),
          onHorizontalDragCancel: _end,
          // 轻点：按下就跳，抬起收尾，不必先移动过拖动阈值。
          onTapDown: (d) => _start(d.localPosition.dx, width),
          onTapUp: (_) => _end(),
          child: SizedBox(
            height: widget.height,
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  top: trackTop,
                  height: track,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0x4DFFFFFF),
                      borderRadius: BorderRadius.circular(track / 2),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  top: trackTop,
                  height: track,
                  width: fill,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFFFFF),
                      borderRadius: BorderRadius.circular(track / 2),
                    ),
                  ),
                ),
                Positioned(
                  left: thumbLeft,
                  top: (widget.height - thumb) / 2,
                  width: thumb,
                  height: thumb,
                  child: const DecoratedBox(
                    decoration: BoxDecoration(
                      color: Color(0xFFFFFFFF),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
