import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/ui/system_ui.dart';

void main() {
  test('全局系统栏样式：导航条透明、不强制对比度，图标随主题亮暗', () {
    final light = hoboSystemUiOverlayStyle(Brightness.light);
    expect(light.systemNavigationBarColor, const Color(0x00000000));
    expect(light.systemNavigationBarDividerColor, const Color(0x00000000));
    expect(light.systemNavigationBarContrastEnforced, isFalse);
    expect(light.systemStatusBarContrastEnforced, isFalse);
    expect(light.statusBarColor, const Color(0x00000000));
    expect(light.systemNavigationBarIconBrightness, Brightness.dark);
    expect(light.statusBarIconBrightness, Brightness.dark);

    final dark = hoboSystemUiOverlayStyle(Brightness.dark);
    expect(dark.systemNavigationBarContrastEnforced, isFalse);
    expect(dark.systemNavigationBarIconBrightness, Brightness.light);
    expect(dark.statusBarIconBrightness, Brightness.light);
  });
}
