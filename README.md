<div align="center">

<img src="docs/assets/icon-192.png" width="88" height="88" alt="Hobo Logo" />

# Hobo

**一款清爽、无广告、手感顺滑的开源微博客户端（Android & iOS · 手机 & 平板双适配）**

采用 `prism_ui` 液态玻璃设计语言，Flutter 编写，无遥测、无中转，所有账号凭据只存在你自己的设备本地。

[🌐 项目主页](https://ashshay.github.io/hobo/) · [📦 下载最新版 v2.1.6](https://github.com/ashshay/hobo/releases/latest) · [📝 更新日志](docs/release-notes-v2.1.6.md)

</div>

---

## 为什么做这个 App？

官方微博广告多、开屏弹窗多、信息流里穿插各种推广，到了平板或 iPad 上又只是把手机界面强行拉宽，刷起来实在难受。Hobo 站在 Cobo 的微博接口与容错经验上，换用 FlClash 的 [`prism_ui`](https://github.com/chen08209/prism_ui) 液态玻璃设计语言以 Flutter 重写，核心想法就三个：**看着舒服、刷着顺手、干干净净没广告**。

## 好用的功能都在这

- **✨ v2.1.6 线程式评论区、按时间查找与底栏刷新指示器（新增）**
  新增多轨线程式楼中楼（折叠 / 钻取）与超话内帖子搜索；搜索页、超话、个人主页「搜 TA 的微博」支持按时间区间查找（日历 / 年月选择器）；超话详情页可关注 / 取关，「我的超话」可取消关注；个人页登录失效时提供「重新登录」；首页与发现页底栏按钮新增刷新指示器（滚动变刷新、旋转、新增数量、自动恢复）；点赞改走桌面端接口并正确解析 `attitudes_status`（#15）；修复搜索键盘 / 结果布局（#56）、信息流刷新与分组缺失（#51）、引用微博跳转（#59）等问题，并合入 PR #61 的数据层热路径与边界修复。

- **✨ v2.1.5 Prism 液态玻璃补全、平板侧栏重设计与麒麟视频兼容（新增）**
  补全带标签/搜索栏页面、发微博/评论弹层与个人页顶栏的 Prism 液态玻璃（#53）并联动 FAB 玻璃等级；修复顶栏搜索直达与返回逻辑（#54）；新增「显示发帖悬浮按钮」开关、「顶栏固定按钮」自定义排序显隐（可全部取消）、「微博底色跟随 Monet」开关（HCT 只染色相）；折叠顶栏自适应补入更多栏目并支持循环滑动；统一重设计 Prism/M3 平板侧栏；修复 Android 12+ 华为麒麟机型视频/动图/实况播放兼容。

- **✨ v2.1.3 17 条 issue 修复、发现页重设计与软件交流群（新增）**
  修复 #33–#46、#48–#50 等 17 条 issue：发现页重设计与滚动隐藏、输入面板与表情面板、扁平通栏高亮、正文边距、评论长图、预测性返回、M3 底栏与玻璃 FAB、消息未读等；新增逆序浏览、Prism / M3 共用切页过渡，以及带高清群头像的软件交流群页面和首次启动提示。

- **✨ v2.1.2 看图动画重构、行距调整、阅读量标签与设置重构（新增）**
  看图交互改用自定义源锚点 `ImageOriginAnchor`（单阶段零过冲展开/回收、无黑闪、双向拖拽关闭、长图 1:1 跟手惯性）；详情页右上角新增阅读量标签；「字体与排版」新增全局行距滑杆（80%–140%，支持备份恢复与搜索直达）；修复转发微博正文重复显示原博视频；设置页重构为 4 组 13 个二级入口并支持中文 / 拼音首字母搜索。

- **✨ v2.1.1 折叠双胶囊顶栏 + issue #31 十项功能（新增）**
  折叠模式的顶栏改为「当前栏目高亮 + 下一个栏目」双胶囊：点下一个直接切换并前移高亮、右侧箭头原地展开全部栏目，支持首尾循环与切换 / 展开动画；同时合入 issue #31 的十项功能（微博展示风格卡片 / 扁平、智能刷新率 120Hz、系统通知 + WorkManager 后台补拉、未读角标、九图折叠、通知精确定位、编辑历史差异等），首页底部新增发微博 FAB。更新后首次启动会把栏目展示方式强制设为折叠。

- **✨ v2.1.0 看图切换去模糊、关注流/登录修复（新增）**
  看图切换删除模糊缩略图遮罩，高清加载完成前只留深色底，不再出现模糊层、进度条或百分比；同时包含 2.0.9 的关注流续页游标/快照/空页修复与严格按时间的 `friendstimeline`、登录态 ALC/ALF 域补全与静默续期（旧登录态需重新登录一次）、超长图流式导出、发现页双胶囊与搜索历史折叠。

- **✨ MD Glass 2.0 与 v2.0.5 体验打磨（新增）**
  支持 Prism / Material 3 双设计语言、预测性返回与原生返回桌面动画（「退出前二次确认」默认关，开启后首次返回提示「再次返回以回到桌面」）；详情页「评论 / 转发 / 赞」胶囊独立整宽不跳动，收藏与 `…` 并入排序行；新增搜索排序（综合/最新/最热）、首页栏目拖动排序与「原创」流、下拉刷新保留旧内容与新微博分隔条、屏蔽转发/推广外链与命中统计及 JSON 导入导出、蜂窝省流/无图模式、头条文章原生阅读页、带图评论、删除自己评论、搜 TA 的微博、视频横滑定位/双击播停/全屏锁/单视频循环/Android PiP、看图下载进度与系统原生分享（微博/图片/长图）、本地 JSON 备份与恢复（不含 Cookie）、Android 深链与桌面快捷方式（兼容双图标 alias），以及默认关闭的剪贴板微博链接检测。

- **🍎 全新 iOS / iPadOS 支持（v1.20.0 新增）**
  同一个 Flutter 工程补齐 iPhone 与 iPad 支持（iOS 15.0+），原生 Swift 桥接 `WKWebView` Cookie 同步、系统 `URLSession` 网络栈（与系统共用代理 / PAC、无线数据授权与证书库）、PhotoKit 相册保存（含原生 Live Photo）与系统外链拉起；同步修复 Android / iOS 两端后台挂起久了掉登录的问题（独立网页心跳保活，冷启动与回前台自动续期）。
  > 特别感谢开源项目 [**iDroid**](https://github.com/tiann/iDroid)（在安卓手机上原生运行未修改的 iOS），让手上没有 iPhone 实机的我也能直接在安卓手机上实测 Hobo 的 iOS 版应用！

- **📱 平板 & 折叠屏真·双栏模式（v1.19.2 新增）**
  大屏（Android 平板、折叠屏与 iPad）打开自动切换「左侧边导航栏 + 左右双栏」：左边逛信息流、发现热搜或消息通知，右边直接看微博详情、楼中楼、用户主页、超话或投票，不用来回切页；侧栏能在 48dp 图标态和 220dp 文字态之间一键展开，中间分割线支持拖拽调宽，右栏自带独立嵌套栈与返回键三段接力（退下钻页 → 清空右栏 → 退出确认）。手机横竖屏照旧走清爽单栏，也可以在「设置 → 外观 → 平板模式」里随时热切 **跟随屏幕 / 总是平板 / 总是手机**。

- **🫧 液态玻璃与怎么调都顺眼的外观**
  顶栏与底栏支持三档液态玻璃（清透液态 / Prism 磨砂，磨砂与折射双滑块实时预览）、悬浮胶囊 / 贴底通栏两种底栏样式与 0%–150% 全局界面圆角；支持四种配色风格、自定义 HSV 调色盘、Android 12+ 壁纸动态取色（Monet）；支持**自定义应用背景图**（模糊度 0–30 + 从背景图 Monet 取色，页面与卡片自动半透明）和**个人页本地头图**；字号与字重能按博主名 / 正文 / 转发 / 评论 / 楼中楼分开微调；Android 端还支持桌面图标圆角矩形 / 圆形切换。

- **🏠 刷微博看评论一把顺手**
  - **多栏目信息流**：关注、推荐、好友圈、特别关注、悄悄关注、本地关注、收藏、同城附近与自建分组，显示栏目可在设置里自由勾选；物理弹簧胶囊 + 1:1 跟手左右滑切栏，冷启动自动恢复上次位置并带「上次刷到这里」分隔条；双击底栏「微博」平滑回顶并刷新，顶栏 / 底栏可独立设置下滑自动隐藏；可选「逆序浏览」：刷新后新微博插在当前微博上方，当前阅读位置不动，从下往上读新内容。
  - **详情、评论与编辑历史**：支持转发块、投票与多版本编辑历史查看；评论区支持**卡片 / 融合**两种排版（均带楼中楼预览，行距与留白 70%–160% 实时可调）、热度 / 时间双排序与翻页去重、铁粉 / 金粉 / 钻粉头衔标识、评论配图看图保存，以及自由划选复制正文与评论。
  - **个人主页**：封面与头像随滚动丝滑折叠进顶栏；物理弹簧胶囊分类条（关于 / 微博 / 相册 / 精选 / 视频），微博栏支持列表 / 网格切换与全部 / 原创 / 图片 / 视频筛选，相册按月分组九宫格；支持本地用户备注与性别标识。

- **🖼️ 看图、实况图与视频体验**
  - **看图与 Live 实况图**：Hero 圆角直达展开与单指下拉关闭，长按查看原图或一键保存全部图片；竖长图打开自动放大到「宽度铺满」并从顶部看起，放大后 1.6 倍加权顺滑拖动；支持实况图查看与保存（Android 封装 Motion Photo，iOS 保存为原生 PhotoKit Live Photo）。
  - **视频播放器**：多清晰度切换、0.5x–2.0x 记忆倍速 + 全屏长按临时 2x / 3x 加速、横屏全屏旋转与 32dp 防误触拖拽进度条、多视频连播与一键保存全部视频；收藏 / 历史 / 快照里过期的视频直链自动回源刷新秒开。

- **💬 消息、通知中心、发现与超话**
  - **消息与通知**：顶栏四格胶囊（`@我` / 评论 / 赞 / 私信）跟手横滑，私信支持图文聊天与微博富文本表情渲染；内置「通知中心」合并评论与赞时间线，支持按间隔自动检查与前台横幅提醒。
  - **发现与超话**：搜索联想 0ms 本地优先匹配已关注博主，发现页用胶囊把「热搜 / 推荐博文」分成两页、搜索历史可整段折叠，提供五类完整热搜榜与话题多频道；超话中心支持「我的超话 / 超话广场 / 最近访问」、单条签到与**一键全签**。

- **🛡️ 多账号、在线收藏与隐私**
  支持全屏网页登录、直接粘贴 Cookie 或纯本地访客模式，长按底栏「我」秒切小号并自动同步 WebView 凭据；收藏夹与微博线上双向同步（也可关闭仅存本机）；发微博支持最多 9 图、可见范围、话题联想与草稿箱；内置浏览器自动拦截第三方 App 外链协议并支持一键转系统浏览器；关注触发风控时自动拉起微博交互验证。所有凭据与自定义图片仅留在设备本地，无中转、无遥测。

---

## 界面预览

### 手机模式（液态玻璃悬浮底栏）

<table>
  <tr>
    <td width="33%" align="center">
      <img src="docs/assets/shot-feed.webp" alt="手机端：信息流" /><br/>
      <sub><b>信息流</b> · 多栏目切换与液态玻璃底栏</sub>
    </td>
    <td width="33%" align="center">
      <img src="docs/assets/shot-detail.webp" alt="手机端：微博详情" /><br/>
      <sub><b>微博详情</b> · 正文、视频与热门评论</sub>
    </td>
    <td width="33%" align="center">
      <img src="docs/assets/shot-comments.webp" alt="手机端：评论区" /><br/>
      <sub><b>评论区</b> · 楼中楼预览与互动</sub>
    </td>
  </tr>
  <tr>
    <td width="33%" align="center">
      <img src="docs/assets/shot-discover.webp" alt="手机端：发现页" /><br/>
      <sub><b>发现页</b> · 搜索历史与分类热搜榜</sub>
    </td>
    <td width="33%" align="center">
      <img src="docs/assets/shot-profile.webp" alt="手机端：个人主页" /><br/>
      <sub><b>个人主页</b> · 折叠封面头与微博流</sub>
    </td>
    <td width="33%" align="center">
      <img src="docs/assets/shot-settings.webp" alt="手机端：设置页" /><br/>
      <sub><b>设置页</b> · 外观定制与 Monet 动态取色</sub>
    </td>
  </tr>
</table>

---

## 快速安装

去 [Releases 页面](https://github.com/ashshay/hobo/releases/latest) 下安装包：

**Android**

- **通用包** `hobo-2.1.6-universal.apk`：包含 `arm64-v8a` / `armeabi-v7a` / `x86_64` 三套 ABI 与完整 Dart AOT，平板、32 位设备与模拟器都能直接装。
- **ARM64 精简包** `hobo-2.1.6-arm64.apk`：仅含 `arm64-v8a`，适合绝大多数现代安卓手机，体积更小（内建更新器会自动按设备 ABI 优先选此包）。
- 系统要求：Android 7.0（API 24）及以上，包名 `com.hobo.app`，可与官方微博、Cobo 等客户端并存。
- 说明：发布包目前使用 debug 签名仅供测试与自装，正式分发请自行换签名；旧版测试包可直接覆盖升级，登录态与设置保留。

**iOS / iPadOS（未签名 IPA）**

- **未签名安装包**：`Hobo-2.1.6-62-unsigned.ipa`（由 GitHub Actions `macos-15` 自动构建并挂接至 Release，详见 [Releases 页面](https://github.com/ashshay/hobo/releases/latest)）；支持 iPhone 与 iPad（arm64，iOS 15.0+），Bundle ID `com.hobo.app`，未上架 App Store。
- 安装方式（需自签或侧载）：
  - **TrollStore**（系统版本支持时）：直接导入安装，无有效期限制；
  - **Sideloadly / AltStore / SideStore**：使用免费 Apple ID 签名安装（7 天续签）；
  - **自有开发者证书**：重签后通过 Xcode Devices 或 `ios-deploy` 安装。

> **测试说明**：作者手上没有 iOS 实机，本版 iOS 应用是借助开源项目 [**iDroid**](https://github.com/tiann/iDroid) 在安卓手机上完成的运行测试；欢迎 iPhone / iPad 真机用户安装体验并带设备型号与系统版本反馈问题。
> 原生桥接架构、平台差异与已知限制详见 [`docs/iOS适配说明.md`](docs/iOS适配说明.md)。

---

## 给开发者：项目结构与本地构建

<details>
<summary>展开查看源码目录与构建命令</summary>

### 架构概览

```text
lib/
├── main.dart              应用入口与依赖装配（Settings / Store / Repo / 缓存与图标同步）
├── app.dart               PrismApp / Monet 动态取色 / 4 档配色风格 / 3 档液态玻璃 / 自定义背景 / 平板形态注入
├── platform_support.dart  平台判定（Android / iOS 原生通道与呈现策略分流）
├── data/                  微博接口网络层（Dio + iOS URLSession 桥接）、Cookie 管理与网页心跳续期、模型与容错解析、磁盘图片缓存、收藏同步、通知中心、超话、媒体保存、外链与更新检查
└── ui/
    ├── theme.dart         hoboTheme()、分类字号/字重刻度与自定义调色盘
    ├── shell.dart         手机液态玻璃底栏 / 平板侧栏 + TwoPaneScaffold 双栏主壳 / 前台续期生命周期
    ├── chrome.dart        顶栏与底栏滚动自动隐藏控制器
    ├── nav.dart           CardPageRoute、居中限宽、双栏 openDetail 分流
    ├── routes.dart        全页面路由、正文链接分发与卡片操作菜单
    ├── pages/             26 个业务页面（信息流、详情、楼中楼、主页、发现、热搜、消息、私信、通知中心、发布、看图、视频、超话、编辑历史、各类外观与偏好设置等）
    └── widgets/           物理弹簧胶囊与跟手翻页、楼层/融合评论卡片、个人页折叠头与胶囊分类条、按压动效、长图适配、富文本与下拉刷新药丸
android/                   Android 原生桥接（CookieManager / MediaStore 含 Motion Photo / 图标 alias / 系统浏览器）
ios/                       iOS / iPadOS Swift 原生桥接（WKWebsiteDataStore / URLSession / PhotoKit 含 Live Photo / UIApplication）
packages/                  内联依赖：prism_ui（GPL-3.0）与 dynamic_color（Apache-2.0）
docs/                      GitHub Pages 站点、发布日志与适配设计文档
tool/                      冒烟脚本（smoke.dart）、启动图标与站点图片生成脚本
```

### 本地构建与验证

`prism_ui`（GPL-3.0）与 `dynamic_color`（Apache-2.0）已内联在 `packages/` 下，`git clone` 后无需任何外部检出即可直接构建：

```bash
# 需要 Flutter SDK（3.47.6 / Dart 3.13+）与 JDK 17
flutter pub get
flutter analyze --no-fatal-infos
flutter test
dart run tool/smoke.dart                          # 可选：真接口冒烟（支持 HOBO_COOKIE=...）

# Android（universal release 包，含 arm64 / armv7 / x86_64）
flutter build apk --release
# 或仅构建 arm64 精简包
flutter build apk --release --target-platform android-arm64

# iOS（需要 macOS + Xcode 26+，工程走 Swift Package Manager）
flutter build ios --release --no-codesign
```

### 构建与维护说明

- Android `debug` 默认关闭 Impeller 以规避部分模拟器 Vulkan 驱动卡死，`release` / `profile` 默认启用 Impeller 以获得液态玻璃与模糊硬件加速（见 `android/app/build.gradle.kts`）。
- Windows 环境下 `android/gradle.properties` 已关闭 Kotlin 增量缓存与 Gradle daemon，避免多插件并发锁文件；`android/local.properties` 需填写本机真实 Android SDK / Flutter SDK 路径。
- `test/version_code_test.dart` 用于保证构建号只增不减（避免覆盖安装被判降级）；`test/tablet_layout_test.dart` 覆盖手机与平板多尺寸布局回归断言。
- GitHub Pages 站点源码位于 `docs/`；更新截图后可运行 `python tool/make_site_images.py` 生成站点 WebP 与图标，更新图标方图后可运行 `python tool/make_icons.py` 重建 Android 启动图标。
- 更多设计记录见 [`docs/iOS适配说明.md`](docs/iOS适配说明.md)、[`docs/卡片交互动效方案.md`](docs/卡片交互动效方案.md)、[`docs/在线收藏同步方案.md`](docs/在线收藏同步方案.md)。

</details>

## 致谢

- **Cobo**：Hobo 的微博接口与容错规则参考来源。
- [**FlClash / prism_ui**](https://github.com/chen08209/prism_ui)：提供整套液态玻璃与核心交互组件。
- [**iDroid**](https://github.com/tiann/iDroid)：在安卓手机上原生运行 iOS 的开源项目，让我无需 iPhone 实机也能实际测试 Hobo 的 iOS 版应用。

## 开源许可

本项目遵循 **GNU General Public License v3.0**（见 [`LICENSE`](LICENSE) 与 [`THIRD-PARTY-NOTICES.md`](THIRD-PARTY-NOTICES.md)）。
