import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../../data/api.dart';
import '../../data/media_saver.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../../data/video_device_control.dart';
import '../../platform_support.dart';
import '../routes.dart';
import '../system_ui.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';
import '../widgets/mini_video_player.dart';
import '../widgets/video_seek_bar.dart';

/// 长按倍速的目标倍率：常规档按住加速到 2.0x，已设为 2.0x 时进一步加速到 3.0x。
double longPressBoostRate(VideoSpeed base) => base.rate < 2.0 ? 2.0 : 3.0;

/// 视频下载进度节流：同一整数百分比不重复刷新，且最多约每 120ms 更新一次。
/// 低端机上下载分片回调很密，直接每片 setState 会拖垮 UI 线程。
class VideoDownloadProgressThrottle {
  int _lastPercent = -1;
  int _lastAtMs = -1000000;

  bool shouldEmit(int received, int total, int nowMs) {
    if (total <= 0) return false;
    final percent = (received * 100 ~/ total).clamp(0, 100);
    if (percent == _lastPercent) return false;
    if (percent < 100 && nowMs - _lastAtMs < 120) return false;
    _lastPercent = percent;
    _lastAtMs = nowMs;
    return true;
  }
}

/// 格式化播放倍速文案（例如 `2.0x`、`3.0x`）。
String formatPlaybackRate(double rate) {
  if ((rate - rate.roundToDouble()).abs() < 0.01) {
    return '${rate.toStringAsFixed(1)}x';
  }
  return '${rate}x';
}

/// 判断地址是否像是可直接交给原生播放器解码的视频流。
/// 微博视频页（`video.weibo.com/show?fid=...`）和第三方视频网页返回 false，
/// 由播放页引导到内置网页打开。
bool isDirectVideoMediaUrl(String url) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) return false;
  final lower = trimmed.toLowerCase();
  final path = lower.split('?').first.split('#').first;
  if (path.endsWith('.mp4') ||
      path.endsWith('.m4v') ||
      path.endsWith('.mov') ||
      path.endsWith('.m3u8') ||
      path.endsWith('.webm')) {
    return true;
  }
  const nonVideo = [
    '.jpg',
    '.jpeg',
    '.png',
    '.gif',
    '.webp',
    '.srt',
    '.vtt',
    '.ass',
  ];
  if (nonVideo.any(path.endsWith)) return false;
  final uri = Uri.tryParse(trimmed);
  final host = uri?.host.toLowerCase() ?? '';
  if ((host.endsWith('.weibocdn.com') || host.endsWith('.sinaimg.cn')) &&
      (lower.contains('kid=unistore,video') ||
          lower.contains('label=mp4_') ||
          lower.contains('label=hevc_') ||
          lower.contains('label=flv_'))) {
    return true;
  }
  return false;
}

/// 在真正拉起 ExoPlayer 之前判断是否应当先回源刷新新鲜签名地址：
/// 信息流续看快照 / 收藏 / 历史里的视频链接往往带已过期的 `Expires`，
/// 先直接刷新能省掉 10~25 秒逐个档位 403 重试的黑屏缓冲。
bool shouldRefreshVideoBeforePlayback(
  VideoInfo video,
  VideoQuality? selected, {
  DateTime? now,
}) {
  if (video.statusId.trim().isEmpty) return false;
  final primary = normalizeMediaUrl(selected?.url ?? video.url);
  if (primary.isEmpty || !isDirectVideoMediaUrl(primary)) return true;
  if (isMediaUrlExpired(primary, now: now)) return true;
  return false;
}

/// 关注流 / 移动端接口只给 `stream_url_hd` / `stream_url` 两档；
/// 桌面端详情同一视频的 `playback_list` 才带完整分辨率、文件大小与更多档位。
/// 打开这种只有两档的视频时，回源一次桌面详情补齐清晰度菜单。
bool needsVideoQualityEnrichment(VideoInfo video) =>
    video.statusId.trim().isNotEmpty && video.qualities.length <= 2;

/// 视频是否已经播到结尾。播完后 `isCompleted` 为 true；个别平台组合下
/// position 已经到 duration 但标志没置上，也按终点处理。
bool videoPlaybackAtEnd(VideoPlayerValue value) =>
    value.isCompleted ||
    (value.duration > Duration.zero && value.position >= value.duration);

/// 回源拿到新鲜清晰度列表后，尽量对齐用户刚才选中（或偏好）的那一档清晰度。
VideoQuality? matchQualityAfterRefresh(
  VideoInfo fresh,
  VideoQuality? preferred,
) {
  if (preferred == null || fresh.qualities.isEmpty) return fresh.current;
  // 移动端只给「标清 / 高清」这种不带分辨率的标签，桌面端则是
  // 「标清 480p / 高清 720p」；标签对不上时先按 URL 的文件名认回同一档，
  // 不然会退回 fresh.current（最高档），界面显示与实际播放的清晰度不符。
  final preferredPath = Uri.tryParse(
    normalizeMediaUrl(preferred.url),
  )?.pathSegments.lastOrNull;
  if (preferredPath != null && preferredPath.isNotEmpty) {
    for (final q in fresh.qualities) {
      final path = Uri.tryParse(normalizeMediaUrl(q.url))?.pathSegments.lastOrNull;
      if (path == preferredPath) return q;
    }
  }
  final targetLabel = preferred.label.trim();
  if (targetLabel.isNotEmpty) {
    for (final q in fresh.qualities) {
      if (q.label.trim() == targetLabel) return q;
    }
  }
  if (preferred.height > 0) {
    for (final q in fresh.qualities) {
      if (q.height == preferred.height) return q;
    }
  }
  return fresh.current;
}

/// 单次播放器初始化尝试：包含目标地址、请求头与命中的清晰度档位。
class VideoPlaybackAttempt {
  const VideoPlaybackAttempt({
    required this.url,
    required this.referer,
    required this.userAgent,
    this.quality,
  });

  final String url;
  final String referer;
  final String userAgent;
  final VideoQuality? quality;
}

/// 为一次视频加载规划尝试顺序：
/// - 始终先把微博系明文 `http://` 归一化为 `https://`（兼容旧收藏/历史里留存的地址）；
/// - 针对当前档位依次尝试 `m.weibo.cn` 与 `weibo.com` Referer；
/// - 首次加载（[allowFallback] = true）时，把其余未过期清晰度档位也排进候选，
///   任一单档 403 / 签名过期 / 编码不支持时自动回退到可播档位。
List<VideoPlaybackAttempt> buildVideoPlaybackAttempts(
  VideoInfo video,
  VideoQuality? selected, {
  required bool allowFallback,
  DateTime? now,
}) {
  final out = <VideoPlaybackAttempt>[];
  final seen = <String>{};

  void addPair(
    String rawUrl,
    VideoQuality? quality, {
    bool withDesktop = false,
  }) {
    final normalized = normalizeMediaUrl(rawUrl);
    if (!isDirectVideoMediaUrl(normalized)) return;
    final candidates = <String>[
      if (normalized.toLowerCase().startsWith('http://'))
        'https://${normalized.substring(7)}',
      normalized,
    ];
    for (final url in candidates) {
      if (seen.add('$url|m')) {
        out.add(
          VideoPlaybackAttempt(
            url: url,
            referer: 'https://m.weibo.cn/',
            userAgent: Api.webUa,
            quality: quality,
          ),
        );
      }
      if (withDesktop && seen.add('$url|w')) {
        out.add(
          VideoPlaybackAttempt(
            url: url,
            referer: 'https://weibo.com/',
            userAgent: Api.desktopUa,
            quality: quality,
          ),
        );
      }
    }
  }

  final primaryUrl = selected?.url ?? video.url;
  addPair(primaryUrl, selected, withDesktop: true);

  if (!allowFallback) return out;

  final freshQualities = <VideoQuality>[];
  final expiredQualities = <VideoQuality>[];
  for (final quality in video.qualities) {
    if (isMediaUrlExpired(quality.url, now: now)) {
      expiredQualities.add(quality);
    } else {
      freshQualities.add(quality);
    }
  }
  for (final quality in [...freshQualities, ...expiredQualities]) {
    addPair(quality.url, quality);
  }
  if (video.url.isNotEmpty) {
    addPair(video.url, video.current);
  }
  return out;
}

/// 视频播放。微博 CDN 只认带 Referer 的请求，所以给播放器带上请求头；
/// 如果拿到的不是直链（视频页 / 第三方站点），退回内置浏览器。
///
/// [videos] 是整条微博的视频序列：多视频微博（`mix_media_info` / 多视频）点任意一格
/// 进来都在这里，可以按序号切、播完自动接下一段。
///
/// 两条硬规矩（都是实测踩出来的）：
///
/// 1. 横屏视频要能全屏：进全屏时把系统方向锁到横屏、隐藏状态栏与导航条，
///    只留一层浮在画面上的控件；返回键先退全屏，再按才离开本页。
/// 2. 进度条必须自己声明横向拖动。本页是 prism 的 `CardPageRoute`，整页外面挂着
///    `DragBackRouteMixin` 的横向拖拽识别器；进度条原来只有 `onTapDown`，
///    手指一横向移动就没有任何成员接管，竞技场里只剩跟手返回，
///    于是「拖进度条」变成「把整页往右拖」。声明了横向拖动之后，
///    进度条在命中测试里更深、先进竞技场，拖动归它、页面不动。
class VideoPage extends StatefulWidget {
  const VideoPage({super.key, required this.videos, this.initialIndex = 0});

