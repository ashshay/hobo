import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/ui/widgets/profile_header.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('折叠到底时名字的排版高度仍是完整一行，不被 17pt 的小框裁掉下半截', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = Settings(await SharedPreferences.getInstance());
    final user = User(id: 'u1', name: '一个比较长的博主名字', sex: 1);
    final delegate = ProfileHeaderDelegate(
      topInset: 24,
      nameLine: 22 * 1.3,
      user: user,
      showBack: true,
      onBack: () {},
      actions: const [],
    );
    await tester.pumpWidget(
      ChangeNotifierProvider<Settings>.value(
        value: settings,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: const MediaQueryData(size: Size(400, 800)),
            child: Overlay(
              initialEntries: [
                OverlayEntry(
                  builder: (context) => Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: 400,
                      height: delegate.maxExtent,
                      child: Builder(
                        builder: (context) => delegate.build(
                          context,
                          delegate.maxExtent - delegate.minExtent,
                          true,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final text = find.text(user.name);
    expect(text, findsOneWidget);
    final size = tester.getSize(text);
    // 文字按 22pt / height 1.3 排版（28.6），再整体 Transform.scale 缩到 17pt。
    // 折叠后若把布局高度压到 17*1.3=22.1，字形下半截会被 RenderParagraph 裁掉。
    expect(size.height, greaterThanOrEqualTo(22 * 1.3 - 0.01));
    expect(tester.takeException(), isNull);
  });
}
