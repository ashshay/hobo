import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/remote_image.dart';
import 'package:prism_ui/prism_ui.dart';

/// 头像总是用在 Row / 卡片头这类**松约束**里：宽度无界，只有高度有界。
Widget _host(Widget child) => PrismApp(
  theme: hoboTheme(brightness: Brightness.dark, accentArgb: 0),
  localizationsDelegates: HoboUiLocalizations.delegates,
  supportedLocales: const [Locale('zh', 'CN')],
  locale: const Locale('zh', 'CN'),
  builder: (context, inner) => ViewScope(
    size: MediaQuery.sizeOf(context),
    isMobile: true,
    child: inner ?? const SizedBox.shrink(),
  ),
  home: Align(
    alignment: Alignment.topLeft,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [child],
    ),
  ),
);

void main() {
  testWidgets('头像在图片回来之前就占住目标尺寸，不会从小跳到大', (tester) async {
    await tester.pumpWidget(
      _host(const Avatar(url: 'https://example.com/avatar.jpg', size: 40)),
    );
    await tester.pump();

    // 首帧：图片还没解码，占位必须是 40×40（以前是 0×0）。
    expect(tester.getSize(find.byType(Avatar)), const Size(40, 40));

    // 解码失败（测试环境里网络图片一律失败）也还是 40×40，不崩、不跳。
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(Avatar)), const Size(40, 40));
  });

  testWidgets('没有头像的用户按同样尺寸占位', (tester) async {
    await tester.pumpWidget(_host(const Avatar(url: '', size: 36)));
    await tester.pump();
    expect(tester.getSize(find.byType(Avatar)), const Size(36, 36));
    expect(tester.takeException(), isNull);
  });

  testWidgets('评论区的首字圆片与头像同尺寸，换行对齐不跳', (tester) async {
    await tester.pumpWidget(
      _host(
        const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Avatar(url: '', size: 30),
            SizedBox(width: 8),
            Avatar(url: 'https://example.com/b.jpg', size: 30),
          ],
        ),
      ),
    );
    await tester.pump();
    final avatars = find.byType(Avatar);
    expect(tester.getSize(avatars.at(0)), const Size(30, 30));
    expect(tester.getSize(avatars.at(1)), const Size(30, 30));
    await tester.pumpAndSettle();
    expect(tester.getSize(avatars.at(0)), const Size(30, 30));
    expect(tester.getSize(avatars.at(1)), const Size(30, 30));
  });

  testWidgets('固定宽高的 RemoteImage 占位同样撑住尺寸', (tester) async {
    await tester.pumpWidget(
      _host(
        const RemoteImage(
          url: 'https://example.com/p.jpg',
          width: 34,
          height: 34,
          radius: 6,
        ),
      ),
    );
    await tester.pump();
    expect(tester.getSize(find.byType(RemoteImage)), const Size(34, 34));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(RemoteImage)), const Size(34, 34));
  });
}
