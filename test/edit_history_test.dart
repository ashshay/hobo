import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/edit_history_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/status_card.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _json(String text) {
  final decoded = jsonDecode(text);
  return {for (final e in (decoded as Map).entries) e.key.toString(): e.value};
}

Widget _host(Widget child, {Settings? settings}) {
  final app = PrismApp(
    theme: hoboTheme(brightness: Brightness.light, accentArgb: 0),
    localizationsDelegates: HoboUiLocalizations.delegates,
    supportedLocales: const [Locale('zh', 'CN')],
    locale: const Locale('zh', 'CN'),
    builder: (context, inner) => ViewScope(
      size: MediaQuery.sizeOf(context),
      isMobile: true,
      child: inner ?? const SizedBox.shrink(),
    ),
    home: child,
  );
  if (settings == null) return app;
  return ChangeNotifierProvider<Settings>.value(value: settings, child: app);
}

void main() {
  group('编辑历史解析', () {
    test('Status 识别 edit_count / edit_at / is_edit 并支持 JSON 往返', () {
      final byCount = Status.from(_json('{"id":"1","text":"a","edit_count":2}'))!;
      expect(byCount.editCount, 2);
      expect(byCount.isEdited, isTrue);

      final byEditAt = Status.from(
        _json('{"id":"2","text":"b","edit_at":"Sat Nov 28 12:00:00 +0800 2026"}'),
      )!;
      expect(byEditAt.editCount, 0);
      expect(byEditAt.isEdited, isTrue);
      expect(Status.from(byEditAt.toJson())!.isEdited, isTrue);

      final byFlag = Status.from(_json('{"id":"3","text":"c","is_edit":1}'))!;
      expect(byFlag.isEdited, isTrue);

      final unedited = Status.from(_json('{"id":"4","text":"d"}'))!;
      expect(unedited.isEdited, isFalse);
    });

    test('parseEditHistoryPage 支持顶层与 data 包装、pic_infos、可见范围说明与分页', () {
      final page1 = parseEditHistoryPage(
        _json('''
        {
          "ok": 1,
          "total": 3,
          "statuses": [
            {
              "created_at": "Sat Nov 28 12:30:00 +0800 2026",
              "text": "最新正文",
              "source": "<a>iPhone</a>",
              "region_name": "发布于 北京",
              "pic_ids": ["p1", "p2"],
              "pic_infos": {
                "p1": {
                  "type": "livephoto",
                  "video": "//livephoto.us.sinaimg.cn/p1.mov",
                  "bmiddle": {"url": "https://wx1.sinaimg.cn/bmiddle/p1.jpg"},
                  "original": {"url": "https://wx1.sinaimg.cn/large/p1.jpg", "width": 1200, "height": 900}
                }
              }
            },
            {
              "created_at": "Sat Nov 28 12:10:00 +0800 2026",
              "history_type": 1,
              "text": "编辑了可见范围：仅粉丝可见"
            }
          ]
        }
        '''),
      );

      expect(page1.error, isNull);
      expect(page1.total, 3);
      expect(page1.hasMore, isTrue);
      expect(page1.versions.length, 2);

      final latest = page1.versions[0];
      expect(latest.textHtml, '最新正文');
      expect(latest.source, 'iPhone');
      expect(latest.region, '发布于 北京');
      expect(latest.pics.length, 2);
      expect(latest.pics[0].isLive, isTrue);
      expect(latest.pics[0].large, 'https://wx1.sinaimg.cn/large/p1.jpg');
      expect(latest.pics[1].large, 'https://wx1.sinaimg.cn/large/p2.jpg');

      final visibilityEdit = page1.versions[1];
      expect(visibilityEdit.note, '编辑了可见范围：仅粉丝可见');
      expect(visibilityEdit.textHtml, isEmpty);

      final wrapped = parseEditHistoryPage(
        _json('''
        {
          "ok": 1,
          "data": {
            "total": 3,
            "statuses": [
              {"created_at": "Sat Nov 28 12:00:00 +0800 2026", "text": "初始正文"}
            ]
          }
        }
        '''),
        loadedBefore: 2,
      );
      expect(wrapped.versions.single.textHtml, '初始正文');
      expect(wrapped.hasMore, isFalse);

      final failed = parseEditHistoryPage(
        _json('{"ok": 0, "message": "请登录后查看"}'),
      );
      expect(failed.error, '请登录后查看');
      expect(failed.versions, isEmpty);
    });
  });

  group('编辑历史交互组件', () {
    testWidgets('卡片与转发块的「已编辑」标签可直接点击且不触发整卡跳转', (tester) async {
      var openedMain = false;
      var openedMainHistory = false;
      Status? openedQuotedHistory;

      const status = Status(
        id: '100',
        mid: '100',
        textHtml: '主贴正文',
        createdAt: '',
        source: '',
        edited: true,
        user: User(id: 'u1', name: '作者'),
        retweeted: Status(
          id: '200',
          mid: '200',
          textHtml: '原博正文',
          createdAt: '',
          source: '',
          editCount: 2,
          user: User(id: 'u2', name: '原博主'),
        ),
      );

      await tester.pumpWidget(
        _host(
          Center(
            child: SizedBox(
              width: 360,
              child: StatusCard(
                status: status,
                showActions: false,
                onOpen: () => openedMain = true,
                onEditHistory: () => openedMainHistory = true,
                onQuotedEditHistory: (quoted) => openedQuotedHistory = quoted,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final tags = find.text('已编辑');
      expect(tags, findsNWidgets(2));

      await tester.tap(tags.first);
      await tester.pumpAndSettle();
      expect(openedMainHistory, isTrue);
      expect(openedMain, isFalse);

      await tester.tap(tags.last);
      await tester.pumpAndSettle();
      expect(openedQuotedHistory?.id, '200');
      expect(openedMain, isFalse);
    });

    testWidgets('EditHistoryPage 展示版本标签、支持分页续拉与出错重试', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = Settings(prefs);
      var failOnce = true;
      final pagesRequested = <int>[];

      await tester.pumpWidget(
        _host(
          EditHistoryPage(
            mid: '5001',
            loader: (page, loadedBefore) async {
              pagesRequested.add(page);
              if (failOnce) {
                failOnce = false;
                throw Exception('网络波动');
              }
              if (page == 1) {
                return const EditHistoryPageData(
                  total: 3,
                  hasMore: true,
                  versions: [
                    EditVersion(createdAt: '2026-11-28 12:30', textHtml: '第三版正文'),
                    EditVersion(
                      createdAt: '2026-11-28 12:15',
                      note: '编辑了可见范围：仅粉丝可见',
                    ),
                  ],
                );
              }
              return const EditHistoryPageData(
                total: 3,
                hasMore: false,
                versions: [
                  EditVersion(createdAt: '2026-11-28 12:00', textHtml: '第一版正文'),
                ],
              );
            },
          ),
          settings: settings,
        ),
      );
      await tester.pumpAndSettle();

      // 首次失败后显示错误与重试按钮。
      expect(find.text('无法加载编辑历史'), findsOneWidget);
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();

      expect(find.text('共 3 条编辑记录 · 最新版本在最上方'), findsOneWidget);
      expect(find.text('当前版本'), findsOneWidget);
      expect(find.text('第 2 版'), findsOneWidget);
      expect(find.text('编辑了可见范围：仅粉丝可见'), findsOneWidget);
      expect(find.text('加载更多编辑历史'), findsOneWidget);

      // 点击加载更多拉取第二页并显示初始版本与收尾提示。
      await tester.tap(find.text('加载更多编辑历史'));
      await tester.pumpAndSettle();

      expect(pagesRequested, [1, 1, 2]);
      expect(find.text('初始版本'), findsOneWidget);
      expect(find.text('已显示全部编辑历史'), findsOneWidget);
    });
  });
}