  final List<VideoInfo> videos;
  final int initialIndex;

  @override
  State<VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<VideoPage> with WidgetsBindingObserver {
  VideoPlayerController? _controller;
  bool _loading = true;
  String? _error;

  /// 整条微博的视频序列与当前第几个。空列表兜一条空视频，后面的错误分支照旧提示。
  late final List<VideoInfo> _videos = widget.videos.isEmpty
      ? const [VideoInfo(title: '', cover: '', url: '')]
      : List<VideoInfo>.from(widget.videos);
  late int _index = widget.initialIndex.clamp(0, _videos.length - 1);
  VideoInfo get _video => _videos[_index];

  /// 播完自动接下一段时防止重入。
  bool _advancing = false;

  /// 播完后点重播会新建控制器，避免重复点击叠出多个初始化。
  bool _replaying = false;
  late VideoQuality? _quality = _video.current;
  late VideoSpeed _speed = VideoSpeed.normal;

  /// 记录当前正在播放的有效直链与请求头，下载时直接复用并避开过期的快照地址。
  String? _activeUrl;
  String? _activeQualityUrl;
  String _activeReferer = 'https://m.weibo.cn/';
  String _activeUserAgent = Api.webUa;
  bool _activeUseCookie = true;

  /// 防止连续切条/切清晰度时旧的异步初始化结果覆盖新状态。
  int _initEpoch = 0;

  /// 已经为第几个视频回源补过清晰度，避免每次切档 / 重建都重复请求。
  final Set<int> _qualityEnrichTried = {};

  /// 长按临时倍速；松手或取消时清零并恢复到 [_speed]。
  double? _boostRate;
  bool _saving = false;
  double _saveProgress = 0;

  /// 全屏中：方向锁横屏、系统栏隐藏、顶栏与底栏都浮在画面上。
  bool _fullscreen = false;

  /// 全屏防误触锁定、单视频循环、应用内小窗移交与画中画状态。
  bool _locked = false;
  bool _looping = false;
  bool _supportsPip = false;
  bool _inPip = false;
  bool _handedOffToMini = false;
  VideoAspectMode _aspectMode = VideoAspectMode.fit;

  /// 横滑定位进度手势状态。
  bool _seekDragging = false;
  Duration _seekStartPosition = Duration.zero;
  double _seekDeltaX = 0;
  Duration _seekTarget = Duration.zero;

  /// 全屏时控件静止几秒自动淡出，点一下画面再叫回来。
  bool _controlsVisible = true;
  Timer? _hideTimer;

  /// 播放期屏幕常亮与亮度/音量状态（仅 Android 启用原生通道）。
  bool _isForeground = true;
  bool _keepScreenOn = false;
  bool _brightnessModified = false;
  double _brightness = 0.5;
  double _volume = 0.5;
  double _lastNonZeroVolume = 0.5;
  double _lastSentBrightness = -1;
  double _lastSentVolume = -1;
  bool _adjustPanelOpen = false;

  /// 竖滑手势与实时 HUD 提示条。
  VideoAdjustKind? _gestureKind;
  double _gestureStartValue = 0.5;
  double _gestureDeltaY = 0;
  double _gestureTrackHeight = 220;
  int _volumeSyncToken = 0;
  bool _volumeSynced = true;
  VideoAdjustKind? _hudKind;
  double _hudValue = 0.5;
  Timer? _hudTimer;

  /// 当前主题亮度：本页是纯黑底，离开时要把状态栏图标改回主题那一档。
  Brightness _themeBrightness = Brightness.light;

  String get _url => normalizeMediaUrl(_quality?.url ?? _video.url);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 倍速与清晰度跟着设置走：上一篇调过的档，下一篇打开还是它。
    final settings = context.read<Settings>();
    _speed = settings.videoSpeed;
    _aspectMode = VideoAspectMode.fromKey(settings.videoAspectMode);
    _quality = selectPreferredVideoQuality(_video, settings.videoQualityPref);
    VideoDeviceControl.setPipListener(_onPipChanged);
    unawaited(VideoDeviceControl.setBackgroundAudio(settings.backgroundAudio));
    unawaited(_probePipSupport());
    unawaited(_preloadDeviceLevels());
    // 若是从应用内悬浮小窗点回全屏，直接无缝接管原控制器不断播。
    final mini = VideoSessionController.instance;
    final currentMini = mini.currentVideo;
    if (mini.isMinimized &&
        currentMini != null &&
        normalizeMediaUrl(currentMini.url) == normalizeMediaUrl(_video.url)) {
      final reclaimed = mini.takeController();
      if (reclaimed != null) {
        _controller = reclaimed..addListener(_onControllerTick);
        _loading = false;
        _syncKeepScreenOn();
        _bumpControls();
        return;
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _init());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (_isForeground == foreground) return;
    _isForeground = foreground;
    _syncKeepScreenOn();
    if (foreground) unawaited(_refreshVolume());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _themeBrightness = Theme.of(context).brightness;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    VideoDeviceControl.setPipListener(null);
    _hideTimer?.cancel();
    _hudTimer?.cancel();
    if (_keepScreenOn) {
      _keepScreenOn = false;
      unawaited(VideoDeviceControl.setKeepScreenOn(false));
    }
    if (_brightnessModified) {
      _brightnessModified = false;
      unawaited(VideoDeviceControl.resetBrightness());
    }
    // 页面被回退时可能还在全屏里：把方向和系统栏还回去，别让下一页面卡在横屏。
    if (_fullscreen) _restoreSystemChrome();
    // 本页把状态栏图标改成了白色，回退后要恢复成当前主题那一档
    // （prism 只在主题变化时下发一次，不会替我们收尾）。
    SystemChrome.setSystemUIOverlayStyle(
      hoboSystemUiOverlayStyle(_themeBrightness),
    );
    _controller?.removeListener(_onControllerTick);
    if (!_handedOffToMini) {
      _controller?.dispose();
    }
    super.dispose();
  }

  Future<void> _preloadDeviceLevels() async {
    if (!VideoDeviceControl.isSupported) return;
    final brightness = await VideoDeviceControl.getBrightness(
      fallback: _brightness,
    );
    final volume = await VideoDeviceControl.getVolume(fallback: _volume);
    if (!mounted) return;
    setState(() {
      if (_gestureKind != VideoAdjustKind.brightness && !_brightnessModified) {
        _brightness = brightness;
      }
      if (_gestureKind != VideoAdjustKind.volume) {
        _volume = volume;
        if (volume > 0.01) _lastNonZeroVolume = volume;
      }
    });
  }

  Future<void> _refreshVolume() async {
    if (!VideoDeviceControl.isSupported) return;
    final volume = await VideoDeviceControl.getVolume(fallback: _volume);
    if (!mounted || _gestureKind == VideoAdjustKind.volume) return;
    setState(() {
      _volume = volume;
      if (volume > 0.01) _lastNonZeroVolume = volume;
    });
  }

  void _syncKeepScreenOn() {
    final controller = _controller;
    final desired = shouldKeepVideoScreenOn(
      hasController: controller != null,
      isInitialized: controller?.value.isInitialized ?? false,
      isPlaying: controller?.value.isPlaying ?? false,
      isCompleted: controller?.value.isCompleted ?? false,
      isForeground: _isForeground && mounted,
    );
    if (desired == _keepScreenOn) return;
    _keepScreenOn = desired;
    unawaited(VideoDeviceControl.setKeepScreenOn(desired));
  }

  void _showHud(VideoAdjustKind kind, double value, {bool autoHide = false}) {
    _hudTimer?.cancel();
    setState(() {
      _hudKind = kind;
      _hudValue = value;
    });
    if (autoHide) _scheduleHudHide();
  }

  void _scheduleHudHide() {
    _hudTimer?.cancel();
    _hudTimer = Timer(const Duration(milliseconds: 700), () {
      if (!mounted) return;
      setState(() => _hudKind = null);
    });
  }

  void _applyBrightness(double value, {bool force = false}) {
    final clamped = value.clamp(0.01, 1.0).toDouble();
    _brightness = clamped;
    _brightnessModified = true;
    final isEndpoint = clamped <= 0.011 || clamped >= 0.995;
    if (force || isEndpoint || (_lastSentBrightness - clamped).abs() >= 0.005) {
      _lastSentBrightness = clamped;
      unawaited(VideoDeviceControl.setBrightness(clamped));
    }
  }

  void _applyVolume(double value, {bool force = false}) {
    final clamped = value.clamp(0.0, 1.0).toDouble();
    _volume = clamped;
    if (clamped > 0.01) _lastNonZeroVolume = clamped;
    final isEndpoint = clamped <= 0.001 || clamped >= 0.995;
    if (force || isEndpoint || (_lastSentVolume - clamped).abs() >= 0.005) {
      _lastSentVolume = clamped;
      unawaited(VideoDeviceControl.setVolume(clamped));
    }
  }

  void _toggleMute() {
    if (_volume > 0.001) {
      _lastNonZeroVolume = _volume;
      setState(() => _applyVolume(0, force: true));
      _showHud(VideoAdjustKind.volume, 0, autoHide: true);
    } else {
      final restored = _lastNonZeroVolume > 0.05 ? _lastNonZeroVolume : 0.5;
      setState(() => _applyVolume(restored, force: true));
      _showHud(VideoAdjustKind.volume, restored, autoHide: true);
    }
  }

  Future<void> _probePipSupport() async {
    final supported = await VideoDeviceControl.supportsPip();
    if (!mounted || supported == _supportsPip) return;
    setState(() => _supportsPip = supported);
  }

  void _onPipChanged(bool enabled) {
    if (!mounted || _inPip == enabled) return;
    setState(() {
      _inPip = enabled;
      if (enabled) {
        _adjustPanelOpen = false;
        _seekDragging = false;
      } else {
        _controlsVisible = true;
      }
    });
    if (!enabled) _bumpControls();
  }

  void _minimizeToOverlay() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    _handedOffToMini = true;
    controller.removeListener(_onControllerTick);
    VideoSessionController.instance.minimize(
      controller: controller,
      videos: _videos,
      index: _index,
    );
    Navigator.of(context).pop();
  }

