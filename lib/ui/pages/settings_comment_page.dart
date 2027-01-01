import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/models.dart';
import '../../data/settings.dart';
import '../widgets/capsule.dart';
import '../widgets/comment_tile.dart';
import '../widgets/common.dart';

/// 评论区样式：卡片 / 融合版式切换 + 楼层间距与留白滑杆（含实时预览）。
class SettingsCommentPage extends StatelessWidget {
  const SettingsCommentPage({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    return HoboPage(
      title: '评论区样式',
      leading: const HoboBackButton(),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          0,
          pageTopInset(context),
          0,
          pageBottomInset(context),
        ),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 12, 16, 8),
            child: Text(
              '版式与间距',
              style: AppTextStyle.footnote
                  .of(context, emphasized: true)
                  .copyWith(
                    color: context.isM3
                        ? context.colorScheme.primary
                        : context.colorScheme.onSurfaceVariant,
                  ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: HoboCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  HoboCapsule<CommentStyle>(
                    value: settings.commentStyle,
                    onChanged: settings.applyCommentStyle,
                    segments: const [
                      (CommentStyle.card, '卡片'),
                      (CommentStyle.merged, '融合'),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    settings.commentStyle.summary,
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(color: context.colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 14),
                  Text('楼中楼排布', style: AppTextStyle.subheadline.of(context)),
                  const SizedBox(height: 8),
                  HoboCapsule<bool>(
                    value: settings.commentThreaded,
                    onChanged: settings.applyCommentThreaded,
                    segments: const [(true, '线程式'), (false, '平铺')],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    settings.commentThreaded
                        ? '多轨细竖线串联对话分支，点任意竖线折上层、点正文折自身。'
                        : '按顺序平铺展示回复，卡片与融合样式都会显示楼中楼预览。',
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(color: context.colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Text(
                        '行距与留白',
                        style: AppTextStyle.subheadline.of(context),
                      ),
                      const Spacer(),
                      Text(
                        '${(settings.commentSpacing * 100).round()}%',
                        style: AppTextStyle.caption1
                            .of(context)
                            .copyWith(
                              color: context.colorScheme.onSurfaceVariant,
                            ),
                      ),
                      if ((settings.commentSpacing - 1).abs() >= 0.001)
                        TextButton(
                          onPressed: () => settings.applyCommentSpacing(1),
                          child: const Text('重置'),
                        ),
                    ],
                  ),
                  // 滑杆直接调楼间距与楼内留白，下面的预览同一条数值，拖到哪看到哪。
                  Slider(
                    value: settings.commentSpacing.clamp(
                      minCommentSpacing,
                      maxCommentSpacing,
                    ),
                    min: minCommentSpacing,
                    max: maxCommentSpacing,
                    divisions: ((maxCommentSpacing - minCommentSpacing) * 20)
                        .round(),
                    onChanged: settings.applyCommentSpacing,
                  ),
                ],
              ),
            ),
          ),
          CommentStylePreview(
            style: settings.commentStyle,
            spacing: settings.commentSpacing,
            threaded: settings.commentThreaded,
          ),
        ],
      ),
    );
  }
}

/// 评论区样式预览：渲染的就是详情页那个 [CommentTile]，样例文字和博主固定。
class CommentStylePreview extends StatelessWidget {
  const CommentStylePreview({
    super.key,
    required this.style,
    this.spacing = 1,
    this.threaded = true,
  });

  final CommentStyle style;

  /// 与滑杆同一个数值：拖到哪，下面这一楼就松/紧到哪。
  final double spacing;

  /// 楼中楼是否展示为多轨线程式预览。
  final bool threaded;

  static const _author = User(id: 'preview-author', name: '深思');
  static const _reply1 = Comment(
    id: 'preview-reply-1',
    user: User(id: 'preview-u2', name: '刹那之夜'),
    textHtml: '这条是楼中楼回复的样例',
  );
  static const _reply2 = Comment(
    id: 'preview-reply-2',
    user: User(id: 'preview-u3', name: '瓜哒老付'),
    textHtml: '回复上一条的样例',
    reply: _reply1,
  );
  static const _reply3 = Comment(
    id: 'preview-reply-3',
    user: _author,
    textHtml: '楼主要回复你了',
    reply: _reply2,
  );
  static const _comment = Comment(
    id: 'preview-comment',
    textHtml: '生命宇宙以及一切',
    user: _author,
    createdAt: '刚刚',
    likes: 42,
    replyCount: 3,
    // 三条带父子关系的样例：线程式看多轨竖线，平铺看原来的预览块。
    replies: [_reply1, _reply2, _reply3],
  );

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Row(
              children: [
                Text(
                  '预览',
                  style: AppTextStyle.footnote
                      .of(context, emphasized: true)
                      .copyWith(color: scheme.onSurfaceVariant),
                ),
                const SizedBox(width: 8),
                Text(
                  '${style.label} · ${threaded ? '线程楼中楼' : '平铺楼中楼'}',
                  style: AppTextStyle.caption1
                      .of(context)
                      .copyWith(color: scheme.primary),
                ),
              ],
            ),
          ),
          CommentTile(
            comment: _comment,
            authorId: _author.id,
            style: style,
            spacing: spacing,
            threadedStyle: threaded,
            onOpenReplies: () {},
          ),
        ],
      ),
    );
  }
}
