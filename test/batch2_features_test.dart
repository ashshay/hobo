import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Settings 默认评论排序持久化', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final s1 = Settings(prefs);
    expect(s1.defaultCommentSort, CommentSort.hot);
    s1.applyDefaultCommentSort(CommentSort.time);
    final s2 = Settings(prefs);
    expect(s2.defaultCommentSort, CommentSort.time);
  });

  test('Status 解析头条文章卡片与 extractArticleId', () {
    expect(
      extractArticleId('https://weibo.com/ttarticle/p/show?id=2309401234567890'),
      '2309401234567890',
    );
    expect(
      extractArticleId(
        'https://card.weibo.com/article/m/show/id/2309409876543210',
      ),
      '2309409876543210',
    );
    final status = Status.from({
      'id': '100',
      'mid': '100',
      'text': '转发长文',
      'page_info': {
        'type': 'article',
        'page_title': '深度解析 Flutter 渲染',
        'content1': '作者A',
        'content2': '这是一篇摘要',
        'page_url': 'https://card.weibo.com/article/m/show/id/2309401112223334',
        'page_pic': {'url': 'https://wx1.sinaimg.cn/large/cover.jpg'},
      },
    })!;
    expect(status.article, isNotNull);
    expect(status.article!.title, '深度解析 Flutter 渲染');
    expect(status.article!.articleId, '2309401112223334');
    expect(status.article!.summary, '这是一篇摘要');
    expect(status.webCard, isNull);

    // 序列化往返保持文章卡片
    final roundTrip = Status.from(status.toJson())!;
    expect(roundTrip.article?.articleId, '2309401112223334');
  });

  test('Status 解析网页摘要卡、POI 与置顶标识', () {
    final status = Status.from({
      'id': '200',
      'mid': '200',
      'text': '来看看这篇网页',
      'mblogtype': 1,
      'page_info': {
        'type': 'webpage',
        'page_title': 'GitHub 开源仓库',
        'page_url': 'https://github.com/ashshay/hobo',
        'page_pic': {'url': 'https://example.com/thumb.jpg'},
      },
      'tag_struct': [
        {
          'tag_type': 1,
          'oid': '100101B2094757D06EA6FE419C',
          'tag_name': '上海·外滩',
          'tag_scheme': 'https://m.weibo.cn/p/100101B2094757D06EA6FE419C',
        },
      ],
    })!;
    expect(status.isTop, isTrue);
    expect(status.poiName, '上海·外滩');
    expect(status.webCard, isNotNull);
    expect(status.webCard!.title, 'GitHub 开源仓库');
    expect(status.webCard!.site, 'github.com');

    final roundTrip = Status.from(status.toJson())!;
    expect(roundTrip.isTop, isTrue);
    expect(roundTrip.poiName, '上海·外滩');
    expect(roundTrip.webCard?.url, 'https://github.com/ashshay/hobo');
  });

  test('parseArticleDetail 与 AttitudeItem 解析', () {
    final detail = parseArticleDetail(
      {
        'data': {
          'title': '测试标题',
          'content': '<p>第一段</p><p>第二段</p>',
          'read_count': '1.2万',
          'userinfo': {'id': '9', 'screen_name': '博主甲'},
        },
      },
      fallbackTitle: '兜底标题',
      fallbackUrl: 'https://example.com',
    );
    expect(detail, isNotNull);
    expect(detail!.title, '测试标题');
    expect(detail.author?.name, '博主甲');
    expect(detail.readCount, '1.2万');

    final att = AttitudeItem.from({
      'id': '77',
      'created_at': '刚刚',
      'user': {'id': '88', 'screen_name': '点赞人'},
    });
    expect(att?.id, '77');
    expect(att?.user?.name, '点赞人');
  });
}