  Future<void> _pickAspectMode() async {
    final picked = await showHoboChoices<VideoAspectMode>(
      context,
      title: '画面比例',
      choices: [
        for (final mode in VideoAspectMode.values)
          HoboChoice(
            value: mode,
            label: mode.label,
            selected: mode == _aspectMode,
          ),
      ],
    );
    if (picked == null || !mounted || picked == _aspectMode) return;
    setState(() => _aspectMode = picked);
    context.read<Settings>().applyVideoAspectMode(picked.key);
  }

  Future<void> _captureFrame() async {
    final controller = _controller;
    final url = _activeUrl ?? _url;
    if (controller == null || !controller.value.isInitialized || url.isEmpty) {
      return;
    }
    final cookie = context.read<Repo>().cookie();
    final png = await VideoDeviceControl.captureFrame(
      url: url,
      positionMs: controller.value.position.inMilliseconds,
      headers: {
        'Referer': _activeReferer,
        'User-Agent': _activeUserAgent,
        if (_activeUseCookie && cookie != null && cookie.isNotEmpty)
          'Cookie': cookie,
      },
    );
    if (!mounted) return;
    if (png == null || png.isEmpty) {
      showHoboToast(context, '当前视频暂不支持提取单帧截图', level: BannerLevel.warning);
      return;
    }
    try {
      await MediaSaver.saveImageBytes(png, ext: 'png', namePrefix: 'hobo_frame');
      if (mounted) showHoboToast(context, '已保存当前画面到相册');
    } on Object catch (e) {
      if (mounted) {
        showHoboToast(context, '保存截图失败：$e', level: BannerLevel.error);
      }
    }
  }

  Future<void> _showPlayerMore() async {
    final settings = context.read<Settings>();
    await showHoboActionSheet(
      context,
      title: '播放器选项',
      actions: [
        ('应用内悬浮小窗', _minimizeToOverlay),
        if (VideoDeviceControl.isSupported)
          ('亮度与音量', _toggleAdjustPanel),
        ('画面比例（${_aspectMode.label}）', () => unawaited(_pickAspectMode())),
        ('截取当前画面', () => unawaited(_captureFrame())),
        (
          settings.backgroundAudio ? '关闭后台音频播放' : '开启后台音频播放',
          () {
            final next = !settings.backgroundAudio;
            settings.applyBackgroundAudio(next);
            unawaited(VideoDeviceControl.setBackgroundAudio(next));
            showHoboToast(context, next ? '已开启后台音频播放' : '已关闭后台音频播放');
          },
        ),
        (
          _looping ? '关闭单视频循环' : '开启单视频循环',
          _toggleLoop,
        ),
        if (_supportsPip && !_inPip)
          ('系统画中画（PiP）', () => unawaited(_enterPip())),
        ('用网页打开', () => openWeb(context, _url, title: _video.title)),
      ],
    );
  }

  Future<void> _enterPip() async {
    final controller = _controller;
    final size = controller?.value.size ?? const Size(16, 9);
    final w = size.width > 0 ? size.width.round() : 16;
    final h = size.height > 0 ? size.height.round() : 9;
    final ok = await VideoDeviceControl.enterPip(width: w, height: h);
    if (!ok && mounted) {
      showHoboToast(context, '当前设备不支持画中画', level: BannerLevel.warning);
    }
  }

  void _toggleLock() {
    if (!_fullscreen) return;
    setState(() {
      _locked = !_locked;
      _controlsVisible = true;
      if (_locked) {
        _adjustPanelOpen = false;
        _seekDragging = false;
        _endLongPressSpeed();
      }
    });
    _bumpControls();
  }

  void _toggleLoop() {
    final next = !_looping;
    setState(() => _looping = next);
    final controller = _controller;
    if (controller != null && controller.value.isInitialized) {
      unawaited(controller.setLooping(next));
    }
    showHoboToast(context, next ? '已开启单视频循环' : '已关闭单视频循环');
    _bumpControls();
  }

  void _onVideoHorizontalDragStart(DragStartDetails details, double width) {
    final controller = _controller;
    if (_locked ||
        _inPip ||
        controller == null ||
        !controller.value.isInitialized) {
      return;
    }
    final dx = details.localPosition.dx;
    // 两侧各留 24dp 边缘给系统/跟手返回，避免抢手势。
    if (dx < 24 || dx > width - 24) return;
    if (controller.value.duration <= Duration.zero) return;
    _endLongPressSpeed();
    if (_adjustPanelOpen) setState(() => _adjustPanelOpen = false);
    final start = controller.value.position;
    setState(() {
      _seekDragging = true;
      _seekStartPosition = start;
      _seekDeltaX = 0;
      _seekTarget = start;
    });
  }

  void _onVideoHorizontalDragUpdate(DragUpdateDetails details, double width) {
    if (!_seekDragging) return;
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    _seekDeltaX += details.delta.dx;
    final next = videoScrubTarget(
      start: _seekStartPosition,
      duration: controller.value.duration,
      deltaX: _seekDeltaX,
      viewportWidth: width,
    );
    setState(() => _seekTarget = next);
  }

  void _onVideoHorizontalDragEnd({bool commit = true}) {
    if (!_seekDragging) return;
    final target = _seekTarget;
    final controller = _controller;
    setState(() => _seekDragging = false);
    if (commit && controller != null && controller.value.isInitialized) {
      unawaited(controller.seekTo(target));
    }
    _bumpControls();
  }

  void _onVideoVerticalDragStart(
    DragStartDetails details,
    double width,
    double height,
  ) {
    if (!VideoDeviceControl.isSupported || _locked || _inPip) return;
    _endLongPressSpeed();
    if (_adjustPanelOpen) setState(() => _adjustPanelOpen = false);
    final kind = details.localPosition.dx < width / 2
        ? VideoAdjustKind.brightness
        : VideoAdjustKind.volume;
    _gestureKind = kind;
    _gestureDeltaY = 0;
    _gestureTrackHeight = videoAdjustTrackHeight(height);
    _gestureStartValue = kind == VideoAdjustKind.brightness
        ? _brightness
        : _volume;
    _showHud(kind, _gestureStartValue);
    if (kind == VideoAdjustKind.volume) {
      final token = ++_volumeSyncToken;
      _volumeSynced = false;
      unawaited(
        VideoDeviceControl.getVolume(fallback: _volume).then((fresh) {
          if (!mounted || token != _volumeSyncToken) return;
          _volumeSynced = true;
          if (_gestureKind == VideoAdjustKind.volume) {
            _gestureStartValue = fresh;
            final next = adjustLevelByDrag(
              start: fresh,
              deltaY: _gestureDeltaY,
              trackHeight: _gestureTrackHeight,
            );
            setState(() {
              _hudValue = next;
              if (_gestureDeltaY.abs() > 0.5) {
                _applyVolume(next, force: true);
              } else {
                _volume = fresh;
                if (fresh > 0.01) _lastNonZeroVolume = fresh;
              }
            });
          }
        }),
      );
    }
  }

  void _onVideoVerticalDragUpdate(DragUpdateDetails details) {
    final kind = _gestureKind;
    if (kind == null) return;
    _gestureDeltaY += details.delta.dy;
    final next = adjustLevelByDrag(
      start: _gestureStartValue,
      deltaY: _gestureDeltaY,
      trackHeight: _gestureTrackHeight,
      min: kind == VideoAdjustKind.brightness ? 0.01 : 0.0,
    );
    setState(() {
      _hudKind = kind;
      _hudValue = next;
      if (kind == VideoAdjustKind.brightness) {
        _applyBrightness(next);
      } else {
        _volume = next;
        if (next > 0.01) _lastNonZeroVolume = next;
        if (_volumeSynced) _applyVolume(next);
      }
    });
  }

  void _onVideoVerticalDragEnd() {
    if (_gestureKind == null) return;
    _gestureKind = null;
    _scheduleHudHide();
  }

  void _toggleAdjustPanel() {
    _bumpControls();
    final opening = !_adjustPanelOpen;
    setState(() => _adjustPanelOpen = opening);
    if (opening) {
      _hideTimer?.cancel();
      unawaited(_refreshVolume());
    }
  }

  void _restoreSystemChrome() {
    unawaited(SystemChrome.setPreferredOrientations(DeviceOrientation.values));
    unawaited(_applyImmersiveSystemUi(false));
  }

