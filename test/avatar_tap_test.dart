import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/remote_image.dart';
import 'package:prism_ui/prism_ui.dart';

/// 私信会话那一行的结构：整行可点（进会话），头像上再挂一层（进主页）。
Widget _row({required VoidCallback onRow, VoidCallback? onAvatar}) {
  return PrismApp(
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
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onRow,
        child: SizedBox(
          width: 360,
          height: 80,
          child: Row(
            children: [
              Avatar(url: '', size: 46, onTap: onAvatar),
              const SizedBox(width: 12),
              const Expanded(child: SizedBox(height: 60)),
            ],
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('点头像只进个人主页，不会顺手打开会话', (tester) async {
    var row = 0;
    var profile = 0;
    await tester.pumpWidget(
      _row(onRow: () => row++, onAvatar: () => profile++),
    );
    await tester.pump();

    await tester.tap(find.byType(Avatar));
    await tester.pump();
    expect(profile, 1);
    expect(row, 0);
  });

  testWidgets('点这一行其余地方还是进会话', (tester) async {
    var row = 0;
    var profile = 0;
    await tester.pumpWidget(
      _row(onRow: () => row++, onAvatar: () => profile++),
    );
    await tester.pump();

    await tester.tapAt(const Offset(300, 40));
    await tester.pump();
    expect(row, 1);
    expect(profile, 0);
  });

  testWidgets('没有主页可进（拿不到 uid）时按头像不算数，交给整行', (tester) async {
    var row = 0;
    await tester.pumpWidget(_row(onRow: () => row++));
    await tester.pump();

    await tester.tap(find.byType(Avatar));
    await tester.pump();
    expect(row, 1);
  });
}
