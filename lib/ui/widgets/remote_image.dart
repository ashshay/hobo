import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../data/image_disk_cache.dart';
import '../../data/models.dart';
import '../../data/network_type.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import 'status_style_scope.dart';

/// 微博的图片。附件域名（`attachment.api.weibo.com`）不带 cookie 直接 403，
/// 所以给微博域名挂上当前会话的 cookie 与 UA；同时支持移动网络省流与无图点击加载。
class RemoteImage extends StatefulWidget {
  const RemoteImage({
    super.key,
    required this.url,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.radius = 0,
    this.placeholderColor,
    this.filterQuality = FilterQuality.low,
    this.maxCacheWidth = 1080,
    this.allowDataSaver = true,
  });

  final String url;
  final double? width;
  final double? height;
  final BoxFit fit;
  final double radius;
  final Color? placeholderColor;
  final FilterQuality filterQuality;

  /// 解码宽度上限（物理像素）；超长图可传更小的值防止单张纹理打爆内存缓存。
  final int maxCacheWidth;

  /// 是否允许应用省流 / 无图模式（看图页等显式点开的场景传 `false`）。
  final bool allowDataSaver;

  @override
  State<RemoteImage> createState() => _RemoteImageState();
}

class _RemoteImageState extends State<RemoteImage> {
  bool _manualLoaded = false;
  bool _loaded = false;
  bool _deferred = false;
  bool _recheckPostFrameQueued = false;
  ScrollPosition? _deferredPosition;

  Map<String, String>? _headers(BuildContext context, String targetUrl) {
    if (!targetUrl.contains('weibo.com') && !targetUrl.contains('WEIBO.COM')) {
      return null;
    }
    final uri = Uri.tryParse(targetUrl);
    final host = uri?.host.toLowerCase() ?? '';
    if (host.isEmpty) return null;
    if (!(host == 'weibo.com' || host.endsWith('.weibo.com'))) return null;
    final cookie = context.read<Repo>().cookie();
    if (cookie == null || cookie.isEmpty) return null;
    return {'Cookie': cookie, 'User-Agent': 'Mozilla/5.0'};
  }

