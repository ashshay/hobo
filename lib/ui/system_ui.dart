import 'dart:ui' show Brightness, Color;

import 'package:flutter/services.dart' show SystemUiOverlayStyle;

/// 全局系统栏叠层：状态栏/导航条透明，并关闭系统对比度蒙层。
///
/// Android 10+ 在 edge-to-edge 下可能给透明导航条补一层半透明遮罩；在小米澎湃OS
/// 等 ROM 上，全面屏手势提示线下面的那一条就会被画成黑色。Flutter 自带的
/// [SystemUiOverlayStyle.light]/[SystemUiOverlayStyle.dark] 把导航条底色写死成
/// 黑色、`systemNavigationBarContrastEnforced` 留空（跟随系统默认开启），
/// 所以这里统一给出一份透明 + 不强制对比度的样式，由根 `AnnotatedRegion` 下发。
SystemUiOverlayStyle hoboSystemUiOverlayStyle(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: const Color(0x00000000),
    statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
    statusBarBrightness: dark ? Brightness.dark : Brightness.light,
    systemStatusBarContrastEnforced: false,
    systemNavigationBarColor: const Color(0x00000000),
    systemNavigationBarDividerColor: const Color(0x00000000),
    systemNavigationBarIconBrightness: dark
        ? Brightness.light
        : Brightness.dark,
    systemNavigationBarContrastEnforced: false,
  );
}
