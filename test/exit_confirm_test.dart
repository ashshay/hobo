// 退出前二次确认与根壳返回放行逻辑：默认关闭以直出系统返回桌面预测动画，
// 开启后首次返回提示「再次返回以回到桌面」，2.5 秒内临时放行系统返回。
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/ui/shell.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('退出前二次确认默认关，打开后落盘并能读回来', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = Settings(prefs);
    expect(settings.confirmExit, isFalse);

    settings.applyConfirmExit(true);
    expect(settings.confirmExit, isTrue);
    expect(prefs.getBool('confirm_exit'), isTrue);

    // 模拟重启后再读一次偏好，状态仍保持。
    expect(Settings(prefs).confirmExit, isTrue);
  });

  test('shouldShellCanPop 按状态放行系统返回桌面动画', () {
    // 默认关确认、无右栏详情 -> 直接放行系统返回桌面动画。
    expect(
      shouldShellCanPop(
        isIOS: false,
        twoPaneHasDetail: false,
        confirmExit: false,
        exitArmed: false,
      ),
      isTrue,
    );
    // 平板右栏有内容 -> 拦截先退右栏，即便已 armed。
    expect(
      shouldShellCanPop(
        isIOS: false,
        twoPaneHasDetail: true,
        confirmExit: false,
        exitArmed: true,
      ),
      isFalse,
    );
    // 开启二次确认：首次拦截弹提示，置位后第二次放行系统返回桌面动画。
    expect(
      shouldShellCanPop(
        isIOS: false,
        twoPaneHasDetail: false,
        confirmExit: true,
        exitArmed: false,
      ),
      isFalse,
    );
    expect(
      shouldShellCanPop(
        isIOS: false,
        twoPaneHasDetail: false,
        confirmExit: true,
        exitArmed: true,
      ),
      isTrue,
    );
    // iOS 始终不拦截。
    expect(
      shouldShellCanPop(
        isIOS: true,
        twoPaneHasDetail: true,
        confirmExit: true,
        exitArmed: false,
      ),
      isTrue,
    );
  });
}
