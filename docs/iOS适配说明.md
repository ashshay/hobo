# Hobo iOS 适配说明

> 基线：`v1.20.0+40`（已随 GitHub Release 发布）。
> 本机为 Windows，Dart 侧改动已通过 `flutter analyze` 与自动化测试；iOS 工程与 Swift 原生代码由 GitHub Actions（macOS + Xcode）编译并打包。**没有 iOS 真机或模拟器上的交互实测**，真机表现以安装后的实际使用反馈为准。

## 1. 做了什么

| 层 | 文件 | 说明 |
| --- | --- | --- |
| Dart 平台判定 | `lib/platform_support.dart` | 用 `defaultTargetPlatform` 判定呈现/网络策略（测试可覆盖为 iOS），用 `Platform.isAndroid/isIOS` 做原生通道门禁 |
| iOS 工程 | `ios/Runner.xcodeproj`、`ios/Runner/Info.plist`、`ios/Runner/Assets.xcassets` | 由 `flutter create --platforms=ios` 生成后配置：Bundle ID `com.hobo.app`、最低 iOS 15.0、Swift Package Manager、iPhone + iPad、竖屏与横屏、Hobo 应用图标与启动图 |
| Cookie 桥接 | `ios/Runner/HoboWebSession.swift` | `hobo/cookies`：`read` / `inject` / `plant` / `clear`，与 `MainActivity.kt` 的 CookieManager 通道同契约 |
| 原生网络 | `ios/Runner/HoboNativeHttp.swift`、`lib/data/native_http.dart` | `hobo/http`：Dio 的 `HoboNativeHttpAdapter` 走系统 `URLSession`；支持请求头透传、multipart 请求体、重定向轨迹、取消、结构化错误映射、原始 Set-Cookie 属性 |
| 相册保存 | `ios/Runner/HoboMediaSaver.swift` | `hobo/media`：`saveImage` / `saveVideo` / `saveLivePhoto` 走 PhotoKit |
| 系统浏览器 | `ios/Runner/HoboBrowser.swift` | `hobo/browser`：`openUrl` 走 `UIApplication.open` |
| 注册入口 | `ios/Runner/AppDelegate.swift` | 在 `didInitializeImplicitFlutterEngine` 里注册插件与上述四个 `FlutterMethodChannel` |
| 流水线 | `.github/workflows/ios.yml` | macOS 上构建未签名 IPA、上传 Artifact，打 `v*` tag 时作为附件追加到现有 Release |
| 回归测试 | `test/ios_native_http_test.dart`、`test/ios_update_test.dart` | 原生网络适配器（8 条）与 iOS 更新/弹窗（4 条） |

## 2. 原生通道对照

### `hobo/cookies`（`HoboWebSession.swift`）

- 数据源与登录 WebView 同一个 `WKWebsiteDataStore.default()`，网页登录后能读到最新 Cookie。
- `read` 返回与 Android 相同的三个逻辑域键：`.weibo.cn`、`.weibo.com`、`passport.weibo.cn`；组内一行一条 `name=value`。
- `plant` 按 Android `cookieTargetUrl` / `formatCookieLine` 的规则解析：支持 domain 或完整 URL、补 `Domain`（仅宽域）与 `Path=/`、保留 `Expires` / `Max-Age` / `HttpOnly` 等属性。
- `inject` = 先清旧账号的微博/新浪系 Cookie 与 WebStorage，再 `plant` 新表。
- `clear` 只清理微博/新浪域（`weibo.cn`、`weibo.com`、`weibo.com.cn`、`sina.cn`、`sina.com.cn`、`sinaweibo.com`）的 Cookie 与站点数据，不影响 WebView 内其它域。
- 同一 host/path 下同名 Cookie 按「宽域在前、具体域与长路径在后」覆盖；已过期或空值不读出，与 Kotlin 侧语义一致。
- 所有操作通过 `Task` 队列串行，避免登录/切号/退出并发时「清空」与「写入」交错。

### `hobo/http`（`HoboNativeHttp.swift` + `native_http.dart`）

