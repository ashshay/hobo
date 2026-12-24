import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

/// 当前 Flutter 目标平台是否是 iOS / iPadOS。
///
/// 用 `defaultTargetPlatform` 而不是 `Platform.isIOS`，这样 widget 测试可以通过
/// `debugDefaultTargetPlatformOverride` 覆盖成 iOS 来验证平台分支；真机上两者一致。
bool get hoboIsIOS => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

/// 真实运行时是否 iOS（仅用于原生 MethodChannel 门禁，host 单测上保持 false）。
bool get hoboRuntimeIsIOS => !kIsWeb && Platform.isIOS;

/// 当前 Flutter 目标平台是否是 Android（与 [hoboIsIOS] 同口径，widget 测试可控）。
bool get hoboIsAndroid =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// 真实运行时是否 Android（仅用于原生 MethodChannel 门禁）。
bool get hoboRuntimeIsAndroid => !kIsWeb && Platform.isAndroid;

/// 是否支持调用 `hobo/cookies`、`hobo/browser` 等移动端原生通道。
bool get hoboHasMobileNativeChannels =>
    hoboRuntimeIsAndroid || hoboRuntimeIsIOS;

/// 桌面图标形状切换只有 Android 的 activity-alias 方案支持。
/// iOS 图标由系统统一裁切，也没有可切换的圆形替身图标。
bool get hoboSupportsAppIconShape => !hoboIsIOS;

/// 系统壁纸 Monet 取色只来自 Android 12+ 的 dynamic_color 插件。
bool get hoboSupportsSystemWallpaperMonet => !hoboIsIOS;

/// 「按返回键退出前二次确认」针对 Android 的返回键；iOS 没有这个交互。
bool get hoboSupportsExitBackPrompt => !hoboIsIOS;
