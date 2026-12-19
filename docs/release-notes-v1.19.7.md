# Hobo 1.19.7

这一版同步 TiebaFrosted 1.4.3–1.5.0 里与微博同源的外观与通用能力，并新增自定义背景图（模糊度 / 从背景图 Monet 取色）与个人页本地头图；同时修复 1.19.5 / 1.19.6 的启动与信息流红屏问题。1.19.5 / 1.19.6 已撤下，请直接安装 1.19.7。

## 安装

| 文件 | 适用 |
| --- | --- |
| `hobo-1.19.7-universal.apk` | 所有 Android 手机 / 平板（arm64-v8a / armeabi-v7a / x86_64） |

- 应用名 **Hobo**，包名 `com.hobo.app`，`versionName=1.19.7`、`versionCode=39`
- minSdk 24（Android 7.0）/ targetSdk 36
- **使用 debug 签名**，仅供测试与自装；正式分发请自行签名
- 可直接覆盖 1.19.4 及此前的测试包安装，登录态与设置保留；若旧版曾卡在启动页，升级后无需清除数据

```powershell
adb install -r hobo-1.19.7-universal.apk
```

## 重点更新

### 1. 自定义背景

- 入口：设置 → 外观 → 自定义背景。
- 从相册选图后可调模糊度（0–30，实时预览）；打开「从背景图 Monet 取色」后用图片主色生成浅 / 深两套配色并覆盖当前强调色，关闭后回到原强调色。
- 背景图模式下页面与卡片表面自动转半透明，应用根铺整屏背景层，顶栏与底栏毛玻璃照常采样；应用壳层与内容列不再叠页面底色，保证背景看得见。
- 图片、模糊度与取色种子只保存在本机（`background_*` 设置与 `files/custom/background/`），不上传、不同步。

### 2. 个人页头图

- 自己的个人主页点封面，或「更多 → 设置个人页头图 / 恢复默认头图」；设置页也提供「个人页头图」入口。
- 按 uid 存在本机 `profile_covers` 与 `files/custom/profile/`，不写回微博、不随账号同步，切换账号各用各的；图片失效时回退到微博默认封面，恢复默认时清理旧文件。

### 3. 外观与布局

- **底栏样式**：设置 → 外观 → 底栏样式，可在悬浮胶囊与贴底通栏之间切换；固定样式带选中胶囊滑动与磨砂（`dock_layout`）。
- **顶栏液态玻璃**：顶栏与底栏共用液态玻璃档位、磨砂与折射，顶栏默认不画描边，可单独打开「顶栏玻璃描边」。
- **液态玻璃三档 + 四种配色风格**：关闭 / 标准 / 超高；vivid / tinted / soft / monochrome（旧版 `monet_cards` 自动迁移到 tinted / soft）。
- **全局界面圆角**：0%–150%，卡片、弹窗、面板、按钮、输入框、标签与固定底栏一起缩放。
- **减少界面动效**：页面转场、底栏、刷新、横幅与玻璃过渡即时切换，跟随系统「移除动画」。
- **顶栏 / 底栏滚动隐藏拆分**：两个开关独立，另有「顶栏不隐藏」。
- **色相循环**：改为 600ms 一格的量化取色，滚动期间暂停；修复主题过渡拖影。
- **自定义调色盘**：色相 / 饱和度 / 明度三滑杆、十六进制输入与收藏色板。

### 4. 通用内容特性

- **本地用户备注**：个人页「更多 → 设置备注」，留空清除；卡片、评论、楼中楼预览、通知、主页、用户列表按备注显示并带标记。
- **性别标识**：解析微博 `gender`（m / f），在昵称后显示 ♂ / ♀ 小药丸。
- **头像查看大图**：个人主页点头像进入现有看图器。
- **版本号守护测试**：`test/version_code_test.dart` 保证构建号只增不减（当前 `1.19.7+39`）。

### 5. 修复

- **升级后卡在第一屏**：旧版本遗留的偏好项若类型不一致（如 bool / string 混存）或字号微调 JSON 异常，`Settings` 加载会抛异常导致 `runApp` 前失败。现在所有偏好读取逐项做类型兜底并回退默认值，坏数据不再挡住启动。
- **信息流红屏**：首页滚动隐藏顶栏时，`Selector.builder` 内调用了外层的 `context.select`，debug 下触发 provider「select 必须在 build 内」断言。已把订阅移到 `FeedPage.build` 内，由 `Selector` 只读捕获的布尔值；可见栏目为空集合时的空签名断言也一并修掉。
- **非 arm64 设备启动闪退**：release APK 只带 arm64 的 `libflutter.so` / `libapp.so`，插件却残留 `armeabi-v7a` / `x86_64` 小 `.so`，会让 32 位或非 arm64 设备「装得上、打开就崩」。1.19.7 改为 **universal 包**，三种 ABI 都含完整引擎与 Dart AOT。
- **滑动流畅度**：release 恢复启用 Impeller（此前 1.19.6 为兼容临时回退 Skia 的改动撤回），液态玻璃与模糊回到硬件加速路径。

## prism_ui 合并

- 以 TiebaFrosted 的新版组件为主体，合入 Hobo 已有的 `onReselected`、侧栏自定义图标、主题过渡空尺寸保护与双栏宽度兜底；两端 `packages/prism_ui` 的 Dart 内容现已一致（Hobo 侧保持 CRLF）。

## 验证

- `flutter analyze --no-pub`：仅既有 info，0 error / 0 warning
- `flutter test --no-pub`：336 条通过；既有 `comment_pics_render_test.dart` 因缺本机 `build/hotflow-*.json` 样本仍失败（与本次无关）
- 新增 `test/background_customization_test.dart`（9 条）：设置落盘与坏存档、旧版本错误类型偏好兜底、Monet 取色打分、浅深种子、半透明表面、头图重建、设置页滑杆与开关交互
- 雷电模拟器（Android 14，x86_64）实测：universal release 包全新安装并启动到首页；启用 Impeller 时日志确认使用 `Impeller (Vulkan)`；自定义背景选图、模糊度 0–30、Monet 取色、个人页头图设置 / 恢复默认及旧文件清理正常
- `packages/prism_ui`：`flutter analyze` 0 issue，`flutter test` 359/359 通过
