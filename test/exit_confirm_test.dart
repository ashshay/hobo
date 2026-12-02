/// 退出前二次确认的开关：默认开，关掉之后要能记住。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('退出前二次确认默认开，关掉后落盘并能读回来', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = Settings(prefs);
    expect(settings.confirmExit, isTrue);

    settings.applyConfirmExit(false);
    expect(settings.confirmExit, isFalse);
    expect(prefs.getBool('confirm_exit'), isFalse);

    // 冷启动重新读一遍设置，开关要还是关着的。
    expect(Settings(prefs).confirmExit, isFalse);
  });
}