  /// Android 用沉浸式模式；iOS 只支持手动叠加层，隐藏/恢复状态栏与 Home 指示条。
  Future<void> _applyImmersiveSystemUi(bool fullscreen) {
    if (hoboIsIOS) {
      return SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.manual,
        overlays: fullscreen
            ? const <SystemUiOverlay>[]
            : SystemUiOverlay.values,
      );
    }
    return SystemChrome.setEnabledSystemUIMode(
      fullscreen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  bool _preferDesktopRefresh(VideoInfo video) =>
      video.qualities.length > 2 ||
      video.qualities.any((q) => q.height >= 1080 || q.width >= 1920);

  Future<VideoInfo?> _refreshVideoInfo({bool? preferDesktop}) async {
    final statusId = _video.statusId.trim();
    if (statusId.isEmpty) return null;
    try {
      final status = await context.read<Repo>().refreshStatusForVideo(
        statusId,
        preferDesktop: preferDesktop ?? _preferDesktopRefresh(_video),
      );
      final freshList = status?.videos.isNotEmpty == true
          ? status!.videos
          : (status?.retweeted?.videos ?? const <VideoInfo>[]);
      if (freshList.length == _videos.length) {
        for (var i = 0; i < freshList.length; i++) {
          if (freshList[i].url.isNotEmpty) {
            _videos[i] = freshList[i];
          }
        }
      }
      final fresh =
          status?.videoAt(_video.index) ??
          status?.retweeted?.videoAt(_video.index) ??
          status?.video ??
          status?.retweeted?.video;
      if (fresh == null || fresh.url.isEmpty) return null;
      return fresh;
    } on Object {
      return null;
    }
  }

  /// 只有两档清晰度的视频（关注流移动端接口）在开播后补一次桌面端详情，
  /// 把 `playback_list` 里的多档分辨率、文件大小填进清晰度菜单。
  void _maybeEnrichQualities() {
    if (!mounted) return;
    if (!needsVideoQualityEnrichment(_video)) return;
    if (!_qualityEnrichTried.add(_index)) return;
    unawaited(_enrichQualities(_index, _video.qualities.length));
  }

  Future<void> _enrichQualities(int index, int beforeCount) async {
    final fresh = await _refreshVideoInfo(preferDesktop: true);
    if (!mounted || index != _index || fresh == null) return;
    if (fresh.qualities.length <= beforeCount) return;
    final pref = context.read<Settings>().videoQualityPref;
    final currentQuality = _quality;
    final preferredFromFresh = selectPreferredVideoQuality(fresh, pref);
    final shouldUpgrade =
        preferredFromFresh != null &&
        currentQuality != null &&
        compareVideoQualityDesc(preferredFromFresh, currentQuality) < 0 &&
        normalizeMediaUrl(preferredFromFresh.url) != _url;
    setState(() {
      _videos[index] = fresh;
      _quality = shouldUpgrade
          ? preferredFromFresh
          : matchQualityAfterRefresh(fresh, currentQuality);
    });
    if (shouldUpgrade && _controller != null) {
      final pos = _controller?.value.position ?? Duration.zero;
      final wasPlaying = _controller?.value.isPlaying ?? true;
      unawaited(_init(startAt: pos, play: wasPlaying, allowRefresh: false));
    }
  }

  /// 切到本条的另一个视频：先停旧控制器，再按新地址走一次 [_init]。
  ///
  /// 全屏中切条不退出全屏，方向锁与系统栏保持不动，看起来像播放列表翻页。
  Future<void> _switchTo(int index) async {
    if (index < 0 || index >= _videos.length || index == _index) {
      _advancing = false;
      return;
    }
    final previous = _controller;
    _hideTimer?.cancel();
    setState(() {
      _controller = null;
      _activeUrl = null;
      _activeQualityUrl = null;
      _index = index;
      _quality = selectPreferredVideoQuality(
        _video,
        context.read<Settings>().videoQualityPref,
      );
      _error = null;
      _loading = true;
      _boostRate = null;
    });
    await previous?.dispose();
    if (!mounted) return;
    _syncKeepScreenOn();
    await _init();
    if (mounted) setState(() => _advancing = false);
  }

  /// 当前这段播完了：开启单视频循环时由底层重播；否则还有下一段就自动接上。
  void _onControllerTick() {
    _syncKeepScreenOn();
    if (_looping) return;
    final controller = _controller;
    if (controller == null || !controller.value.isCompleted) return;
    if (_advancing || _index + 1 >= _videos.length) return;
    _advancing = true;
    unawaited(_switchTo(_index + 1));
  }

  Future<bool> _init({
    Duration? startAt,
    bool play = true,
    bool allowRefresh = true,
  }) async {
    final epoch = ++_initEpoch;
    final switching = _controller != null;

    // 快照 / 收藏 / 历史里的视频地址签名往往已过期：直接先回源拿新鲜地址，
    // 不让 ExoPlayer 对每个过期清晰度白等 3 秒多才 403。
    if (allowRefresh && shouldRefreshVideoBeforePlayback(_video, _quality)) {
      final preferred = _quality;
      final fresh = await _refreshVideoInfo();
      if (!mounted || epoch != _initEpoch) return false;
      if (fresh != null && fresh.url.isNotEmpty) {
        final pref = context.read<Settings>().videoQualityPref;
        setState(() {
          _videos[_index] = fresh;
          _quality = switching
              ? matchQualityAfterRefresh(fresh, preferred)
              : selectPreferredVideoQuality(fresh, pref);
        });
        return _init(startAt: startAt, play: play, allowRefresh: false);
      }
    }

    final attempts = buildVideoPlaybackAttempts(
      _video,
      _quality,
      allowFallback: !switching,
    );
    if (attempts.isEmpty) {
      if (!switching && allowRefresh && _video.statusId.isNotEmpty) {
        final fresh = await _refreshVideoInfo();
        if (!mounted || epoch != _initEpoch) return false;
        if (fresh != null) {
          setState(() {
            _videos[_index] = fresh;
            _quality = fresh.current;
          });
          return _init(startAt: startAt, play: play, allowRefresh: false);
        }
      }
      setState(() {
        _loading = false;
        _error = '这一条不是视频直链';
      });
      return false;
    }

    final repo = context.read<Repo>();
    final cookie = repo.cookie();
    final primaryNormalized = normalizeMediaUrl(_quality?.url ?? _video.url);
    var primaryProbed = 0;
    var primarySkipped = 0;
    Object? lastError;

    for (final attempt in attempts) {
      if (!mounted || epoch != _initEpoch) return false;

      // 未刷新前如果轮到了已过期的兜底档位，不再硬塞给 ExoPlayer，立刻转入回源刷新。
      if (!switching &&
          allowRefresh &&
          _video.statusId.isNotEmpty &&
          isMediaUrlExpired(attempt.url)) {
        break;
      }

      // 轻量 2 字节预检：100ms 内识别 403/404 过期或失效链接，并把明文跳转升级成 HTTPS。
      var useCookie = cookie != null && cookie.isNotEmpty;
      var probe = await Api.probeVideoUrl(
        attempt.url,
        cookie: useCookie ? cookie : null,
        referer: attempt.referer,
        userAgent: attempt.userAgent,
      );
      if (!mounted || epoch != _initEpoch) return false;
      if (probe.shouldSkip && useCookie) {
        final noCookieProbe = await Api.probeVideoUrl(
          attempt.url,
          referer: attempt.referer,
          userAgent: attempt.userAgent,
        );
        if (!mounted || epoch != _initEpoch) return false;
        if (!noCookieProbe.shouldSkip) {
          probe = noCookieProbe;
          useCookie = false;
        }
      }

      final isPrimary = attempt.url == primaryNormalized;
      if (isPrimary) primaryProbed++;
      if (probe.shouldSkip) {
        lastError = ApiHttpException(probe.statusCode, '');
        if (isPrimary) {
          primarySkipped++;
          // 主清晰度的移动端/桌面端 Referer 均明确 403/404 时，说明整组签名已失效，
          // 立刻跳出刷新，不再浪费时间挨个探测其它同样失效的清晰度。
          if (!switching &&
              allowRefresh &&
              _video.statusId.isNotEmpty &&
              primarySkipped >= 2 &&
              (probe.statusCode == 403 ||
                  probe.statusCode == 404 ||
                  probe.statusCode == 410)) {
            break;
          }
        }
        continue;
      }

      final playUrl = probe.finalUrl;
      final controller = VideoPlayerController.networkUrl(
        Uri.parse(playUrl),
        httpHeaders: {
          'Referer': attempt.referer,
          'User-Agent': attempt.userAgent,
          if (useCookie) 'Cookie': cookie!,
        },
      );
      try {
        // 麒麟华为机（鸿蒙 4.2/4.3 等）初始化期间临时改走 GL 纹理输出面：他的硬件
        // 解码器在 ImageReader 面上分配缓冲会失败，见 VideoDeviceControl.withGlVideoTexture。
        await VideoDeviceControl.withGlVideoTexture(
          () => controller.initialize().timeout(const Duration(seconds: 15)),
        );
        if (!mounted || epoch != _initEpoch) {
          await controller.dispose();
          return false;
        }
        final previous = _controller;
        setState(() {
          _controller = controller;
          if (attempt.quality != null) _quality = attempt.quality;
          _activeUrl = playUrl;
          _activeQualityUrl = normalizeMediaUrl(
            attempt.quality?.url ?? _video.url,
          );
          _activeReferer = attempt.referer;
          _activeUserAgent = attempt.userAgent;
          _activeUseCookie = useCookie;
          _boostRate = null;
          _loading = false;
          _error = null;
        });
        await previous?.dispose();
        // 换清晰度会新建控制器，倍速与循环状态得重新设一遍。
        await controller.setPlaybackSpeed(_speed.rate);
        await controller.setLooping(_looping);
        // 播完自动接下一段：多视频微博从第一段一路看完，不必回卡片点第二次。
        controller.addListener(_onControllerTick);
        if (startAt != null && startAt > Duration.zero) {
          await controller.seekTo(startAt);
        }
        if (play) await controller.play();
        _syncKeepScreenOn();
        _bumpControls();
        _maybeEnrichQualities();
        return true;
      } on Object catch (e) {
        lastError = e;
        await controller.dispose();
        if (!mounted || epoch != _initEpoch) return false;
      }
    }

    // 首次加载或切换清晰度因签名过期/404 失败时，回源拉一次最新详情再重试一轮。
    if (allowRefresh && _video.statusId.isNotEmpty && primaryProbed >= 0) {
      final preferred = _quality;
      final fresh = await _refreshVideoInfo();
      if (!mounted || epoch != _initEpoch) return false;
      if (fresh != null && fresh.url.isNotEmpty) {
        final pref = context.read<Settings>().videoQualityPref;
        setState(() {
          _videos[_index] = fresh;
          _quality = switching
              ? matchQualityAfterRefresh(fresh, preferred)
              : selectPreferredVideoQuality(fresh, pref);
        });
        return _init(startAt: startAt, play: play, allowRefresh: false);
      }
    }

    // 换清晰度失败时保留原来那一档，别把正在看的画面弄没。
    if (!mounted || epoch != _initEpoch) return false;
    if (_controller != null) {
      setState(() => _loading = false);
      showHoboToast(
        context,
        '${_replaying ? '重新播放' : '切换清晰度'}失败：$lastError',
        level: BannerLevel.error,
      );
      return false;
    }
    setState(() {
      _loading = false;
      _error = lastError?.toString() ?? '视频加载失败';
    });
    return false;
  }

  void _toggle() {
    final controller = _controller;
    if (controller == null) return;
    _endLongPressSpeed();
    final value = controller.value;
    if (!value.isPlaying && videoPlaybackAtEnd(value)) {
      unawaited(_replayFromStart());
      _syncKeepScreenOn();
      return;
    }
    setState(() {
      if (controller.value.isPlaying) {
        controller.pause();
      } else {
        controller.play();
      }
    });
    _syncKeepScreenOn();
    _bumpControls();
  }

  /// 播完后的重播不走 `controller.play()`：video_player 的 Android 端会先在
  /// ExoPlayer STATE_ENDED 上 seek 回 0，部分机型会卡在缓冲里很久
  /// （flutter/packages#11422 未合并）。这里直接新建控制器重新初始化。
  Future<void> _replayFromStart() async {
    if (_replaying) return;
    _replaying = true;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await _init(startAt: null, play: true);
    } finally {
      _replaying = false;
    }
  }