  void _attachDeferredListener(BuildContext context) {
    final pos = Scrollable.maybeOf(context)?.position;
    if (pos == null) {
      if (_recheckPostFrameQueued) return;
      _recheckPostFrameQueued = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _recheckPostFrameQueued = false;
        if (mounted && _deferred) setState(() => _deferred = false);
      });
      return;
    }
    if (identical(_deferredPosition, pos)) return;
    _clearDeferredListener();
    _deferredPosition = pos;
    pos.addListener(_onScrollRecheck);
    pos.isScrollingNotifier.addListener(_onScrollRecheck);
  }

  void _clearDeferredListener() {
    final pos = _deferredPosition;
    if (pos == null) return;
    _deferredPosition = null;
    pos.removeListener(_onScrollRecheck);
    pos.isScrollingNotifier.removeListener(_onScrollRecheck);
  }

  void _onScrollRecheck() {
    if (!mounted) {
      _clearDeferredListener();
      return;
    }
    if (!Scrollable.recommendDeferredLoadingForContext(context)) {
      _clearDeferredListener();
      if (!_deferred) return;
      final phase = WidgetsBinding.instance.schedulerPhase;
      if (phase == SchedulerPhase.persistentCallbacks ||
          phase == SchedulerPhase.midFrameMicrotasks) {
        if (_recheckPostFrameQueued) return;
        _recheckPostFrameQueued = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _recheckPostFrameQueued = false;
          if (mounted && _deferred) setState(() => _deferred = false);
        });
      } else {
        setState(() => _deferred = false);
      }
    }
  }

  @override
  void didUpdateWidget(covariant RemoteImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _manualLoaded = false;
      _loaded = false;
      _deferred = false;
      _clearDeferredListener();
    }
  }

  @override
  void dispose() {
    _clearDeferredListener();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final placeholder = widget.placeholderColor ??
        context.surfaceLevel.next.colorOf(context.colorScheme);
    final width = widget.width;
    final height = widget.height;
    final radius = widget.radius;

    var mode = DataSaverMode.off;
    var hideImages = false;
    if (widget.allowDataSaver) {
      final scoped = StatusStyleScope.maybeOf(context);
      if (scoped != null) {
        mode = scoped.dataSaverMode;
        hideImages = scoped.dataSaverHideImages;
      } else {
        try {
          final pair = context.select<Settings, (DataSaverMode, bool)>(
            (s) => (s.dataSaverMode, s.dataSaverHideImages),
          );
          mode = pair.$1;
          hideImages = pair.$2;
        } on Object {
          mode = DataSaverMode.off;
          hideImages = false;
        }
      }
    }

    Widget wrapRadius(Widget child) {
      if (radius <= 0) return child;
      if (width != null &&
          height != null &&
          width == height &&
          radius >= width / 2) {
        return ClipOval(child: child);
      }
      return ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: child,
      );
    }

    if (widget.url.isEmpty) {
      return wrapRadius(_placeholder(placeholder));
    }

    if (widget.allowDataSaver && mode != DataSaverMode.off && !_manualLoaded) {
      return ValueListenableBuilder<bool>(
        valueListenable: NetworkType.isCellular,
        builder: (context, isCellular, _) {
          final saving = shouldApplyDataSaver(
            mode: mode,
            isCellular: isCellular,
          );
          final isGif = isGifImageUrl(widget.url);
          if (saving && (hideImages || isGif)) {
            return wrapRadius(
              _dataSaverPlaceholder(
                context,
                placeholder,
                label: isGif ? 'GIF · 点按加载' : '点按加载',
              ),
            );
          }
          final effectiveUrl = pickDataSaverUrl(widget.url, active: saving);
          final maxW = saving
              ? widget.maxCacheWidth.clamp(120, 480)
              : widget.maxCacheWidth;
          return wrapRadius(
            _buildImage(context, effectiveUrl, placeholder, maxW),
          );
        },
      );
    }

    return wrapRadius(
      _buildImage(context, widget.url, placeholder, widget.maxCacheWidth),
    );
  }

  Widget _dataSaverPlaceholder(
    BuildContext context,
    Color placeholder, {
    required String label,
  }) {
    final compact = (widget.width != null && widget.width! < 72) ||
        (widget.height != null && widget.height! < 72);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _manualLoaded = true),
      child: _placeholder(
        placeholder,
        child: Center(
          child: compact
              ? GlyphIcon(
                  Glyphs.eyeOff,
                  size: ((widget.width ?? 32) * 0.42).clamp(12.0, 18.0),
                  color: context.colorScheme.onSurfaceVariant,
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    GlyphIcon(
                      Glyphs.eyeOff,
                      size: 18,
                      color: context.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.caption2.of(context).copyWith(
                        color: context.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _buildImage(
    BuildContext context,
    String targetUrl,
    Color placeholder,
    int maxCacheWidth,
  ) {
    // 快速甩滑（fling）期间暂缓新建图片解码与网络请求，等滑动减速后再加载，
    // 避免一瞬间把几十张擦肩而过的图片塞进解码队列造成掉帧。
    if (!_loaded && Scrollable.recommendDeferredLoadingForContext(context)) {
      _deferred = true;
      _attachDeferredListener(context);
      return _placeholder(placeholder);
    }
    _deferred = false;
    _loaded = true;
    _clearDeferredListener();

    final width = widget.width;
    final height = widget.height;
    // 按实际显示尺寸解码：微博原图动辄几千像素，列表里全尺寸解码会把
    // 模拟器/低端机的显存吃光。只在调用方给了明确宽度时下采样。
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cacheWidth = width == null || !width.isFinite
        ? null
        : (width * dpr).round().clamp(64, maxCacheWidth);
    // GIF 动图跳过 ResizeImage 下采样，避免部分解码路径丢掉后续动画帧变成静图。
    final baseProvider = HoboNetworkImage(
      targetUrl,
      headers: _headers(context, targetUrl),
    );
    final ImageProvider provider = isGifImageUrl(targetUrl)
        ? baseProvider
        : ResizeImage.resizeIfNeeded(cacheWidth, null, baseProvider);
    return Image(
      image: provider,
      width: width,
      height: height,
      fit: widget.fit,
      filterQuality: widget.filterQuality,
      gaplessPlayback: true,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (wasSynchronouslyLoaded || frame != null) return child;
        return _placeholder(placeholder);
      },
      errorBuilder: (context, error, stack) => _placeholder(
        placeholder,
        child: Center(
          child: GlyphIcon(
            // 头像只有几十像素，图标跟着缩，别顶满整块。
            Glyphs.eyeOff,
            size: (width == null ? 20.0 : width * 0.5).clamp(12.0, 20.0),
            color: context.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }

  /// 占位与失败态也要占住同样的地方。
  ///
  /// 只铺底色的 `ColoredBox` 在松约束下会缩成 0×0，图片解码完那一帧又变成目标尺寸：
  /// 评论区、私信里的头像就是这么「抽搐」一下的。给了宽高就按宽高撑住。
  Widget _placeholder(Color color, {Widget? child}) {
    final box = ColoredBox(color: color, child: child);
    if (widget.width == null && widget.height == null) return box;
    return SizedBox(width: widget.width, height: widget.height, child: box);
  }
}

/// 圆形头像，带一个同色占位。
class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.url, this.size = 40, this.onTap});

  final String url;
  final double size;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final image = RemoteImage(
      url: url,
      width: size,
      height: size,
      radius: size / 2,
      allowDataSaver: false,
      placeholderColor: context.colorScheme.surfaceContainerHighest,
    );
    if (onTap == null) return image;
    return GestureDetector(onTap: onTap, child: image);
  }
}

/// 带边框的「V」认证标，和微博网页端一样挂在昵称后面。
class VerifiedBadge extends StatelessWidget {
  const VerifiedBadge({super.key, this.size = 14});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: ShapeDecoration(
        color: context.colorScheme.primary,
        shape: AppShape.full,
      ),
      child: Text(
        'V',
        style: TextStyle(
          fontSize: size * 0.62,
          height: 1,
          fontWeight: FontWeight.w700,
          color: context.colorScheme.onPrimary,
        ),
      ),
    );
  }
}

/// 会员角标：VIP / SVIP。
class MemberBadge extends StatelessWidget {
  const MemberBadge({super.key, required this.svip});

  final bool svip;

  @override
  Widget build(BuildContext context) {
    final color = svip ? const Color(0xFFE8B339) : const Color(0xFFE38C2D);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: ShapeDecoration(color: color, shape: AppShape.full),
      child: Text(
        svip ? 'SVIP' : 'VIP',
        style: TextStyle(
          fontSize: 9,
          height: 1.2,
          fontWeight: FontWeight.w700,
          color: Color(0xFF3B2400),
        ),
      ),
    );
  }
}

