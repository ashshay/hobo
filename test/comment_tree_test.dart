import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/core/comment_tree.dart';
import 'package:hobo/data/models.dart';

const _rootAuthor = User(id: 'lz', name: '楼主');
const _alice = User(id: 'a', name: 'Alice');
const _bob = User(id: 'b', name: 'Bob');
const _carol = User(id: 'c', name: 'Carol');

Comment _c(
  String id, {
  User author = _alice,
  String replyToId = '',
  User? replyToAuthor,
  int createdTime = 0,
  String text = '',
}) => Comment(
  id: id,
  textHtml: text.isEmpty ? id : text,
  user: author,
  createdAt: '$createdTime',
  reply: replyToId.isEmpty
      ? null
      : Comment(id: replyToId, user: replyToAuthor ?? _alice),
);

List<ThreadedCommentItem> _items(CommentTreeResult r) =>
    r.entries.whereType<ThreadedCommentItem>().toList();

void main() {
  group('CommentTreeBuilder 核心建树与展平', () {
    test('支持乱序到达归位、多级缩进与连续卡片 groupPosition 标记', () {
      final res = CommentTreeBuilder.build(
        rootCommentId: 'root',
        rootAuthor: _rootAuthor,
        orderBy: 'ts',
        rawComments: [
          // 故意把子孙放到父节点前面。
          _c(
            'n1-1-1',
            author: _carol,
            replyToId: 'n1-1',
            replyToAuthor: _bob,
            createdTime: 30,
          ),
          _c('n2', author: _bob, createdTime: 50),
          _c(
            'n1-1',
            author: _bob,
            replyToId: 'n1',
            replyToAuthor: _alice,
            createdTime: 20,
          ),
          _c('n1', author: _alice, createdTime: 10),
        ],
      );

      final items = _items(res);
      expect(items.map((e) => e.comment.id).toList(), [
        'n1',
        'n1-1',
        'n1-1-1',
        'n2',
      ]);
      expect(items[0].depth, 0);
      expect(items[0].ancestorIds, isEmpty);
      expect(items[0].groupPosition, ThreadGroupPosition.first);

      expect(items[1].depth, 1);
      expect(items[1].ancestorIds, ['n1']);
      expect(items[1].groupPosition, ThreadGroupPosition.middle);
      expect(items[1].showReplyTo, isFalse);

      expect(items[2].depth, 2);
      expect(items[2].ancestorIds, ['n1', 'n1-1']);
      expect(items[2].groupPosition, ThreadGroupPosition.last);
      expect(items[2].showReplyTo, isFalse);

      expect(items[3].depth, 0);
      expect(items[3].groupPosition, ThreadGroupPosition.single);
    });

    test('屏蔽父节点时静默上提子节点并强制显示 ▸ 回复对象，不留占位行', () {
      final res = CommentTreeBuilder.build(
        rootCommentId: 'root',
        rootAuthor: _rootAuthor,
        orderBy: 'ts',
        rawComments: [
          _c('p', author: _alice, createdTime: 10),
          _c(
            'blocked',
            author: _bob,
            replyToId: 'p',
            replyToAuthor: _alice,
            createdTime: 20,
          ),
          _c(
            'child',
            author: _carol,
            replyToId: 'blocked',
            replyToAuthor: _bob,
            createdTime: 30,
          ),
          _c(
            'grand',
            author: _alice,
            replyToId: 'child',
            replyToAuthor: _carol,
            createdTime: 40,
          ),
        ],
        isBlocked: (c) => c.id == 'blocked',
      );

      final items = _items(res);
      expect(res.hiddenByBlockCount, 1);
      expect(items.map((e) => e.comment.id).toList(), ['p', 'child', 'grand']);

      expect(items[1].depth, 1);
      expect(items[1].ancestorIds, ['p']);
      expect(items[1].parentPromoted, isTrue);
      expect(items[1].showReplyTo, isTrue);

      expect(items[2].depth, 2);
      expect(items[2].parentPromoted, isFalse);
      expect(items[2].showReplyTo, isFalse);
    });

    test('紧邻真实父节点隐藏 ▸ 回复对象；隔开兄弟子树时保留 ▸ 回复对象', () {
      final res = CommentTreeBuilder.build(
        rootCommentId: 'root',
        rootAuthor: _rootAuthor,
        orderBy: 'ts',
        rawComments: [
          _c('p', author: _alice, createdTime: 10),
          _c(
            'b1',
            author: _bob,
            replyToId: 'p',
            replyToAuthor: _alice,
            createdTime: 20,
          ),
          _c(
            'b1-c',
            author: _carol,
            replyToId: 'b1',
            replyToAuthor: _bob,
            createdTime: 25,
          ),
          _c(
            'b2',
            author: _rootAuthor,
            replyToId: 'p',
            replyToAuthor: _alice,
            createdTime: 30,
          ),
        ],
      );

      final items = _items(res);
      expect(items.map((e) => e.comment.id).toList(), [
        'p',
        'b1',
        'b1-c',
        'b2',
      ]);
      expect(items[1].showReplyTo, isFalse);
      expect(items[2].showReplyTo, isFalse);
      expect(items[3].showReplyTo, isTrue);
    });

    test('孤儿节点挂顶层并保留 ▸ 回复对象；父节点后续合并后自动归位', () {
      final partial = CommentTreeBuilder.build(
        rootCommentId: 'root',
        rootAuthor: _rootAuthor,
        rawComments: [
          _c(
            'orphan',
            author: _bob,
            replyToId: 'missing-parent',
            replyToAuthor: _alice,
            createdTime: 20,
          ),
        ],
      );
      final o = _items(partial).single;
      expect(o.depth, 0);
      expect(o.isOrphan, isTrue);
      expect(o.showReplyTo, isTrue);

      final complete = CommentTreeBuilder.build(
        rootCommentId: 'root',
        rootAuthor: _rootAuthor,
        rawComments: [
          _c(
            'orphan',
            author: _bob,
            replyToId: 'missing-parent',
            replyToAuthor: _alice,
            createdTime: 20,
          ),
          _c('missing-parent', author: _alice, createdTime: 10),
        ],
      );
      final items = _items(complete);
      expect(items.map((e) => e.comment.id).toList(), [
        'missing-parent',
        'orphan',
      ]);
      expect(items[1].depth, 1);
      expect(items[1].isOrphan, isFalse);
      expect(items[1].showReplyTo, isFalse);
    });

    test('孤立环路自动破环不死循环', () {
      final res = CommentTreeBuilder.build(
        rootCommentId: 'root',
        rootAuthor: _rootAuthor,
        rawComments: [
          _c('x', replyToId: 'y', createdTime: 10),
          _c('y', replyToId: 'x', createdTime: 20),
        ],
      );
      final items = _items(res);
      expect(items.length, 2);
      expect(items.first.depth, 0);
      expect(items.first.isOrphan, isTrue);
    });

    test('score 排序顶层保持服务端顺序、分支内按时间正序；ts 排序全树时间正序', () {
      final raw = [
        _c('hot-first', createdTime: 500),
        _c('hot-second', createdTime: 100),
        _c(
          'child-late',
          replyToId: 'hot-first',
          replyToAuthor: _alice,
          createdTime: 900,
        ),
        _c(
          'child-early',
          replyToId: 'hot-first',
          replyToAuthor: _alice,
          createdTime: 600,
        ),
      ];

      final byScore = _items(
        CommentTreeBuilder.build(
          rootCommentId: 'root',
          rootAuthor: _rootAuthor,
          orderBy: 'score',
          rawComments: raw,
        ),
      );
      expect(byScore.map((e) => e.comment.id).toList(), [
        'hot-first',
        'child-early',
        'child-late',
        'hot-second',
      ]);

      final byTs = _items(
        CommentTreeBuilder.build(
          rootCommentId: 'root',
          rootAuthor: _rootAuthor,
          orderBy: 'ts',
          rawComments: raw,
        ),
      );
      expect(byTs.map((e) => e.comment.id).toList(), [
        'hot-second',
        'hot-first',
        'child-early',
        'child-late',
      ]);
    });

    test('折叠态隐藏所有子孙并准确统计 hiddenDescendantCount', () {
      final res = CommentTreeBuilder.build(
        rootCommentId: 'root',
        rootAuthor: _rootAuthor,
        orderBy: 'ts',
        collapsedIds: const {'n1'},
        rawComments: [
          _c('n1', createdTime: 10),
          _c('n1-1', replyToId: 'n1', replyToAuthor: _alice, createdTime: 20),
          _c(
            'n1-1-1',
            replyToId: 'n1-1',
            replyToAuthor: _alice,
            createdTime: 30,
          ),
          _c('n2', createdTime: 40),
        ],
      );

      final items = _items(res);
      expect(items.map((e) => e.comment.id).toList(), ['n1', 'n2']);
      expect(items[0].isCollapsed, isTrue);
      expect(items[0].hiddenDescendantCount, 2);
      expect(items[0].groupPosition, ThreadGroupPosition.single);
    });

    test('超过 maxVisualDepth 收为 ContinueThreadEntry，钻取后全宽展开并支持锚点聚焦', () {
      final raw = <Comment>[
        for (var d = 0; d <= 7; d++)
          _c(
            'd$d',
            replyToId: d == 0 ? 'root' : 'd${d - 1}',
            replyToAuthor: d == 0 ? _rootAuthor : _alice,
            createdTime: (d + 1) * 10,
          ),
      ];

      final res = CommentTreeBuilder.build(
        rootCommentId: 'root',
        rootAuthor: _rootAuthor,
        orderBy: 'ts',
        maxVisualDepth: 5,
        rawComments: raw,
      );
      expect(res.entries.length, 6);
      expect(res.entries.last, isA<ContinueThreadEntry>());
      final cont = res.entries.last as ContinueThreadEntry;
      expect(cont.parentComment.id, 'd4');
      expect(cont.hiddenCount, 3);
      expect(cont.depth, 5);
      expect(cont.ancestorIds, ['d0', 'd1', 'd2', 'd3', 'd4']);
      expect(cont.groupPosition, ThreadGroupPosition.last);

      final focused = CommentTreeBuilder.build(
        rootCommentId: 'root',
        rootAuthor: _rootAuthor,
        orderBy: 'ts',
        maxVisualDepth: 5,
        focusCommentId: 'd4',
        rawComments: raw,
      );
      expect(focused.focusComment?.id, 'd4');
      final fItems = _items(focused);
      expect(fItems.map((e) => e.comment.id).toList(), ['d5', 'd6', 'd7']);
      expect(fItems[0].depth, 0);
      expect(fItems[0].showReplyTo, isFalse);

      final stack = res.focusStackForAnchor('d7', maxVisualDepth: 5);
      expect(stack, ['d3']);
    });

    test('buildPreviewThreadRows 递归展开预览并支持显式限额', () {
      final sample = [
        _c('p1', createdTime: 10),
        _c('p2', replyToId: 'p1', replyToAuthor: _alice, createdTime: 20),
        _c('p3', replyToId: 'p2', replyToAuthor: _alice, createdTime: 30),
        _c('p4', replyToId: 'p3', replyToAuthor: _alice, createdTime: 40),
      ];
      final rows = CommentTreeBuilder.buildPreviewThreadRows(
        rootCommentId: 'root',
        rootAuthor: _rootAuthor,
        previewComments: sample,
      );
      expect(rows.length, 4);
      expect(rows.map((r) => r.depth).toList(), [0, 1, 2, 3]);

      final capped = CommentTreeBuilder.buildPreviewThreadRows(
        rootCommentId: 'root',
        rootAuthor: _rootAuthor,
        previewComments: sample,
        limit: 3,
        maxDepth: 2,
      );
      expect(capped.length, 3);
      expect(capped.map((r) => r.depth).toList(), [0, 1, 2]);
    });

    test('无 reply_comment 时从正文「回复@昵称:」自动推断父评论并还原多级树', () {
      expect(
        extractReplyTargetName("回复<a href='/n/霍利杰2013'>@霍利杰2013</a>:对对对"),
        '霍利杰2013',
      );
      expect(
        extractReplyTargetName(
          '回复<a href=/n/词正 usercard="name=@词正">@词正</a>：没错',
        ),
        '词正',
      );
      expect(extractReplyTargetName('普通评论提及@词正'), isNull);

      const uA = User(id: 'ua', name: '词正');
      const uB = User(id: 'ub', name: '霍利杰2013');
      final res = CommentTreeBuilder.build(
        rootCommentId: 'root',
        rootAuthor: _rootAuthor,
        orderBy: 'score',
        rawComments: [
          // 模拟 hotFlowChild 倒序返回且不含 reply_comment
          const Comment(
            id: 'c3',
            textHtml: "回复<a href='/n/霍利杰2013'>@霍利杰2013</a>:对对对",
            user: uA,
            createdAt: '3000',
          ),
          const Comment(
            id: 'c2',
            textHtml: "回复<a href='/n/词正'>@词正</a>:对，这里有链接",
            user: uB,
            createdAt: '2000',
          ),
          const Comment(
            id: 'c1',
            textHtml: '第一层评论正文',
            user: uA,
            createdAt: '1000',
          ),
        ],
      );

      final items = _items(res);
      expect(items.map((e) => e.comment.id).toList(), ['c1', 'c2', 'c3']);
      expect(items[0].depth, 0);
      expect(items[1].depth, 1);
      expect(items[1].ancestorIds, ['c1']);
      expect(items[2].depth, 2);
      expect(items[2].ancestorIds, ['c1', 'c2']);
    });
  });
}
