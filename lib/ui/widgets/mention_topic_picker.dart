import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/composer_models.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import 'author_remark.dart';
import 'glyphs.dart';
import 'remote_image.dart';

/// 光标前的行内联想触发器：`@` 提及用户或 `#` 话题。
enum InlineTriggerKind { mention, topic }

class InlineTrigger {
  const InlineTrigger({
    required this.kind,
    required this.query,
    required this.start,
    required this.end,
  });

  final InlineTriggerKind kind;
  final String query;
  final int start;
  final int end;
}

/// 识别光标前最近的一个 `@xxx` 或未闭合的 `#xxx` 片段。
InlineTrigger? detectInlineTrigger(TextEditingValue value) {
  final sel = value.selection;
  if (!sel.isValid || !sel.isCollapsed) return null;
  final cursor = sel.baseOffset;
  if (cursor <= 0 || cursor > value.text.length) return null;
  final before = value.text.substring(0, cursor);

  final atIdx = before.lastIndexOf('@');
  final hashIdx = before.lastIndexOf('#');
  final idx = atIdx > hashIdx ? atIdx : hashIdx;
  if (idx < 0) return null;

  final fragment = before.substring(idx + 1);
  if (fragment.length > 24 ||
      fragment.contains('\n') ||
      fragment.contains('\r')) {
    return null;
  }
  if (idx == atIdx) {
    if (fragment.contains(' ') || fragment.contains(':')) return null;
    return InlineTrigger(
      kind: InlineTriggerKind.mention,
      query: fragment,
      start: idx,
      end: cursor,
    );
  }
  // `#` 遇到空格或已经闭合则不触发联想。
  if (fragment.contains(' ')) return null;
  // 若前面有奇数个 `#` 说明正处在打开的话题里。
  var count = 0;
  for (var i = 0; i < before.length; i++) {
    if (before[i] == '#') count++;
  }
  if (count.isEven) return null;
  return InlineTrigger(
    kind: InlineTriggerKind.topic,
    query: fragment,
    start: idx,
    end: cursor,
  );
}

/// 在光标处插入文本（若存在选区则替换选区）。
void insertTextAtCursor(TextEditingController controller, String insertion) {
  final value = controller.value;
  final text = value.text;
  final sel = value.selection;
  final start = sel.isValid ? sel.start.clamp(0, text.length) : text.length;
  final end = sel.isValid ? sel.end.clamp(0, text.length) : text.length;
  final nextText = text.replaceRange(start, end, insertion);
  final nextOffset = start + insertion.length;
  controller.value = TextEditingValue(
    text: nextText,
    selection: TextSelection.collapsed(offset: nextOffset),
  );
}

/// 用选中的联想文本替换触发片段（如 `@ab` → `@alice `）。
void replaceTriggerRange(
  TextEditingController controller,
  InlineTrigger trigger,
  String replacement,
) {
  final text = controller.text;
  final start = trigger.start.clamp(0, text.length);
  final end = trigger.end.clamp(start, text.length);
  final nextText = text.replaceRange(start, end, replacement);
  final nextOffset = start + replacement.length;
  controller.value = TextEditingValue(
    text: nextText,
    selection: TextSelection.collapsed(offset: nextOffset),
  );
}

/// 打开 `@提及` 选人弹窗，返回用户昵称（不带 `@`）。
Future<String?> showMentionPicker(BuildContext context) {
  return showFloatingDialog<String>(
    context: context,
    child: const _MentionPickerDialog(),
  );
}

/// 打开 `#话题#` 选择弹窗，返回话题标题（不带 `#`）。
Future<String?> showTopicPicker(BuildContext context) {
  return showFloatingDialog<String>(
    context: context,
    child: const _TopicPickerDialog(),
  );
}

class _MentionPickerDialog extends StatefulWidget {
  const _MentionPickerDialog();

  @override
  State<_MentionPickerDialog> createState() => _MentionPickerDialogState();
}

class _MentionPickerDialogState extends State<_MentionPickerDialog> {
  final TextEditingController _query = TextEditingController();
  Timer? _debounce;
  List<User> _items = const [];
  bool _loading = true;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _query.addListener(_scheduleSearch);
    unawaited(_search(''));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _scheduleSearch() {
    _debounce?.cancel();
    _debounce = Timer(
      const Duration(milliseconds: 220),
      () => unawaited(_search(_query.text)),
    );
  }