  void _startLongPressSpeed() {
    final controller = _controller;
    if (controller == null || _loading) return;
    if (!controller.value.isInitialized || !controller.value.isPlaying) return;
    final target = longPressBoostRate(_speed);
    HapticFeedback.lightImpact();
    setState(() => _boostRate = target);
    unawaited(controller.setPlaybackSpeed(target));
  }

  void _endLongPressSpeed() {
    if (_boostRate == null) return;
    setState(() => _boostRate = null);
    final controller = _controller;
    if (controller != null && controller.value.isInitialized) {
      unawaited(controller.setPlaybackSpeed(_speed.rate));
    }
  }

  // ---------------------------------------------------------------------------
  // 全屏
  // ---------------------------------------------------------------------------

  /// 重置「控件自动隐藏」计时：播放中（无论横屏全屏还是竖屏常规模式）静止数秒后自动隐藏，
  /// 暂停、缓冲、出错或调节面板打开时始终保留控件可见。
  void _bumpControls() {
    _hideTimer?.cancel();
    if (!_controlsVisible) setState(() => _controlsVisible = true);
    final controller = _controller;
    final playing =
        controller != null &&
        controller.value.isInitialized &&
        controller.value.isPlaying &&
        !_loading &&
        !_adjustPanelOpen;
    if (!playing) return;
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted) return;
      final c = _controller;
      if (c == null || !c.value.isPlaying || _adjustPanelOpen || _seekDragging) {
        return;
      }
      setState(() => _controlsVisible = false);
    });
  }

  /// 点画面：有控件就收起，没有就叫回来（暂停态点画面直接继续播）。
  void _toggleControls() {
    _hideTimer?.cancel();
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) _bumpControls();
  }

  void _onScrubChanged(bool scrubbing) {
    _hideTimer?.cancel();
    // 松手之后重新开始倒计时，别在拖到一半时把控件淡掉。
    if (!scrubbing) _bumpControls();
  }

  Future<void> _setFullscreen(bool value) async {
    if (_fullscreen == value) return;
    _hideTimer?.cancel();
    setState(() {
      _fullscreen = value;
      _controlsVisible = true;
      if (!value) _locked = false;
    });
    if (value) {
      // 只有横向视频才转屏：竖视频（9:16）硬转成横的只会越看越小。
      final aspect = _controller?.value.aspectRatio ?? 16 / 9;
      if (aspect > 1.05) {
        await SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
      }
      await _applyImmersiveSystemUi(true);
      if (mounted) _bumpControls();
    } else {
      await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
      await _applyImmersiveSystemUi(false);
      if (mounted) _bumpControls();
    }
  }

  // ---------------------------------------------------------------------------
  // 清晰度 / 倍速 / 保存
  // ---------------------------------------------------------------------------

  Future<void> _pickQuality() async {
    final qualities = _video.qualities;
    if (qualities.length < 2) return;
    final picked = await showHoboChoices<VideoQuality>(
      context,
      title: '清晰度',
      choices: [
        for (final quality in qualities)
          HoboChoice(
            value: quality,
            label: quality.label,
            subtitle: quality.detail.isEmpty ? null : quality.detail,
            selected: normalizeMediaUrl(quality.url) == _url,
          ),
      ],
    );
    if (picked == null || !mounted || normalizeMediaUrl(picked.url) == _url) {
      return;
    }
    final position = _controller?.value.position ?? Duration.zero;
    final wasPlaying = _controller?.value.isPlaying ?? true;
    final previous = _quality;
    setState(() {
      _quality = picked;
      _loading = true;
    });
    final ok = await _init(startAt: position, play: wasPlaying);
    if (!ok) {
      if (mounted) setState(() => _quality = previous);
      return;
    }
    if (mounted) {
      // 记住用户手动选中的清晰度，下一个视频打开时自动匹配。
      context.read<Settings>().applyVideoQualityPref(
        videoQualityPrefKey(picked),
      );
    }
  }

  /// 播放列表：把这条微博的几段视频按序号列出来，直接跳到某一段。
  Future<void> _pickVideo() async {
    if (_videos.length < 2) return;
    final picked = await showHoboChoices<int>(
      context,
      title: '这条微博共 ${_videos.length} 个视频',
      choices: [
        for (var i = 0; i < _videos.length; i++)
          HoboChoice(
            value: i,
            label: _videos[i].title.isEmpty ? '视频 ${i + 1}' : _videos[i].title,
            subtitle: [
              '第 ${i + 1} 个',
              if (_videos[i].durationLabel.isNotEmpty) _videos[i].durationLabel,
            ].join(' · '),
            selected: i == _index,
          ),
      ],
    );
    if (picked == null || !mounted) return;
    await _switchTo(picked);
  }

  bool get _hasPrevious => _index > 0;

  bool get _hasNext => _index + 1 < _videos.length;

  void _step(int delta) => unawaited(_switchTo(_index + delta));

  Future<void> _pickSpeed() async {
    final picked = await showHoboChoices<VideoSpeed>(
      context,
      title: '播放速度',
      choices: [
        for (final speed in VideoSpeed.values)
          HoboChoice(
            value: speed,
            label: speed.label,
            subtitle: speed == VideoSpeed.normal ? '原速' : null,
            selected: speed == _speed,
          ),
      ],
    );
    if (picked == null || !mounted || picked == _speed) return;
    setState(() => _speed = picked);
    // 记进设置：退出播放器后再进来还是这一档。
    context.read<Settings>().applyVideoSpeed(picked);
    await _controller?.setPlaybackSpeed(picked.rate);
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _saveProgress = 0;
    });
    // 低端机保存大视频时，播放解码与下载写盘同时跑会明显抢内存和 I/O；
    // 保存期间先暂停播放，完成后再由用户决定是否继续看。
    if (_controller?.value.isPlaying ?? false) {
      unawaited(_controller!.pause());
    }
    final banner = BannerHost.maybeOf(context);
    final repo = context.read<Repo>();
    final cookie = repo.cookie();
    try {
      var targetUrl = (_activeUrl != null && _activeQualityUrl == _url)
          ? _activeUrl!
          : _url;
      var referer = _activeReferer;
      var userAgent = _activeUserAgent;
      var useCookie = _activeUseCookie;
      var refreshed = false;

      // 正在缓冲或快照地址已过期时，下载前先回源拿新鲜链接，避免直接撞 403/404。
      if ((targetUrl.isEmpty || isMediaUrlExpired(targetUrl)) &&
          _video.statusId.isNotEmpty) {
        final preferred = _quality;
        final fresh = await _refreshVideoInfo();
        refreshed = true;
        if (mounted && fresh != null && fresh.url.isNotEmpty) {
          final matched = matchQualityAfterRefresh(fresh, preferred);
          setState(() {
            _videos[_index] = fresh;
            if (_controller == null) _quality = matched;
          });
          targetUrl = normalizeMediaUrl(matched?.url ?? fresh.url);
          referer = 'https://m.weibo.cn/';
          userAgent = Api.webUa;
          useCookie = true;
        }
      }

      final progressThrottle = VideoDownloadProgressThrottle();
      Future<void> tryDownload(String url) => MediaSaver.saveVideo(
        url,
        cookie: useCookie ? cookie : null,
        referer: referer,
        userAgent: userAgent,
        onProgress: (received, total) {
          if (!mounted || total <= 0) return;
          final now = DateTime.now().millisecondsSinceEpoch;
          if (!progressThrottle.shouldEmit(received, total, now)) return;
          setState(() => _saveProgress = received / total);
        },
      );

      try {
        await tryDownload(targetUrl);
      } on Object catch (firstError) {
        final retryable =
            firstError is ApiException ||
            (firstError is ApiHttpException &&
                (firstError.code == 403 ||
                    firstError.code == 404 ||
                    firstError.code == 410));
        if (!retryable) rethrow;
        // 403 / 404 / 签名失效：回源刷新并依次尝试新鲜档位。
        final candidates = <String>[];
        if (!refreshed && _video.statusId.isNotEmpty) {
          final preferred = _quality;
          final fresh = await _refreshVideoInfo();
          if (fresh != null && fresh.url.isNotEmpty) {
            final matched = matchQualityAfterRefresh(fresh, preferred);
            if (mounted) {
              setState(() {
                _videos[_index] = fresh;
                if (_controller == null) _quality = matched;
              });
            }
            final freshPrimary = normalizeMediaUrl(matched?.url ?? fresh.url);
            if (freshPrimary.isNotEmpty) candidates.add(freshPrimary);
            for (final q in fresh.qualities) {
              final u = normalizeMediaUrl(q.url);
              if (u.isNotEmpty && !candidates.contains(u)) candidates.add(u);
            }
          }
        }
        for (final q in _video.qualities) {
          final u = normalizeMediaUrl(q.url);
          if (u.isNotEmpty &&
              u != targetUrl &&
              !isMediaUrlExpired(u) &&
              !candidates.contains(u)) {
            candidates.add(u);
          }
        }
        if (candidates.isEmpty) rethrow;
        Object? lastErr = firstError;
        var ok = false;
        referer = 'https://m.weibo.cn/';
        userAgent = Api.webUa;
        useCookie = true;
        for (final candidate in candidates) {
          try {
            await tryDownload(candidate);
            ok = true;
            break;
          } on Object catch (e) {
            lastErr = e;
          }
        }
        if (!ok) throw lastErr!;
      }

      if (banner != null && banner.mounted) {
        banner.show('已保存视频到相册', level: BannerLevel.info);
      } else if (mounted) {
        showHoboToast(context, '已保存视频到相册');
      }
    } on Object catch (e) {
      if (banner != null && banner.mounted) {
        banner.show('保存失败：$e', level: BannerLevel.error);
      } else if (mounted) {
        showHoboToast(context, '保存失败：$e', level: BannerLevel.error);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // ---------------------------------------------------------------------------
  // 构建
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final topInset = MediaQuery.paddingOf(context).top;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      // 整页纯黑：状态栏 / 导航条图标必须用亮色，否则深色图标和背景糊成一片，
      // 看起来就像「进了播放页状态栏没了」。离开时在 dispose 里还原。
      value: const SystemUiOverlayStyle(
        statusBarColor: Color(0x00000000),
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: Color(0xFF000000),
        systemNavigationBarIconBrightness: Brightness.light,
        systemNavigationBarDividerColor: Color(0x00000000),
      ),
      child: PopScope(
        // 全屏时先把返回键吃掉：锁定时只唤醒解锁按钮；否则先退全屏。
        canPop: !_fullscreen,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _fullscreen) {
            if (_locked) {
              _bumpControls();
              showHoboToast(context, '已锁定屏幕，请先点左侧解锁按钮');
            } else {
              unawaited(_setFullscreen(false));
            }
          }
        },
        child: ColoredBox(
          color: const Color(0xFF000000),
          child: Stack(
            children: [
              Positioned.fill(child: _buildVideo()),
              if (!_inPip && !_locked)
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  child: _chrome(
                    Listener(
                      onPointerDown: (_) => _bumpControls(),
                      child: _buildTopBar(context),
                    ),
                  ),
                ),
              if (!_inPip && _boostRate != null)
                Positioned(
                  left: 0,
                  right: 0,
                  top: topInset + 58,
                  child: IgnorePointer(
                    child: Center(child: _BoostSpeedBadge(rate: _boostRate!)),
                  ),
                ),
              if (!_inPip && _seekDragging && controller != null)
                Positioned.fill(
                  child: IgnorePointer(
                    child: Center(
                      child: _SeekHud(
                        target: _seekTarget,
                        duration: controller.value.duration,
                        deltaSeconds:
                            (_seekTarget - _seekStartPosition).inSeconds,
                      ),
                    ),
                  ),
                ),
              if (!_inPip &&
                  _hudKind != null &&
                  _boostRate == null &&
                  !_seekDragging)
                Positioned(
                  left: 0,
                  right: 0,
                  top: topInset + 58,
                  child: IgnorePointer(
                    child: Center(
                      child: _AdjustHud(kind: _hudKind!, value: _hudValue),
                    ),
                  ),
                ),
              if (!_inPip &&
                  !_locked &&
                  _adjustPanelOpen &&
                  VideoDeviceControl.isSupported)
                Positioned(
                  right: 12 + MediaQuery.paddingOf(context).right,
                  top: topInset + 56,
                  child: _DeviceAdjustPanel(
                    brightness: _brightness,
                    volume: _volume,
                    keepScreenOn: _keepScreenOn,
                    onBrightnessChanged: (v) =>
                        setState(() => _applyBrightness(v)),
                    onVolumeChanged: (v) => setState(() => _applyVolume(v)),
                    onToggleMute: _toggleMute,
                  ),
                ),
              if (!_inPip && _fullscreen)
                Positioned(
                  left: 14 + MediaQuery.paddingOf(context).left,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: _chrome(
                      _LockButton(locked: _locked, onTap: _toggleLock),
                    ),
                  ),
                ),
              if (!_inPip && !_locked && controller != null)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: _chrome(
                    Listener(
                      onPointerDown: (_) => _bumpControls(),
                      child: _Controls(
                        controller: controller,
                        speed: _speed,
                        boostRate: _boostRate,
                        fullscreen: _fullscreen,
                        onPickSpeed: _pickSpeed,
                        onToggle: _toggle,
                        onToggleFullscreen: () =>
                            unawaited(_setFullscreen(!_fullscreen)),
                        onScrubChanged: _onScrubChanged,
                        playlist: _videos.length > 1,
                        onPrevious: _hasPrevious ? () => _step(-1) : null,
                        onNext: _hasNext ? () => _step(1) : null,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 顶栏 / 底栏统一淡入淡出：竖屏与全屏播放时静止几秒都能自动隐藏。
  Widget _chrome(Widget child) {
    return AnimatedOpacity(
      opacity: _controlsVisible ? 1 : 0,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      child: IgnorePointer(ignoring: !_controlsVisible, child: child),
    );
  }

  Widget _buildTopBar(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    return Container(
      padding: EdgeInsets.fromLTRB(
        8 + padding.left,
        padding.top + 4,
        8 + padding.right,
        12,
      ),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x99000000), Color(0x00000000)],
        ),
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: () {
              if (_fullscreen) {
                unawaited(_setFullscreen(false));
              } else {
                Navigator.of(context).maybePop();
              }
            },
            tooltip: _fullscreen ? '退出全屏' : '返回',
            icon: const GlyphIcon(
              Glyphs.chevronBack,
              size: 24,
              color: Color(0xFFFFFFFF),
            ),
          ),
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    _saving
                        ? '正在下载 ${(_saveProgress * 100).round()}%'
                        : (_video.title.isEmpty ? '视频' : _video.title),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.footnote
                        .of(context)
                        .copyWith(fontSize: 14, color: const Color(0xFFFFFFFF)),
                  ),
                ),
                // 多视频微博：标题后面挂一个「第几个 / 共几个」，点了就是播放列表。
                if (_videos.length > 1) ...[
                  const SizedBox(width: 6),
                  GestureDetector(
                    onTap: _pickVideo,
                    behavior: HitTestBehavior.opaque,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: const ShapeDecoration(
                        color: Color(0x33FFFFFF),
                        shape: AppShape.full,
                      ),
                      child: Text(
                        '${_index + 1}/${_videos.length}',
                        style: AppTextStyle.caption1
                            .of(context)
                            .copyWith(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: const Color(0xFFFFFFFF),
                            ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (_videos.length > 1)
            IconButton(
              onPressed: _pickVideo,
              tooltip: '本微博的视频列表',
              icon: const GlyphIcon(
                HoboGlyphs.list,
                size: 20,
                color: Color(0xFFFFFFFF),
              ),
            ),
          if (_video.qualities.length > 1)
            TextButton(
              onPressed: _pickQuality,
              child: Text(
                _quality?.label ?? '清晰度',
                style: AppTextStyle.footnote
                    .of(context)
                    .copyWith(fontSize: 13, color: const Color(0xFFFFFFFF)),
              ),
            ),
          IconButton(
            onPressed: _toggleLoop,
            tooltip: _looping ? '关闭单视频循环' : '单视频循环',
            icon: GlyphIcon(
              HoboGlyphs.repeat,
              size: 20,
              color: _looping
                  ? context.colorScheme.primary
                  : const Color(0xFFFFFFFF),
            ),
          ),
          IconButton(
            onPressed: _minimizeToOverlay,
            tooltip: '应用内小窗',
            icon: const GlyphIcon(
              HoboGlyphs.pip,
              size: 20,
              color: Color(0xFFFFFFFF),
            ),
          ),
          IconButton(
            onPressed: _save,
            tooltip: '保存视频',
            icon: _saving
                ? const ActivityIndicator(size: 20, color: Color(0xFFFFFFFF))
                : const GlyphIcon(
                    HoboGlyphs.download,
                    size: 20,
                    color: Color(0xFFFFFFFF),
                  ),
          ),
          IconButton(
            onPressed: () => unawaited(_showPlayerMore()),
            tooltip: '更多选项',
            icon: const GlyphIcon(
              HoboGlyphs.more,
              size: 20,
              color: Color(0xFFFFFFFF),
            ),
          ),
          IconButton(
            onPressed: () => openWeb(context, _url, title: _video.title),
            tooltip: '用网页打开',
            icon: const GlyphIcon(
              HoboGlyphs.link,
              size: 20,
              color: Color(0xFFFFFFFF),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVideo() {
    final controller = _controller;
    if (controller == null) {
      if (_loading) {
        return const Center(
          child: ActivityIndicator(size: 28, color: Color(0xFFFFFFFF)),
        );
      }
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _error ?? '视频加载失败',
                textAlign: TextAlign.center,
                style: AppTextStyle.footnote
                    .of(context)
                    .copyWith(color: const Color(0xFFFFFFFF)),
              ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: () => openWeb(context, _url, title: _video.title),
                child: const Text('用网页打开'),
              ),
            ],
          ),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        // 面板打开时点画面先收起面板；锁定时仅唤醒/隐藏解锁按钮。
        onTap: () {
          if (_inPip) return;
          if (_locked) {
            _toggleControls();
            return;
          }
          if (_adjustPanelOpen) {
            setState(() => _adjustPanelOpen = false);
            _bumpControls();
            return;
          }
          if (_fullscreen || controller.value.isPlaying || !_controlsVisible) {
            _toggleControls();
          } else {
            _toggle();
          }
        },
        onDoubleTap: (_locked || _inPip) ? null : _toggle,
        onLongPressStart: (_locked || _inPip)
            ? null
            : (_) {
                if (_adjustPanelOpen) setState(() => _adjustPanelOpen = false);
                _bumpControls();
                _startLongPressSpeed();
              },
        onLongPressEnd: (_locked || _inPip)
            ? null
            : (_) => _endLongPressSpeed(),
        onLongPressCancel: (_locked || _inPip) ? null : _endLongPressSpeed,
        onHorizontalDragStart: (_locked || _inPip)
            ? null
            : (details) =>
                  _onVideoHorizontalDragStart(details, constraints.maxWidth),
        onHorizontalDragUpdate: (_locked || _inPip)
            ? null
            : (details) =>
                  _onVideoHorizontalDragUpdate(details, constraints.maxWidth),
        onHorizontalDragEnd: (_locked || _inPip)
            ? null
            : (_) => _onVideoHorizontalDragEnd(),
        onHorizontalDragCancel: (_locked || _inPip)
            ? null
            : () => _onVideoHorizontalDragEnd(commit: false),
        onVerticalDragStart:
            (VideoDeviceControl.isSupported && !_locked && !_inPip)
            ? (details) => _onVideoVerticalDragStart(
                details,
                constraints.maxWidth,
                constraints.maxHeight,
              )
            : null,
        onVerticalDragUpdate:
            (VideoDeviceControl.isSupported && !_locked && !_inPip)
            ? _onVideoVerticalDragUpdate
            : null,
        onVerticalDragEnd:
            (VideoDeviceControl.isSupported && !_locked && !_inPip)
            ? (_) => _onVideoVerticalDragEnd()
            : null,
        onVerticalDragCancel:
            (VideoDeviceControl.isSupported && !_locked && !_inPip)
            ? _onVideoVerticalDragEnd
            : null,
        child: Center(
          child: () {
            final naturalAspect = controller.value.aspectRatio == 0
                ? 16 / 9
                : controller.value.aspectRatio;
            final targetAspect = switch (_aspectMode) {
              VideoAspectMode.r16_9 => 16 / 9,
              VideoAspectMode.r4_3 => 4 / 3,
              _ => naturalAspect,
            };
            Widget core = ValueListenableBuilder<VideoPlayerValue>(
              valueListenable: controller,
              builder: (context, value, child) => Stack(
                fit: StackFit.expand,
                children: [
                  child!,
                  if (!value.isPlaying) const Center(child: _PlayOverlay()),
                  if (_loading)
                    const Center(
                      child: ActivityIndicator(
                        size: 28,
                        color: Color(0xFFFFFFFF),
                      ),
                    ),
                ],
              ),
              child: VideoPlayer(controller),
            );
            if (_aspectMode == VideoAspectMode.fill) {
              final size = controller.value.size;
              return ClipRect(
                child: SizedBox.expand(
                  child: FittedBox(
                    fit: BoxFit.cover,
                    child: SizedBox(
                      width: size.width > 0 ? size.width : 16,
                      height: size.height > 0 ? size.height : 9,
                      child: core,
                    ),
                  ),
                ),
              );
            }
            return AspectRatio(aspectRatio: targetAspect, child: core);
          }(),
        ),
      ),
    );
  }
}

class _SeekHud extends StatelessWidget {
  const _SeekHud({
    required this.target,
    required this.duration,
    required this.deltaSeconds,
  });

  final Duration target;
  final Duration duration;
  final int deltaSeconds;

  @override
  Widget build(BuildContext context) {
    final textStyle = AppTextStyle.caption1
        .of(context)
        .copyWith(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: const Color(0xFFFFFFFF),
        );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: const ShapeDecoration(
        color: Color(0xB3000000),
        shape: AppShape.lg,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${_ControlsState._time(target)} / ${_ControlsState._time(duration)}',
            style: textStyle,
          ),
          const SizedBox(height: 2),
          Text(
            formatSeekDelta(deltaSeconds),
            style: textStyle.copyWith(
              fontSize: 11.5,
              color: const Color(0xCCFFFFFF),
            ),
          ),
        ],
      ),
    );
  }
}

