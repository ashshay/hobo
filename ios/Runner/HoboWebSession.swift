import Flutter
import WebKit

/// `hobo/cookies`：与 Android `MainActivity.kt` 的 CookieManager 通道一一对应。
///
/// 登录 WebView、内置网页与 App 共用 `WKWebsiteDataStore.default()`，所以网页登录
/// 写下的 SUB / SUBP / ALF 等凭据能被原生侧读出并落盘；添加账号、切号、退出时
/// 也是在这里清理旧账号的微博 Cookie 再写回目标账号。
@MainActor
final class HoboWebSession {
  private struct CookieTarget {
    let url: URL
    let domainKey: String
  }

  /// 与 Android `cookieUrls` 保持同样的三个逻辑域与顺序。
  private static let targets: [CookieTarget] = [
    CookieTarget(
      url: URL(string: "https://m.weibo.cn/")!,
      domainKey: ".weibo.cn"
    ),
    CookieTarget(
      url: URL(string: "https://weibo.com/")!,
      domainKey: ".weibo.com"
    ),
    CookieTarget(
      url: URL(string: "https://passport.weibo.cn/")!,
      domainKey: "passport.weibo.cn"
    ),
  ]

  private let dataStore = WKWebsiteDataStore.default()
  private var pendingOperation: Task<Void, Never>?

  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "hobo/cookies",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      // 登录、切号、退出可能几乎同时发起多个 Cookie 操作；按到达顺序串行执行，
      // 避免「清空」和「写入」交错把新账号的 Cookie 又删掉。
      let previous = self.pendingOperation
      self.pendingOperation = Task {
        await previous?.value
        await self.handle(call, result: result)
      }
    }
  }

  private func handle(
    _ call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) async {
    let arguments = call.arguments as? [String: Any]
    switch call.method {
    case "read":
      result(await readDomains())
    case "inject":
      let cookies = arguments?["cookies"] as? [String: String] ?? [:]
      await replace(with: cookies)
      result(nil)
    case "plant":
      let cookies = arguments?["cookies"] as? [String: String] ?? [:]
      await plant(cookies)
      result(nil)
    case "clear":
      await clear()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// 读出三个 URL 各自匹配的 Cookie，按逻辑域分组，组内一行一条 `name=value`。
  private func readDomains() async -> [String: String] {
    let stored = await dataStore.httpCookieStore.allCookies()
    var out: [String: String] = [:]
    for target in Self.targets {
      let matched = Self.matchingCookies(stored, for: target.url)
      if matched.isEmpty { continue }
      out[target.domainKey] = matched
        .map { "\($0.name)=\($0.value)" }
        .joined(separator: "\n")
    }
    return out
  }

  /// 整表替换：先清掉旧账号的微博域 Cookie / WebStorage，再补入目标账号。
  private func replace(with cookies: [String: String]) async {
    await clear()
    if !cookies.isEmpty {
      await plant(cookies)
    }
  }

  private func plant(_ cookies: [String: String]) async {
    guard !cookies.isEmpty else { return }
    let store = dataStore.httpCookieStore
    for (domain, value) in cookies {
      let targetURL = Self.cookieTargetURL(for: domain)
      var lines = value
        .split(whereSeparator: \.isNewline)
        .map { String($0).trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
      if lines.isEmpty {
        let single = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if !single.isEmpty {
          lines = [single]
        }
      }
      for line in lines {
        guard let cookie = Self.makeCookie(
          line: line,
          domain: domain,
          targetURL: targetURL
        ) else {
          continue
        }
        await store.setCookie(cookie)
      }
    }
  }

  /// 与 Kotlin `cookieTargetUrl` 一致：支持直接存 URL，或 `.weibo.cn` 这类域名。
  private static func cookieTargetURL(for domain: String) -> URL {
    let trimmed = domain.trimmingCharacters(in: .whitespacesAndNewlines)
    if let url = URL(string: trimmed),
      let scheme = url.scheme?.lowercased(),
      scheme == "http" || scheme == "https",
      let host = url.host, !host.isEmpty
    {
      return url
    }
    let host = String(trimmed.drop(while: { $0 == "." }))
    if host.isEmpty {
      return URL(string: "https://m.weibo.cn/")!
    }
    return URL(string: "https://\(host)/") ?? URL(string: "https://m.weibo.cn/")!
  }

  /// 与 Kotlin `formatCookieLine` 一致：缺省时补 `Domain`（仅宽域）与 `Path=/`，
  /// 再交给 `HTTPCookie` 解析 Set-Cookie 属性，保留 Expires / Max-Age / HttpOnly 等。
  private static func makeCookie(
    line: String,
    domain: String,
    targetURL: URL
  ) -> HTTPCookie? {
    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.contains("=") else { return nil }
    let lower = trimmed.lowercased()
    var formatted = trimmed
    let cleanDomain = domain.trimmingCharacters(in: .whitespacesAndNewlines)
    if !lower.contains("; domain=")
      && !lower.contains(";domain=")
      && cleanDomain.hasPrefix(".")
    {
      formatted += "; Domain=\(cleanDomain)"
    }
    if !lower.contains("; path=") && !lower.contains(";path=") {
      formatted += "; Path=/"
    }
    return HTTPCookie.cookies(
      withResponseHeaderFields: ["Set-Cookie": formatted],
      for: targetURL
    ).first
  }

  /// 只清微博 / 新浪系的 Cookie 与站点数据，不误删 WKWebView 里其它域的数据。
  private func clear() async {
    let cookieStore = dataStore.httpCookieStore
    let stored = await cookieStore.allCookies()
    for cookie in stored where Self.isWeiboDomain(cookie.domain) {
      await cookieStore.deleteCookie(cookie)
    }
    let dataTypes = WKWebsiteDataStore.allWebsiteDataTypes()
    let records = await dataStore.dataRecords(ofTypes: dataTypes)
    let targets = records.filter {
      Self.isWeiboDomain($0.displayName.lowercased())
    }
    if !targets.isEmpty {
      await dataStore.removeData(ofTypes: dataTypes, for: targets)
    }
  }

  /// 按 URL 匹配 Cookie：域名、路径、过期时间都参与；宽域在前、更具体的域与更长路径
  /// 在后，同名项后者覆盖前者（对应 Android `CookieManager.getCookie(url)` 的语义）。
  static func matchingCookies(
    _ cookies: [HTTPCookie],
    for url: URL
  ) -> [HTTPCookie] {
    guard let host = url.host?.lowercased(), !host.isEmpty else { return [] }
    let rawPath = url.path
    let path = rawPath.isEmpty ? "/" : rawPath
    let now = Date()
    let applicable = cookies.filter { cookie in
      guard !cookie.name.isEmpty, !cookie.value.isEmpty else { return false }
      let domain = cookie.domain.lowercased()
      let isDomainCookie = domain.hasPrefix(".")
      let plainDomain = isDomainCookie ? String(domain.dropFirst()) : domain
      guard isWeiboDomain(plainDomain) else { return false }
      let domainMatches = host == plainDomain
        || (isDomainCookie && host.hasSuffix(domain))
      let cookiePath = cookie.path.isEmpty ? "/" : cookie.path
      let pathPrefix = cookiePath.hasSuffix("/")
        ? cookiePath
        : cookiePath + "/"
      let pathMatches = path == cookiePath || path.hasPrefix(pathPrefix)
      let alive = (cookie.expiresDate ?? .distantFuture) > now
      return domainMatches && pathMatches && alive
    }.sorted { first, second in
      priority(for: first) < priority(for: second)
    }

    var merged: [String: HTTPCookie] = [:]
    for cookie in applicable {
      merged[cookie.name] = cookie
    }
    return merged.values.sorted { $0.name < $1.name }
  }

  private static func priority(for cookie: HTTPCookie) -> (Int, Int, Int) {
    let domain = cookie.domain.lowercased()
    let isDomainCookie = domain.hasPrefix(".")
    let plain = isDomainCookie ? String(domain.dropFirst()) : domain
    return (plain.count, isDomainCookie ? 0 : 1, cookie.path.count)
  }

  static func isWeiboDomain(_ domain: String) -> Bool {
    let bare = domain
      .lowercased()
      .trimmingCharacters(in: CharacterSet(charactersIn: "."))
    guard !bare.isEmpty else { return false }
    for base in ["weibo.cn", "weibo.com", "weibo.com.cn", "sina.cn", "sina.com.cn", "sinaweibo.com"] {
      if bare == base || bare.hasSuffix(".\(base)") {
        return true
      }
    }
    return false
  }
}
