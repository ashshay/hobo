import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/block_rules.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/chrome.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/detail_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/status_card.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeReadsRepo extends Repo {
  _FakeReadsRepo({
    required super.store,
    required super.settings,
    required super.followTags,
    required this.mobileStatus,
    this.desktopStatus,
  });

  final Status mobileStatus;
  final Status? desktopStatus;
  int desktopCalls = 0;

  @override
  Future<Status?> detail(String id, {bool force = false}) async => mobileStatus;

  @override
  Future<Status?> detailDesktop(String id) async {
    desktopCalls++;
    return desktopStatus;
  }

  @override
  Future<CommentPage> comments(
    String id, {
    required String mid,
    String uid = '',
    CommentSort sort = CommentSort.hot,
    String? maxId,
    int maxIdType = 0,
    int page = 1,
    bool force = false,
  }) async {
    return const CommentPage([], '', 0, 0);
  }
}

void main() {
  late Directory tmp;
  late Settings settings;
  late Store store;
  late FollowTags tags;
  late BlockList blockList;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    tmp = Directory.systemTemp.createTempSync('hobo_detail_reads_badge_test_');
    settings = Settings(prefs);
    store = await Store.open(tmp);
    tags = FollowTags(store);
    blockList = BlockList(store, settings);
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Widget wrapHost(_FakeReadsRepo repo, Widget home) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        Provider.value(value: store),
        ChangeNotifierProvider.value(value: tags),
        ChangeNotifierProvider<Repo>.value(value: repo),
        ChangeNotifierProvider.value(value: blockList),
        ChangeNotifierProvider(create: (_) => ChromeController()),
      ],
      child: PrismApp(
        theme: hoboTheme(brightness: Brightness.dark, accentArgb: 0),
        localizationsDelegates: HoboUiLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        locale: const Locale('zh', 'CN'),
        builder: (context, inner) => ViewScope(
          size: MediaQuery.sizeOf(context),
          isMobile: true,
          child: inner ?? const SizedBox.shrink(),
        ),
        home: home,
      ),
    );
  }

  Status makeStatus({int reads = 0, int editCount = 0}) => Status.from({
    'id': '6001',
    'mid': '6001',
    'text': '一条测试阅读量的微博',
    'created_at': '刚刚',
    'source': 'Hobo',
    'reads_count': reads,
    'edit_count': editCount,
    'user': {'id': '99', 'screen_name': '一个比较长的作者昵称用来测试窄屏'},
  })!;

  test('Status 正确解析、拷贝与序列化多种阅读量字段', () {
    expect(makeStatus(reads: 5667).reads, 5667);
    expect(
      Status.from({'id': '1', 'reads_count': '12.3万'})!.reads,
      123000,
    );
    expect(Status.from({'id': '2', 'read_count': '880'})!.reads, 880);
    expect(Status.from({'id': '3', 'readsCount': 4200})!.reads, 4200);

    final s = makeStatus(reads: 15000);
    expect(s.toJson()['reads_count'], 15000);
    expect(s.copyWith(liked: true).reads, 15000);
    expect(makeStatus(reads: 0).toJson().containsKey('reads_count'), isFalse);
  });

  testWidgets('详情页卡片右上角显示阅读量标签，列表卡片不显示', (tester) async {
    final status = makeStatus(reads: 12400);
    final repo = _FakeReadsRepo(
      store: store,
      settings: settings,
      followTags: tags,
      mobileStatus: status,
    );
    addTearDown(repo.dispose);

    // 列表态不显示阅读量标签
    await tester.pumpWidget(
      wrapHost(repo, StatusCard(status: status, showActions: false)),
    );
    await tester.pumpAndSettle();
    expect(find.text('阅读 1.2万'), findsNothing);

    // 详情页卡片右上角显示阅读量标签且无需补拉桌面端
    await tester.pumpWidget(
      wrapHost(repo, const DetailPage(statusId: '6001', mid: '6001')),
    );
    await tester.pumpAndSettle();
    expect(find.text('阅读 1.2万'), findsOneWidget);
    expect(repo.desktopCalls, 0);

    final cardRect = tester.getRect(find.byType(StatusCard));
    final badgeRect = tester.getRect(find.text('阅读 1.2万'));
    expect(badgeRect.right, lessThanOrEqualTo(cardRect.right));
    expect(badgeRect.center.dx, greaterThan(cardRect.center.dx));
    expect(badgeRect.top, lessThan(cardRect.top + 80));
  });

  testWidgets('移动端详情缺少阅读量时静默从桌面端补齐，与已编辑标签窄屏不溢出', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = _FakeReadsRepo(
      store: store,
      settings: settings,
      followTags: tags,
      mobileStatus: makeStatus(reads: 0, editCount: 2),
      desktopStatus: makeStatus(reads: 5667, editCount: 2),
    );
    addTearDown(repo.dispose);

    await tester.pumpWidget(
      wrapHost(repo, const DetailPage(statusId: '6001', mid: '6001')),
    );
    await tester.pumpAndSettle();

    expect(repo.desktopCalls, 1);
    expect(find.text('阅读 5667'), findsOneWidget);
    expect(find.text('已编辑'), findsWidgets);
    expect(tester.takeException(), isNull);

    // 验证阅读量与已编辑标签在卡片右上角竖排叠放（节省横向空间）。
    final headerTags = find.byKey(const ValueKey('status-header-trailing-tags'));
    expect(headerTags, findsOneWidget);
    final readsRect = tester.getRect(
      find.descendant(of: headerTags, matching: find.text('阅读 5667')),
    );
    final editedRect = tester.getRect(
      find.descendant(of: headerTags, matching: find.text('已编辑')),
    );
    expect(editedRect.top, greaterThanOrEqualTo(readsRect.bottom));
  });

  testWidgets('详情页优先保留列表带入的阅读量；均为 0 时不显示标签', (tester) async {
    final repo = _FakeReadsRepo(
      store: store,
      settings: settings,
      followTags: tags,
      mobileStatus: makeStatus(reads: 0),
      desktopStatus: makeStatus(reads: 0),
    );
    addTearDown(repo.dispose);

    // 列表带入 reads=3200 时即使移动端详情返回 0 也保留
    await tester.pumpWidget(
      wrapHost(
        repo,
        DetailPage(
          statusId: '6001',
          mid: '6001',
          status: makeStatus(reads: 3200),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('阅读 3200'), findsOneWidget);

    // 双方均为 0 时隐藏标签（换 key 模拟新打开一条无阅读量的详情页）
    await tester.pumpWidget(
      wrapHost(
        repo,
        const DetailPage(
          key: ValueKey('zero'),
          statusId: '6002',
          mid: '6002',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('阅读 '), findsNothing);
  });
}