/// 铁粉 / 金粉 / 钻粉头衔标识：原生胶囊绘制，深浅主题自适应、无网络图闪烁。
class FanBadgeChip extends StatelessWidget {
  const FanBadgeChip({
    super.key,
    required this.badge,
    this.compact = false,
  });

  final FanBadge badge;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final dark = context.colorScheme.brightness == Brightness.dark;
    final (bg, border, fg) = switch (badge.tier) {
      FanTier.iron => dark
          ? (
              const Color(0xFF3B1E16),
              const Color(0x55FF8763),
              const Color(0xFFFF9A7B),
            )
          : (
              const Color(0xFFFFEDE6),
              const Color(0x40DF532C),
              const Color(0xFFC93D19),
            ),
      FanTier.gold => dark
          ? (
              const Color(0xFF362809),
              const Color(0x55F2C14E),
              const Color(0xFFF6CB62),
            )
          : (
              const Color(0xFFFFF4D6),
              const Color(0x47D99B16),
              const Color(0xFFA26800),
            ),
      FanTier.diamond => dark
          ? (
              const Color(0xFF142544),
              const Color(0x5575AAFF),
              const Color(0xFF8CB9FF),
            )
          : (
              const Color(0xFFE8F1FF),
              const Color(0x403E7BFA),
              const Color(0xFF2155C4),
            ),
    };
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 4 : 5,
        vertical: 1,
      ),
      decoration: ShapeDecoration(
        color: bg,
        shape: AppShape.xs.copyWith(
          side: BorderSide(color: border, width: 0.7),
        ),
      ),
      child: Text(
        badge.label,
        maxLines: 1,
        style: TextStyle(
          fontSize: compact ? 8.5 : 9.5,
          height: 1.15,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }
}
