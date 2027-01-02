import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../data/cookie_vault.dart';
import '../../data/links.dart';
import '../../data/repo.dart';
import '../../data/system_browser.dart';
import '../routes.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';

/// 应用内网页：站内链接不进系统浏览器，并把本机登录态补进 WebView。
///
/// 顶栏右侧的「用浏览器打开」把当前地址交给系统浏览器，用来应付那些
/// 只能在浏览器里跑完的流程（第三方登录、支付、要求装 App 的下载页）。
///
/// 页面里的非 http(s) 链接（网盘 `bdnetdisk://`、`intent://`、`mailto:` 等）
/// 一律拦下交给系统拉起对应 App —— 不拦会把整页覆盖成
/// `net::ERR_UNKNOWN_URL_SCHEME` 的白页（与 TiebaFrosted 1.4.2 同一套处理）。
class WebPage extends StatefulWidget {
  const WebPage({super.key, required this.url, this.title = '网页'});

  final String url;
  final String title;

  @override
  State<WebPage> createState() => _WebPageState();
}

class _WebPageState extends State<WebPage> {
  WebViewController? _controller;
  int _progress = 0;
  String _title = '';

  /// 用户点到的那个地址。内置网页会自己跳转，复制链接和「用浏览器打开」都得用它，
  /// 不能用 widget.url —— 那是入口，不是当前页。
  late String _currentUrl = widget.url;
  String? _error;

  /// 用户是否主动点过页面：网页 JS 自动唤端（网盘常这么干）失败时静默留在网页，
  /// 只有人主动点的才提示「未安装可打开此链接的应用」。
  bool _userInteracted = false;

  /// 同一条协议短时间内只处理一次：一页里几处都在唤端时不会连弹几个 Intent。
  String? _lastSchemeUrl;
  DateTime? _lastSchemeAt;
  static const _schemeDebounce = Duration(milliseconds: 1200);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _setup());
  }

  Future<void> _setup() async {
    final repo = context.read<Repo>();
    final cookies = repo.session?.cookies ?? const <String, String>{};
    if (cookies.isNotEmpty) await CookieVault.plant(cookies);
    try {
      final controller = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setUserAgent(
          'Mozilla/5.0 (Linux; Android 13; MI 9) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36',
        );
      controller.setNavigationDelegate(
        NavigationDelegate(
          onProgress: (progress) {
            if (mounted) setState(() => _progress = progress);
          },
          onUrlChange: (change) {
            final url = change.url;
            if (url == null || url.isEmpty || !mounted) return;
            // 只记网页地址：自定义协议的请求已经被拦下交给系统了，
            // 让它顶掉当前页会让「复制链接 / 用浏览器打开」指向一个打不开的 scheme。
            final scheme = urlSchemeOf(url);
            if (scheme == 'http' || scheme == 'https') {
              setState(() => _currentUrl = url);
            }
          },
          onPageFinished: (url) async {
            final title = await controller.getTitle() ?? '';
            if (mounted) {
              setState(() {
                _title = title;
                final scheme = urlSchemeOf(url);
                if (scheme == 'http' || scheme == 'https') _currentUrl = url;
              });
            }
          },
          onNavigationRequest: (request) {
            final action = decideWebNavigation(request.url);
            switch (action) {
              case WebNavAction.allow:
                if (request.isMainFrame) {
                  final statusId = weiboStatusId(request.url);
                  if (statusId != null && mounted) {
                    // 内置网页里点到或跳转到单条微博时，直接切到应用内原生详情页。
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (!mounted) return;
                      openStatusById(context, statusId, statusId);
                    });
                    return NavigationDecision.prevent;
                  }
                }
                return NavigationDecision.navigate;
              case WebNavAction.blockSilently:
                return NavigationDecision.prevent;
              case WebNavAction.openExternalScheme:
                // 拦下来之后交给系统；否则这次点击会石沉大海。
                unawaited(_handOffAppScheme(request.url));
                return NavigationDecision.prevent;
            }
          },
          onWebResourceError: (error) {
            if (mounted) setState(() => _error = error.description);
          },
        ),
      );
      await controller.loadRequest(Uri.parse(widget.url));
      if (!mounted) return;
      setState(() => _controller = controller);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  Future<void> _openInBrowser() async {
    final opened = await SystemBrowser.open(_currentUrl);
    if (!mounted) return;
    if (!opened) {
      showHoboToast(context, '没有找到可用的浏览器', level: BannerLevel.error);
    }
  }

  /// 把外部 App 协议交给系统。本机没装对应 App 时：
  /// `intent://` 有 `browser_fallback_url` 就回落到那个网页；用户主动点的再提示一句。
  Future<void> _handOffAppScheme(String url) async {
    final now = DateTime.now();
    if (_lastSchemeUrl == url &&
        _lastSchemeAt != null &&
        now.difference(_lastSchemeAt!) < _schemeDebounce) {
      return;
    }
    _lastSchemeUrl = url;
    _lastSchemeAt = now;
    final userTriggered = _userInteracted;
    final opened = await SystemBrowser.open(url);
    if (opened || !mounted) return;
    final fallback = extractIntentFallbackUrl(url);
    final controller = _controller;
    if (fallback != null && fallback != _currentUrl && controller != null) {
      unawaited(controller.loadRequest(Uri.parse(fallback)));
      return;
    }
    if (userTriggered) {
      showHoboToast(
        context,
        '未安装可打开此链接的应用',
        level: BannerLevel.warning,
      );
    }
  }

  Future<void> _copyLink() async {
    await Clipboard.setData(ClipboardData(text: _currentUrl));
    if (mounted) showHoboToast(context, '链接已复制');
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return HoboPage(
      title: _title.isNotEmpty ? _title : widget.title,
      leading: const HoboBackButton(),
      actions: [
        IconButton(
          onPressed: _copyLink,
          tooltip: '复制链接',
          icon: const GlyphIcon(HoboGlyphs.link, size: 20),
        ),
        IconButton(
          onPressed: controller == null ? null : _openInBrowser,
          tooltip: '用浏览器打开',
          icon: const GlyphIcon(HoboGlyphs.openExternal, size: 20),
        ),
        IconButton(
          onPressed: () => controller?.reload(),
          tooltip: '刷新',
          icon: const GlyphIcon(HoboGlyphs.refresh, size: 20),
        ),
      ],
      // `HoboPage` 的顶栏浮在 body 上方：WebView 与加载进度条必须让出 `appBarInset`，
      // 否则网页顶部导航与正文会被顶栏挡住（与 login_page.dart 一致）。
      body: AppBarClearance(
        child: Column(
          children: [
            if (_progress > 0 && _progress < 100)
              LinearProgressIndicator(value: _progress / 100),
            Expanded(
              child: Stack(
                children: [
                  if (controller != null)
                    Positioned.fill(
                      child: Listener(
                        onPointerDown: (_) => _userInteracted = true,
                        child: WebViewWidget(controller: controller),
                      ),
                    )
                  else if (_error != null)
                    Positioned.fill(
                      child: HoboEmpty(
                        title: '网页打不开',
                        message: _error,
                        action: TextButton(
                          onPressed: () {
                            setState(() => _error = null);
                            _setup();
                          },
                          child: const Text('重试'),
                        ),
                      ),
                    )
                  else
                    const Positioned.fill(
                      child: HoboLoading(label: '正在加载网页…'),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