- 使用 `URLSessionConfiguration.ephemeral`，`httpShouldHandleCookies = false`、无 Cookie 存储、无 URL 缓存；Cookie 完全由请求头手动携带，避免系统 Cookie 存储串号或改写签名头。
- 请求参数：`id`、`method`、`url`、`headers`、`body`（`Uint8List`）、`timeoutMs`、`followRedirects`、`maxRedirects`；响应：`statusCode`、`reasonPhrase`、`headers`、`body`、`isRedirect`、`redirects`；`cancel` 按 `id` 取消任务。
- `URLSession` 透明解压后修正 `content-length`；`Set-Cookie` 按独立行返回，拆分时不会误切 `Expires=Wed, 21 Oct ...` 里的逗号，Dart 侧 `CookieVault.absorb` 能拿到 `Domain` / `Max-Age` 等属性。
- Dart 侧在 iOS 上替换 Dio 的适配器；Android/桌面仍走原来的 `IOHttpClientAdapter`，行为不变。
- 覆盖范围：
  - `lib/data/api.dart` 的三个 Dio 实例（普通、防重定向、视频预检/图片/视频下载/上传都经它们）；
  - `lib/data/image_disk_cache.dart` 的 `HoboNetworkImage`（信息流、评论图、表情、头像、看图页原图与尺寸探测）；
  - `lib/data/update.dart` 的 GitHub Releases 请求（保留 ETag / If-None-Match / 304 逻辑）。
- 结构化错误码：`timeout`、`cancelled`、`data_not_allowed`、`not_connected`、`dns_error`、`bad_certificate`、`ats_blocked`、`connection_error`，Dart 映射到对应的 `DioExceptionType`。
- 原生通道缺失（测试环境或回退）时，适配器会回退到 `IOHttpClientAdapter` 并重放请求体。

### `hobo/media`（`HoboMediaSaver.swift`）

- 首次写入弹系统「仅添加照片」授权；拒绝时回 `permission_denied`，由现有 UI 显示保存失败。
- `saveImage`：把原始图片字节作为 `.photo` 资源写入，保留原始格式（含 GIF 动图）。
- `saveVideo`：`PHAssetChangeRequest.creationRequestForAssetFromVideo` 写入 `.video` 资源。
- `saveLivePhoto`：用 `PHAssetCreationRequest` 同时写入 `.photo` 与 `.pairedVideo`，生成系统原生 Live Photo（不是 Android 的 Motion Photo 封装）。
- 只有 `performChanges` 完成后才回传 Dart，确保 Dart 删除临时视频前 PhotoKit 已取走文件。

### `hobo/browser`（`HoboBrowser.swift`）

- `http(s)`、`mailto:`、`tel:` 及第三方 App 自定义协议交给 `UIApplication.shared.open`，结果回传 `bool`。
- `file` / `content` / `javascript` / `data` / `blob` / `about` / `chrome` 被拒绝。
- `intent://` 是 Android 专属格式，iOS 直接返回 `false`；`web_page.dart` 现有的 `_handOffAppScheme` 会提取 `browser_fallback_url` 在 WebView 里继续打开，没有 fallback 时按原逻辑提示。

### `hobo/icon`

- iOS 不实现该通道，也不在设置页显示「应用图标」：iOS 桌面图标由系统统一裁切，不能像 Android `activity-alias` 那样切换圆角/圆形。
- 应用内关于页、设置行仍用 `HoboAppIcon` 显示方图图标。

## 3. Dart 侧平台分支

