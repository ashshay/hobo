import 'package:flutter/services.dart';

/// 启动意图或桌面快捷方式动作。
enum LaunchActionKind { link, compose, hotSearch, search }

class LaunchAction {
  const LaunchAction(this.kind, [this.value = '']);

  final LaunchActionKind kind;
  final String value;

  @override
  bool operator ==(Object other) =>
      other is LaunchAction && other.kind == kind && other.value == value;

  @override
  int get hashCode => Object.hash(kind, value);

  @override
  String toString() => 'LaunchAction($kind, $value)';
}

/// 可直接由 Android Deep Link 接管的微博域名。
const Set<String> deepLinkWeiboHosts = {
  'weibo.com',
  'www.weibo.com',
  'm.weibo.cn',
  'weibo.cn',
};

/// 剪贴板链接识别额外支持的短链与视频域名。
const Set<String> clipboardWeiboHosts = {
  ...deepLinkWeiboHosts,
  't.cn',
  'video.weibo.com',
  'h5.video.weibo.com',
  'card.weibo.com',
};

/// 解析原生通道下发的启动动作 Map。
LaunchAction? parseLaunchAction(Object? raw) {
  if (raw is! Map) return null;
  final type = raw['type']?.toString().trim() ?? '';
  if (type == 'link') {
    final url = raw['url']?.toString().trim() ?? '';
    return isSupportedWeiboDeepLink(url)
        ? LaunchAction(LaunchActionKind.link, url)
        : null;
  }
  if (type == 'shortcut') {
    final id = raw['id']?.toString().trim() ?? '';
    return switch (id) {
      'compose' => const LaunchAction(LaunchActionKind.compose),
      'hot_search' => const LaunchAction(LaunchActionKind.hotSearch),
      'search' => const LaunchAction(LaunchActionKind.search),
      _ => null,
    };
  }
  return null;
}

/// 校验是否为可接管的微博 `http(s)` 深链。
bool isSupportedWeiboDeepLink(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return false;
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return false;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return false;
  final host = uri.host.toLowerCase();
  return deepLinkWeiboHosts.contains(host);
}

final RegExp _clipboardUrlPattern = RegExp(
  r"(?:https?://|sinaweibo://)[A-Za-z0-9\-._~:/?#\[\]@!$&'()*+,;=%]+",
  caseSensitive: false,
);

const String _trailingPunctuation = '.,;:!?)]}）】》。，；！？、"\'';

String _stripTrailingPunctuation(String raw) {
  var end = raw.length;
  while (end > 0 && _trailingPunctuation.contains(raw[end - 1])) {
    end--;
  }
  return raw.substring(0, end);
}

/// 从剪贴板文本里提取首个微博链接（支持 `weibo.com`/`m.weibo.cn`/`weibo.cn`/`t.cn`/`sinaweibo://`）。
String? extractWeiboLinkFromClipboard(String? text) {
  if (text == null || text.trim().isEmpty) return null;
  for (final match in _clipboardUrlPattern.allMatches(text)) {
    final candidate = _stripTrailingPunctuation(match.group(0) ?? '');
    if (candidate.isEmpty) continue;
    final lower = candidate.toLowerCase();
    if (lower.startsWith('sinaweibo://')) return candidate;
    final uri = Uri.tryParse(candidate);
    if (uri == null) continue;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') continue;
    final host = uri.host.toLowerCase();
    if (clipboardWeiboHosts.contains(host)) return candidate;
  }
  return null;
}

/// 剪贴板链接去重器：同一条链接只提示一次，避免切回前台反复弹横幅。
class ClipboardLinkTracker {
  String? _lastPrompted;

  bool shouldPrompt(String? url) {
    final clean = url?.trim() ?? '';
    if (clean.isEmpty || clean == _lastPrompted) return false;
    _lastPrompted = clean;
    return true;
  }

  void reset() => _lastPrompted = null;
}

/// 与 Android `MainActivity` 的 `hobo/launch` 通道通信，接收深链与桌面快捷方式入口。
abstract final class LaunchBridge {
  static const MethodChannel channel = MethodChannel('hobo/launch');

  static void attach(void Function(LaunchAction action) onAction) {
    channel.setMethodCallHandler((call) async {
      if (call.method == 'onAction') {
        final action = parseLaunchAction(call.arguments);
        if (action != null) onAction(action);
      }
    });
  }

  static void detach() {
    channel.setMethodCallHandler(null);
  }

  static Future<LaunchAction?> consumeInitialAction() async {
    try {
      final raw = await channel.invokeMethod<dynamic>('getInitialAction');
      return parseLaunchAction(raw);
    } on Object {
      return null;
    }
  }
}