  Future<void> _search(String raw) async {
    final seq = ++_seq;
    setState(() => _loading = true);
    try {
      final list = await context.read<Repo>().mentionCandidates(raw);
      if (!mounted || seq != _seq) return;
      setState(() {
        _items = list;
        _loading = false;
      });
    } on Object {
      if (!mounted || seq != _seq) return;
      setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return AlertDialog(
      title: '提及用户',
      showRim: false,
      hasFields: true,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 260, maxWidth: 340),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SearchField(
              controller: _query,
              autofocus: true,
              hintText: '搜索昵称或从好友里选',
              onSubmitted: () => unawaited(_search(_query.text)),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 280,
              child: _loading && _items.isEmpty
                  ? const Center(child: ActivityIndicator(size: 20))
                  : _items.isEmpty
                  ? Center(
                      child: Text(
                        '没有找到匹配的用户',
                        style: AppTextStyle.footnote.of(context).copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ListView.builder(
                      itemCount: _items.length,
                      itemBuilder: (context, i) {
                        final user = _items[i];
                        final display = remarkNameOf(
                          context,
                          user.id,
                          user.name,
                        );
                        return PressSurface(
                          fill: const Color(0x00000000),
                          shape: AppShape.all(context.corner(AppCorner.sm)),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 8,
                          ),
                          onPressed: () => Navigator.of(context).pop(user.name),
                          child: Row(
                            children: [
                              Avatar(url: user.avatar, size: 34),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      display,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyle.subheadline
                                          .of(context, emphasized: true)
                                          .copyWith(color: scheme.onSurface),
                                    ),
                                    if (user.description.isNotEmpty)
                                      Text(
                                        user.description,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppTextStyle.caption2
                                            .of(context)
                                            .copyWith(
                                              color: scheme.onSurfaceVariant,
                                            ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TopicPickerDialog extends StatefulWidget {
  const _TopicPickerDialog();

  @override
  State<_TopicPickerDialog> createState() => _TopicPickerDialogState();
}

class _TopicPickerDialogState extends State<_TopicPickerDialog> {
  final TextEditingController _query = TextEditingController();
  Timer? _debounce;
  List<TopicSuggestion> _items = const [];
  bool _loading = true;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _query.addListener(_scheduleSearch);
    unawaited(_search(''));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _scheduleSearch() {
    _debounce?.cancel();
    _debounce = Timer(
      const Duration(milliseconds: 220),
      () => unawaited(_search(_query.text)),
    );
  }

  Future<void> _search(String raw) async {
    final seq = ++_seq;
    setState(() => _loading = true);
    try {
      final list = await context.read<Repo>().topicCandidates(raw);
      if (!mounted || seq != _seq) return;
      setState(() {
        _items = list;
        _loading = false;
      });
    } on Object {
      if (!mounted || seq != _seq) return;
      setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return AlertDialog(
      title: '插入话题',
      showRim: false,
      hasFields: true,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 260, maxWidth: 340),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SearchField(
              controller: _query,
              autofocus: true,
              hintText: '搜索或创建 #话题#',
              onSubmitted: () {
                final clean = _query.text.trim().replaceAll('#', '');
                if (clean.isNotEmpty) {
                  Navigator.of(context).pop(clean);
                }
              },
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 280,
              child: _loading && _items.isEmpty
                  ? const Center(child: ActivityIndicator(size: 20))
                  : _items.isEmpty
                  ? Center(
                      child: Text(
                        '输入关键词后回车插入话题',
                        style: AppTextStyle.footnote.of(context).copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ListView.builder(
                      itemCount: _items.length,
                      itemBuilder: (context, i) {
                        final topic = _items[i];
                        return PressSurface(
                          fill: const Color(0x00000000),
                          shape: AppShape.all(context.corner(AppCorner.sm)),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 9,
                          ),
                          onPressed: () => Navigator.of(context).pop(topic.title),
                          child: Row(
                            children: [
                              GlyphIcon(
                                HoboGlyphs.hash,
                                size: 17,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      topic.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyle.subheadline
                                          .of(context, emphasized: true)
                                          .copyWith(color: scheme.onSurface),
                                    ),
                                    if (topic.desc.isNotEmpty)
                                      Text(
                                        topic.desc,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppTextStyle.caption2
                                            .of(context)
                                            .copyWith(
                                              color: scheme.onSurfaceVariant,
                                            ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 编辑器内联联想条：输入 `@...` 或 `#...` 时直接浮在工具栏上方，点一下即替换。
class InlineSuggestionStrip extends StatefulWidget {
  const InlineSuggestionStrip({
    super.key,
    required this.trigger,
    required this.onPick,
  });

  final InlineTrigger trigger;
  final ValueChanged<String> onPick;

  @override
  State<InlineSuggestionStrip> createState() => _InlineSuggestionStripState();
}

class _InlineSuggestionStripState extends State<InlineSuggestionStrip> {
  Timer? _debounce;
  List<({String label, String insert, String avatar})> _items = const [];
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(InlineSuggestionStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.trigger.kind != widget.trigger.kind ||
        oldWidget.trigger.query != widget.trigger.query) {
      _schedule();
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _schedule() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 180), () => unawaited(_load()));
  }

  Future<void> _load() async {
    final seq = ++_seq;
    final repo = context.read<Repo>();
    try {
      if (widget.trigger.kind == InlineTriggerKind.mention) {
        final users = await repo.mentionCandidates(widget.trigger.query);
        if (!mounted || seq != _seq) return;
        setState(() {
          _items = [
            for (final u in users.take(12))
              (label: u.name, insert: '@${u.name} ', avatar: u.avatar),
          ];
        });
      } else {
        final topics = await repo.topicCandidates(widget.trigger.query);
        if (!mounted || seq != _seq) return;
        setState(() {
          _items = [
            for (final t in topics.take(12))
              (label: '#${t.title}#', insert: '#${t.title}# ', avatar: ''),
          ];
        });
      }
    } on Object {
      if (!mounted || seq != _seq) return;
      setState(() => _items = const []);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) return const SizedBox.shrink();
    final scheme = context.colorScheme;
    return SizedBox(
      height: 36,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 2),
        itemCount: _items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (context, i) {
          final item = _items[i];
          return GestureDetector(
            onTap: () => widget.onPick(item.insert),
            behavior: HitTestBehavior.opaque,
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: item.avatar.isEmpty ? 10 : 8,
                vertical: 6,
              ),
              decoration: ShapeDecoration(
                color: scheme.secondaryContainer.withValues(alpha: 0.6),
                shape: AppShape.full,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (item.avatar.isNotEmpty) ...[
                    Avatar(url: item.avatar, size: 18),
                    const SizedBox(width: 5),
                  ],
                  Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.caption1.of(context).copyWith(
                      fontSize: 12,
                      color: scheme.onSecondaryContainer,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