| 位置 | iOS 行为 |
| --- | --- |
| `lib/data/cookie_vault.dart` | `inject` / `plant` / `readDomains` / `clearWebViewCookies` 允许在 iOS 上调用 `hobo/cookies` |
| `lib/data/system_browser.dart` | iOS 允许调用 `hobo/browser` |
| `lib/app.dart` | 系统壁纸 Monet 取色只在真实 Android 上调用，iOS 直接使用默认强调色 |
| `lib/main.dart` | 图片内存缓存上限 iOS 为 96 MB（Android 仍 150 MB），降低 jetsam 风险 |
| `lib/ui/pages/settings_page.dart` | 隐藏「应用图标」与「退出前二次确认」；强调色默认档文案改为「默认强调色」；GitHub 发布页副标题改为 iOS 安装方式 |
| `lib/ui/pages/video_page.dart` | 全屏时 iOS 用 `SystemUiMode.manual` + 空 overlays 隐藏状态栏与 Home 指示条，退出全屏恢复；Android 仍用 immersiveSticky / edgeToEdge |
| `lib/ui/pages/image_viewer_page.dart` | 原图与尺寸探测改用 `HoboNetworkImage`，统一走原生网络与磁盘缓存 |
| `lib/ui/shell.dart` | 根返回不主动调用 `SystemNavigator.pop()`；iOS 不承诺「返回键退出确认」 |
| `lib/data/update.dart` | iOS 只匹配 `.ipa` 附件（没有则为空，不显示 Android APK 大小）；更新检查走 `hobo/http`；保留 6 小时缓存与 ETag 逻辑 |
| `lib/ui/widgets/update_dialog.dart` | iOS 按钮改为「前往发布页」，并提示不在应用内安装、未签名 IPA 需自签 |

## 4. 工程配置

- **Bundle ID**：主目标 `com.hobo.app`（与 Android `applicationId` 一致），测试目标 `com.hobo.app.RunnerTests`。
- **部署版本**：`IPHONEOS_DEPLOYMENT_TARGET = 15.0`（Flutter 3.47.6 模板）。
- **设备族**：`TARGETED_DEVICE_FAMILY = "1,2"`，支持 iPhone 与 iPad；hobo 的平板模式（侧栏/双栏/三态开关）在 iPad 上仍可用。
- **方向**：iPhone 竖屏 + 左右横屏（横屏视频全屏需要），iPad 四方向。
- **构建系统**：Swift Package Manager（模板自带本地 `FlutterGeneratedPluginSwiftPackage`，没有 Podfile）；需要 Xcode 26 以上（`video_player_avfoundation 2.12` 使用 iOS 26 SDK 的 Swift 6.2 接口）。
- **Info.plist 权限文案**：
  - `NSPhotoLibraryUsageDescription`：从相册选择图片，用于发微博、回复、设置自定义背景与个人页头图；
  - `NSPhotoLibraryAddUsageDescription`：将图片、实况图和视频保存到相册。
- **ATS**：`NSAllowsArbitraryLoads = true`，兼容微博/第三方页面及 CDN 的旧 `http://` 链接（与 TiebaFrosted 真机修复一致）；若后续收紧 ATS，需要先确认所有外链与媒体走 https。
- **应用图标**：从 `assets/icon/hobo_icon.png`（512×512 RGB）生成 `AppIcon.appiconset` 全部 19 个尺寸，全部 RGB 无 alpha；1024 图标由 512 源图 Lanczos 放大，若后续拿到更大源图建议替换重导。
- **启动图**：品牌红 `#EA3E4A` 背景 + 居中 Hobo 图标（1x/2x/3x：160/320/480）。

## 5. 更新与分发

- **不在 iOS 应用内下载安装**：更新检查只负责提示新版本并打开 GitHub Release 页；用户需从 Release 获取未签名 IPA 后自行签名安装（Sideloadly / AltStore / TrollStore 等）。
- 正式发布的 Release 若附带 `*.ipa`，iOS 弹窗会显示 IPA 大小；只有 APK 时只显示版本与说明，不显示 Android 安装包大小。
- CI 工作流：
  - 触发：推送到 `ios` 分支、推送 `v*` tag、`workflow_dispatch`；
  - 运行环境：`macos-15`，挑选机器上最高 Xcode 26，Flutter `3.47.6`；
  - 先跑 `test/ios_native_http_test.dart`、`test/ios_update_test.dart`、`test/update_check_test.dart`；
  - `flutter build ios --release --no-codesign` → 打包 `Hobo-<version>-unsigned.ipa` + `.sha256`；
  - Artifact 名 `Hobo-iOS-unsigned`，保留 30 天；
  - tag 触发时若 Release 已存在，不覆盖原有多平台说明，只追加 IPA 附件。