class _LockButton extends StatelessWidget {
  const _LockButton({required this.locked, required this.onTap});

  final bool locked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: locked ? '解锁屏幕' : '锁定屏幕',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: 42,
          height: 42,
          alignment: Alignment.center,
          decoration: ShapeDecoration(
            color: locked ? const Color(0xCC000000) : const Color(0x73000000),
            shape: AppShape.full.copyWith(
              side: BorderSide(
                color: locked
                    ? context.colorScheme.primary
                    : const Color(0x33FFFFFF),
              ),
            ),
          ),
          child: GlyphIcon(
            locked ? HoboGlyphs.lock : HoboGlyphs.lockOpen,
            size: 20,
            color: locked
                ? context.colorScheme.primary
                : const Color(0xFFFFFFFF),
          ),
        ),
      ),
    );
  }
}

class _BoostSpeedBadge extends StatelessWidget {
  const _BoostSpeedBadge({required this.rate});

  final double rate;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: const ShapeDecoration(
        color: Color(0xB3000000),
        shape: AppShape.full,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const GlyphIcon(
            HoboGlyphs.fastForward,
            size: 16,
            color: Color(0xFFFFFFFF),
          ),
          const SizedBox(width: 6),
          Text(
            '${formatPlaybackRate(rate)} 倍速播放中',
            style: AppTextStyle.caption1
                .of(context)
                .copyWith(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: const Color(0xFFFFFFFF),
                ),
          ),
        ],
      ),
    );
  }
}

