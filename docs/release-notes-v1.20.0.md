# Hobo 1.20.0

这一版是 Hobo 首个 iOS 版本：在原有 Android 客户端基础上补齐 iOS 平台工程、原生桥接与无签名 IPA 流水线，同时修复两端共同的「放一段时间后掉登录」问题。Android 与 iOS 共用同一套 Dart 业务与协议代码。

## 安装

| 文件 | 平台 / 适用 |
| --- | --- |
| `hobo-1.20.0-universal.apk` | Android 7.0+（arm64-v8a / armeabi-v7a / x86_64） |
| `Hobo-1.20.0-40-unsigned.ipa` | iPhone / iPad，iOS 15.0+（arm64，**未签名**） |

- 应用名 **Hobo**，包名 / Bundle ID `com.hobo.app`，`versionName=1.20.0`、`versionCode=40`
- Android：minSdk 24 / targetSdk 36，**使用 debug 签名**，仅供测试与自装；可直接覆盖 1.19.7 安装（versionCode 39 → 40），登录态与设置保留
- iOS：`CFBundleShortVersionString=1.20.0`、`CFBundleVersion=40`，支持 iPhone 与 iPad，**未签名、未上架 App Store**

```powershell
adb install -r hobo-1.20.0-universal.apk
```

iOS 未签名 IPA 需自行签名后安装：

- Sideloadly / AltStore：用 Apple ID 免费证书签名（7 天有效）；
- TrollStore（系统版本支持时）：可直接安装；
- 自有开发者证书：重签后用 Xcode Devices 或 `ios-deploy` 安装。

## 重点更新

### 1. 新增 iOS 版

- 新增 `ios/` Flutter 工程：Swift Package Manager 构建，Bundle ID `com.hobo.app`，最低 iOS 15.0，iPhone / iPad 通用；配套 Hobo 应用图标与品牌启动图。
- 原生桥接（Swift）：
  - `hobo/cookies`：与 `WKWebView` 共用 `WKWebsiteDataStore.default()`，支持网页登录读 Cookie、多域注入 / 补种 / 清理，切号与退出时同步；按域 / 路径 / 过期时间匹配，宽域在前、具体域与长路径覆盖。
  - `hobo/http`：Dio 在 iOS 上改走系统 `URLSession`，与 WebView 共用系统网络栈（代理 / PAC、国行无线数据授权、IPv6 / NAT64、系统证书库）；支持请求头透传、multipart、重定向轨迹、取消与结构化错误映射。
  - `hobo/media`：走 PhotoKit 保存图片、GIF、视频与原生 Live Photo（`.photo` + `.pairedVideo`）；首次保存弹相册写入授权。
  - `hobo/browser`：系统外链交给 `UIApplication.open`；`intent://` 由现有 Dart fallback 处理。
- 接口、图片加载（含看图页原图与尺寸探测）、更新检查在 iOS 上统一走原生网络；iOS 图片内存缓存降为 96 MB。
- 更新弹窗 iOS 文案改为「前往发布页」，按平台只匹配对应安装包附件；iOS 不在应用内下载安装。
- iOS 不显示 Android 专属的「应用图标」圆角 / 圆形切换与「退出前二次确认」；视频全屏改用 iOS 可用的系统 UI 隐藏 / 恢复方式。
- GitHub Actions 新增 `iOS IPA` 流水线：macOS + Xcode 26 构建未签名 IPA、上传 Artifact，打 `v*` tag 时追加到对应 Release。

### 2. 修复：放一段时间后掉登录（Android / iOS）

根因不是 `SUB` 本身到期，而是网页会话心跳续期基本没有真正跑起来：

- 原来 `refreshSessionIfStale()` 只在 `main()` 冷启动时调用一次。iOS 退到后台只是挂起 App、不会重新执行 `main()`；Android 后台常驻的机器同样不会重跑，挂几天再回来中间一次网页续期都没有。
- 原来用 `savedAt` 判断心跳是否到期，但每次收到任何 `Set-Cookie` 都会刷新它。微博接口每次响应都会滚动下发 `_T_WM`、`XSRF-TOKEN`、`mweibo_short_token` 这类短期 Cookie，导致 `savedAt` 几乎总是刚更新过，心跳总被跳过。
- 服务端网页会话长期不续期会过期；之后响应里 `Set-Cookie` 删除 `SUB`，客户端按未登录处理，表现就是掉登录。

修复：

- `Session` 新增独立的 `heartbeatAt` 并持久化到 `session.json`，不再与 `savedAt` 混用；短期 Cookie 怎么滚都不会推迟心跳。
- 除冷启动外，应用回到前台（`HoboShell` 生命周期）与前台期间（每小时检查，实际约 6 小时一次）都会检查并按需访问 `m.weibo.cn` 首页，让服务端重新下发 `SUB` / `SUBP`；从后台长时间挂起回来会立刻补一次。
- 心跳并发调用合并为单请求；失败不崩溃、不提前记成功时间，5 分钟退避后由下次前台恢复 / 定时检查重试；成功时若响应已滚动下发新 Cookie，先收下新 Cookie 再记录心跳时间。
- 会话 Cookie 注入 WebView 按表内容去重，避免冷启动与首次前台恢复并发时重复清空 / 重建 CookieManager；登录、切号、退出、进入纯本地模式会重置相关状态。

### 3. 兼容与平台差异

- Android 的 Dio / 图片加载 / 保存相册 / 系统浏览器 / 应用图标切换保持原实现；未改动的平台路径行为不变。
- 壁纸 Monet 取色只在 Android 12+ 生效，iOS 使用默认强调色。
- iOS 版为未签名首次发布，交互流程没有在真机上做完整人工走查；如遇问题欢迎带设备型号、系统版本与复现步骤反馈。

## 验证

- `flutter analyze`：0 error / 0 warning（仅剩既有 info 级提示）
- `flutter test`：353 项通过；既有 `comment_pics_render_test.dart` 因缺少本机 `build/hotflow-*.json` 样本仍失败，与本次改动无关
- 新增 `test/ios_native_http_test.dart`（8 条）：系统 HTTP 适配器请求 / multipart / 重定向 / 错误映射 / 取消 / 回退
- 新增 `test/ios_update_test.dart`（4 条）：iOS 更新解析 IPA、原生通道检查更新、弹窗文案
- 新增 `test/session_heartbeat_test.dart`（5 条）：首次心跳不被 `savedAt` 跳过、短期 Cookie 更新不压住到期心跳、并发合并、失败退避、心跳滚动下发新 `SUB`
- `test/multi_account_sync_test.dart`、`test/update_check_test.dart` 等既有回归通过
- GitHub Actions iOS 流水线：平台测试通过，`flutter build ios --release --no-codesign` 成功产出 `Hobo-1.20.0-40-unsigned.ipa`（arm64，`com.hobo.app`，iOS 15.0+）

## 已知限制

- iOS 包未签名，也不支持应用内下载安装；需自签或自行准备分发渠道。
- iOS 保存大视频通过单次 `URLSession` 数据请求回收响应体，内存峰值偏高，后续可改为流式下载任务。
- iOS 未实现 Android 的桌面图标形状切换与系统壁纸 Monet 取色。
- Android release 仍使用 debug keystore 签名，正式分发请自行换签名并重新打包。