- 未配置 Apple Developer Team / 描述文件 / App Store Connect 上传，CI 只出未签名包。

## 6. 本地 / CI 验证

### 本机（Windows）已验证

```powershell
cd D:\coding\repos\hobo
$env:Path = "D:\tools\flutter\bin;" + $env:Path
flutter pub get
flutter analyze
flutter test test\ios_native_http_test.dart test\ios_update_test.dart
flutter test
```

- 新增 iOS 测试 12/12 通过（原生网络适配器 8 条 + iOS 更新/弹窗 4 条）。
- 全量 `flutter test`：**348 项通过、1 项失败**；失败项 `test/comment_pics_render_test.dart` 是**改造前就存在**的：依赖 `tool/check_comment_pics.dart` 抓取的实时 hotflow 数据，Windows 本机 fixture 为空，与 iOS 改动无关。
- `flutter analyze`：0 error / 0 warning，仅剩 17 条既有 info 级提示（均不在本次新增/改动的 iOS 逻辑中）。

### 需要 macOS + Xcode / 真机完成

- [ ] GitHub Actions 首次成功构建 IPA（Swift 文件已加入 Runner target；若编译报错按日志修正）。
- [ ] 模拟器/真机启动进首页，检查主题、底栏液态玻璃与自定义背景在 Impeller 下的渲染（iOS 只能用 Impeller，无法像 Android debug 回退 Skia）。
- [ ] 网页登录、粘贴 Cookie 登录、添加账号、切号、退出后重新登录均正常。
- [ ] 发微博/评论/点赞/收藏/上传图片走 `hobo/http` 在 Wi-Fi、蜂窝、代理环境下正常。
- [ ] 信息流、评论区、看图页图片加载与缓存；更新检查能拉 GitHub Releases。
- [ ] 保存普通图片、GIF、视频、实况图/实况视频；相册权限拒绝后提示正常且不崩。
- [ ] 内置网页「用浏览器打开」、第三方 App scheme（如 `bdnetdisk://`）与 `intent://` fallback。
- [ ] 横屏视频全屏旋转、状态栏/Home 指示条隐藏与恢复，退出页面后方向还原。
- [ ] iPad 竖/横屏、平板模式三态、分屏/旋转后的布局。
- [ ] 杀进程重启后登录态/草稿/历史保留；长时间滚动内存稳定；大视频保存不触发 jetsam。

## 7. 已知限制 / 后续可优化

1. **大视频保存内存峰值**：`Api.downloadToFile` 目前复用 `hobo/http` 的 `request`（`URLSession.dataTask`），整个响应体会先进入原生内存再经 MethodChannel 回 Dart；实况短视频没问题，但保存很大的视频可能占内存。后续可在 `HoboNativeHttp.swift` 增加 `URLSessionDownloadTask` 流式落盘方法，单独给视频保存/预下载用。
2. **未做 iOS 动态图标**：iOS 由系统裁切桌面图标，不提供 Android 的圆角/圆形切换。
3. **通知**：现有通知中心与前台横幅是 Flutter 内自绘 + 定时拉取，不依赖本地推送插件；iOS 锁屏/后台系统通知未新增。
4. **深链**：Android 清单本身没有注册微博深链，iOS 也未新增 URL Scheme；站内链接继续走应用内解析/内置网页。
5. **签名与上架**：未配置签名 Team、设备描述文件与 App Store 元数据，仅产出未签名 IPA；自签安装与 TestFlight/上架需另行配置。
6. **ATS 放开**：`NSAllowsArbitraryLoads` 是兼容性取向；上架审核若被问询需要给出外部网页/媒体 http 兼容理由，或后续逐步收紧。

## 8. 安装未签名 IPA

CI 产物为未签名包，不能直接双击装进 iPhone：

- Sideloadly / AltStore：用 Apple ID 免费证书签名，7 天有效，最多 3 个 App；
- TrollStore（支持的系统版本）：直接安装，无有效期限制；
- 自有开发者证书：用描述文件重签后通过 Xcode Devices 或 `ios-deploy` 安装。