/// 竖滑亮度/音量时的顶部胶囊提示条：图标 + 进度条 + 百分比。
class _AdjustHud extends StatelessWidget {
  const _AdjustHud({required this.kind, required this.value});

  final VideoAdjustKind kind;
  final double value;

  @override
  Widget build(BuildContext context) {
    final pct = (value.clamp(0.0, 1.0) * 100).round();
    final glyph = switch (kind) {
      VideoAdjustKind.brightness => HoboGlyphs.brightness,
      VideoAdjustKind.volume =>
        pct == 0 ? HoboGlyphs.volumeOff : HoboGlyphs.volumeOn,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: const ShapeDecoration(
        color: Color(0xB3000000),
        shape: AppShape.full,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          GlyphIcon(glyph, size: 16, color: const Color(0xFFFFFFFF)),
          const SizedBox(width: 10),
          SizedBox(
            width: 84,
            height: 3.5,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const ColoredBox(color: Color(0x4DFFFFFF)),
                  FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: value.clamp(0.0, 1.0).toDouble(),
                    child: const ColoredBox(color: Color(0xFFFFFFFF)),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 36,
            child: Text(
              '$pct%',
              textAlign: TextAlign.right,
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFFFFFFFF),
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 顶栏「亮度与音量」按钮展开的半透明控制面板：方便单手或鼠标精调。
class _DeviceAdjustPanel extends StatelessWidget {
  const _DeviceAdjustPanel({
    required this.brightness,
    required this.volume,
    required this.keepScreenOn,
    required this.onBrightnessChanged,
    required this.onVolumeChanged,
    required this.onToggleMute,
  });

  final double brightness;
  final double volume;
  final bool keepScreenOn;
  final ValueChanged<double> onBrightnessChanged;
  final ValueChanged<double> onVolumeChanged;
  final VoidCallback onToggleMute;

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final panelWidth = (screenWidth - 24).clamp(180.0, 268.0).toDouble();
    final brightPct = (brightness.clamp(0.0, 1.0) * 100).round();
    final volPct = (volume.clamp(0.0, 1.0) * 100).round();
    return Container(
      width: panelWidth,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: ShapeDecoration(
        color: const Color(0xCC111111),
        shape: AppShape.lg.copyWith(
          side: const BorderSide(color: Color(0x26FFFFFF)),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _row(
            context,
            glyph: HoboGlyphs.brightness,
            label: '亮度',
            value: brightness,
            min: 0.01,
            pct: '$brightPct%',
            onChanged: onBrightnessChanged,
          ),
          const SizedBox(height: 6),
          _row(
            context,
            glyph: volPct == 0 ? HoboGlyphs.volumeOff : HoboGlyphs.volumeOn,
            label: volPct == 0 ? '取消静音' : '静音',
            value: volume,
            min: 0.0,
            pct: '$volPct%',
            onIconTap: onToggleMute,
            onChanged: onVolumeChanged,
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              keepScreenOn ? '播放时屏幕常亮已开启 · 也可在画面左右竖滑' : '已暂停，允许自动息屏 · 可在画面左右竖滑',
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(fontSize: 10.5, color: const Color(0x99FFFFFF)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context, {
    required Glyph glyph,
    required String label,
    required double value,
    required double min,
    required String pct,
    required ValueChanged<double> onChanged,
    VoidCallback? onIconTap,
  }) {
    final icon = SizedBox(
      width: 30,
      height: 30,
      child: Center(
        child: GlyphIcon(glyph, size: 18, color: const Color(0xFFFFFFFF)),
      ),
    );
    return Row(
      children: [
        if (onIconTap != null)
          Semantics(
            button: true,
            label: label,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onIconTap,
              child: icon,
            ),
          )
        else
          icon,
        const SizedBox(width: 4),
        Expanded(
          child: _LevelSlider(value: value, min: min, onChanged: onChanged),
        ),
        const SizedBox(width: 6),
        SizedBox(
          width: 34,
          child: Text(
            pct,
            textAlign: TextAlign.right,
            style: AppTextStyle.caption1
                .of(context)
                .copyWith(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: const Color(0xFFFFFFFF),
                ),
          ),
        ),
      ],
    );
  }
}

/// 纯白细滑块：自行接管横向拖动，防止外层跟手返回抢手势。
class _LevelSlider extends StatelessWidget {
  const _LevelSlider({
    required this.value,
    required this.min,
    required this.onChanged,
  });

  final double value;
  final double min;
  final ValueChanged<double> onChanged;

  void _emit(double dx, double width) {
    if (width <= 0) return;
    final ratio = (dx / width).clamp(0.0, 1.0).toDouble();
    onChanged(min + (1.0 - min) * ratio);
  }

  @override
  Widget build(BuildContext context) {
    final ratio = ((value - min) / (1.0 - min)).clamp(0.0, 1.0).toDouble();
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        const height = 28.0;
        const track = 3.5;
        const thumb = 12.0;
        final fill = (width * ratio).clamp(0.0, width).toDouble();
        final thumbLeft = (fill - thumb / 2)
            .clamp(0.0, (width - thumb).clamp(0.0, width))
            .toDouble();
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (d) => _emit(d.localPosition.dx, width),
          onHorizontalDragUpdate: (d) => _emit(d.localPosition.dx, width),
          onHorizontalDragEnd: (_) {},
          onHorizontalDragCancel: () {},
          onTapDown: (d) => _emit(d.localPosition.dx, width),
          child: SizedBox(
            height: height,
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  top: (height - track) / 2,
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
                  top: (height - track) / 2,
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
                  top: (height - thumb) / 2,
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

class _PlayOverlay extends StatelessWidget {
  const _PlayOverlay();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 60,
      height: 60,
      alignment: Alignment.center,
      decoration: const ShapeDecoration(
        color: Color(0x73000000),
        shape: AppShape.full,
      ),
      child: const Padding(
        padding: EdgeInsets.only(left: 4),
        child: GlyphIcon(HoboGlyphs.play, size: 26, color: Color(0xFFFFFFFF)),
      ),
    );
  }
}

/// 底部控制条：一条整宽的进度条 + 一排按钮。
///
/// 进度条单独占一整行（原来是夹在时间文字中间、高 4dp 的一小段），
/// 既给了手指一个像样的落点，也顺手把「点了没反应」修掉：
/// 命中区 32dp、按下立刻跳到对应位置、横向拖动持续跟手。
class _Controls extends StatefulWidget {
  const _Controls({
    required this.controller,
    required this.speed,
    this.boostRate,
    required this.onPickSpeed,
    required this.onToggle,
    required this.onToggleFullscreen,
    required this.fullscreen,
    required this.onScrubChanged,
    this.playlist = false,
    this.onPrevious,
    this.onNext,
  });

  final VideoPlayerController controller;
  final VideoSpeed speed;
  final double? boostRate;
  final VoidCallback onPickSpeed;
  final VoidCallback onToggle;
  final VoidCallback onToggleFullscreen;
  final bool fullscreen;
  final ValueChanged<bool> onScrubChanged;

  /// 这条微博有多个视频：显示上一个 / 下一个，到头的那一侧置灰。
  final bool playlist;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  State<_Controls> createState() => _ControlsState();
}

class _ControlsState extends State<_Controls> {
  /// 同一时刻只发一次 seekTo，后来的目标覆盖前一个。
  /// 拖得快的时候每一帧都 await 一次 seekTo 会把解码器排队排死，
  /// 表现就是「条停了、画面也停了」。
  Duration? _queuedSeek;
  bool _draining = false;

  @override
  void dispose() {
    _draining = false;
    super.dispose();
  }

  void _seek(Duration target) {
    if (!widget.controller.value.isInitialized) return;
    _queuedSeek = target;
    if (_draining) return;
    _draining = true;
    unawaited(_drainSeeks());
  }

  Future<void> _drainSeeks() async {
    while (_queuedSeek != null) {
      if (!mounted) {
        _draining = false;
        return;
      }
      final next = _queuedSeek!;
      _queuedSeek = null;
      try {
        await widget.controller.seekTo(next);
      } on Object {
        break;
      }
    }
    _draining = false;
  }

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    return Container(
      padding: EdgeInsets.fromLTRB(
        // 进度条两端离屏幕边缘留出 20dp：Android 的手势导航会把从屏幕边缘
        // 起手的横向滑动判成「返回」，起点太靠边就会被系统抢走。
        16 + padding.left,
        4,
        16 + padding.right,
        padding.bottom + 10,
      ),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Color(0xB3000000), Color(0x00000000)],
        ),
      ),
      child: ValueListenableBuilder<VideoPlayerValue>(
        valueListenable: widget.controller,
        builder: (context, value, _) {
          final duration = value.duration;
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: VideoSeekBar(
                  position: value.position,
                  duration: duration,
                  onSeek: _seek,
                  onScrubChanged: widget.onScrubChanged,
                ),
              ),
              Row(
                children: [
                  _iconButton(
                    value.isPlaying ? HoboGlyphs.pause : HoboGlyphs.play,
                    value.isPlaying ? '暂停' : '播放',
                    widget.onToggle,
                  ),
                  const SizedBox(width: 2),
                  Text(
                    '${_time(value.position)} / ${_time(duration)}',
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(
                          fontSize: 11.5,
                          color: const Color(0xFFFFFFFF),
                        ),
                  ),
                  const Spacer(),
                  if (widget.playlist) ...[
                    _playlistButton(
                      Glyphs.chevronBack,
                      '上一个视频',
                      widget.onPrevious,
                    ),
                    _playlistButton(
                      Glyphs.chevronForward,
                      '下一个视频',
                      widget.onNext,
                    ),
                    const SizedBox(width: 4),
                  ],
                  _buildSpeedPill(),
                  const SizedBox(width: 6),
                  _iconButton(
                    widget.fullscreen
                        ? HoboGlyphs.fullscreenExit
                        : HoboGlyphs.fullscreen,
                    widget.fullscreen ? '退出全屏' : '全屏',
                    widget.onToggleFullscreen,
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildSpeedPill() {
    return GestureDetector(
      onTap: widget.onPickSpeed,
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 30,
        constraints: const BoxConstraints(minWidth: 46),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          color: widget.boostRate != null
              ? context.colorScheme.primary.withValues(alpha: 0.85)
              : const Color(0x33FFFFFF),
          shape: AppShape.full,
        ),
        child: Text(
          widget.boostRate != null
              ? formatPlaybackRate(widget.boostRate!)
              : widget.speed.label,
          style: AppTextStyle.caption1
              .of(context)
              .copyWith(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: const Color(0xFFFFFFFF),
              ),
        ),
      ),
    );
  }

  Widget _iconButton(Glyph glyph, String label, VoidCallback onTap) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Center(
            child: GlyphIcon(glyph, size: 22, color: const Color(0xFFFFFFFF)),
          ),
        ),
      ),
    );
  }

  /// 上一个 / 下一个：到头的那一侧置灰但仍然占位，避免按钮位置左右跳。
  Widget _playlistButton(Glyph glyph, String label, VoidCallback? onTap) {
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 32,
          height: 40,
          child: Center(
            child: Opacity(
              opacity: onTap == null ? 0.3 : 1,
              child: GlyphIcon(glyph, size: 20, color: const Color(0xFFFFFFFF)),
            ),
          ),
        ),
      ),
    );
  }

  static String _time(Duration duration) {
    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }
}
