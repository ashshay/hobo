# Hobo 1.19.6

修复 1.19.5 在部分手机安装后打不开（启动即闪退）的问题。

## 安装

| 文件 | 适用 |
| --- | --- |
| `hobo-1.19.6-universal.apk` | 所有 Android 手机 / 平板（arm64-v8a / armeabi-v7a / x86_64） |

- 应用名 **Hobo**，包名 `com.hobo.app`，`versionName=1.19.6`、`versionCode=35`
- minSdk 24（Android 7.0）/ targetSdk 36
- **使用 debug 签名**，仅供测试与自装；正式分发请自行签名
- 可直接覆盖 1.19.5 安装，登录态与设置保留

```powershell
adb install -r hobo-1.19.6-universal.apk
```

## 修复内容

- **安装后打不开 / 启动闪退**：1.19.5 的 release APK 只打进了 arm64-v8a 的 `libflutter.so` / `libapp.so`，但依赖插件在 `lib/armeabi-v7a` 与 `lib/x86_64` 下还留着小体积 `.so`，让 APK 被识别为支持这些 ABI。32 位设备或非 arm64 环境的安装器会正常装上，启动时却因找不到对应架构的 Flutter 引擎而立即退出。1.19.6 改为 **universal 包**，三种 ABI 都带完整引擎与 Dart AOT。
- **兼容性回退**：release 暂时关闭 Impeller、回退到 Skia（与 debug 同一渲染路径），避免部分真机 Vulkan / GPU 驱动在 Impeller 下启动异常；液态玻璃与毛玻璃效果仍可用。
- 功能与 1.19.5 一致：外观同步（自定义背景 / 个人页头图 / 背景图 Monet 取色、液态玻璃、圆角、调色盘、本地备注、性别标识等）。

## 验证

- 雷电模拟器（Android 14，x86_64）全新安装 release 包，可正常启动到首页
- `aapt dump badging`：`versionName=1.19.6`、`versionCode=35`，`arm64-v8a` / `armeabi-v7a` / `x86_64` 三套 ABI 均含 `libflutter.so` 与 `libapp.so`
- `flutter analyze --no-pub`：仅既有 info，0 error / 0 warning
- `flutter test --no-pub`：除既有的 `comment_pics_render_test.dart`（缺本机 `build/hotflow-*.json` 样本）外全部通过
