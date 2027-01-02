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
  if (fragment.contains(' ')) return null;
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
  controller.value = TextEditingValue(
    text: text.replaceRange(start, end, insertion),
    selection: TextSelection.collapsed(offset: start + insertion.length),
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
  controller.value = TextEditingValue(
    text: text.replaceRange(start, end, replacement),
    selection: TextSelection.collapsed(offset: start + replacement.length),
  );
}

/// 打开 `@提及` 选人弹窗，返回用户昵称（不带 `@`）。
Future<String?> showMentionPicker(BuildContext context) {
  return showFloatingDialog<String>(
    context: context,
    child: _SearchPickerDialog<User>(
      title: '提及用户',
      hintText: '搜索昵称或从好友里选',
      emptyText: '没有找到匹配的用户',
      fetch: (repo, q) => repo.mentionCandidates(q),
      itemPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      itemValue: (u) => u.name,
      leadingOf: (ctx, u) => Avatar(url: u.avatar, size: 34),
      leadingGap: 10,
      titleOf: (ctx, u) => remarkNameOf(ctx, u.id, u.name),
      subtitleOf: (u) => u.description,
    ),
  );
}

/// 打开 `#话题#` 选择弹窗，返回话题标题（不带 `#`）。
Future<String?> showTopicPicker(BuildContext context) {
  return showFloatingDialog<String>(
    context: context,
    child: _SearchPickerDialog<TopicSuggestion>(
      title: '插入话题',
      hintText: '搜索或创建 #话题#',
      emptyText: '输入关键词后回车插入话题',
      fetch: (repo, q) => repo.topicCandidates(q),
      itemPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
      itemValue: (t) => t.title,
      leadingOf: (ctx, _) =>
          GlyphIcon(HoboGlyphs.hash, size: 17, color: ctx.colorScheme.primary),
      leadingGap: 8,
      titleOf: (_, t) => t.title,
      subtitleOf: (t) => t.desc,
      submitRaw: (raw) => raw.trim().replaceAll('#', ''),
    ),
  );
}

class _SearchPickerDialog<T> extends StatefulWidget {
  const _SearchPickerDialog({
    required this.title,
    required this.hintText,
    required this.emptyText,
    required this.fetch,
    required this.itemPadding,
    required this.itemValue,
    required this.leadingOf,
    required this.leadingGap,
    required this.titleOf,
    required this.subtitleOf,
    this.submitRaw,
  });

  final String title;
  final String hintText;
  final String emptyText;
  final Future<List<T>> Function(Repo repo, String query) fetch;
  final EdgeInsets itemPadding;
  final String Function(T item) itemValue;
  final Widget Function(BuildContext context, T item) leadingOf;
  final double leadingGap;
  final String Function(BuildContext context, T item) titleOf;
  final String Function(T item) subtitleOf;
  final String Function(String raw)? submitRaw;

  @override
  State<_SearchPickerDialog<T>> createState() => _SearchPickerDialogState<T>();
}

class _SearchPickerDialogState<T> extends State<_SearchPickerDialog<T>> {
  final TextEditingController _query = TextEditingController();
  Timer? _debounce;
  List<T> _items = const [];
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
      final list = await widget.fetch(context.read<Repo>(), raw);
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
      title: widget.title,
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
              hintText: widget.hintText,
              onSubmitted: () {
                final rawSubmit = widget.submitRaw;
                if (rawSubmit != null) {
                  final clean = rawSubmit(_query.text);
                  if (clean.isNotEmpty) Navigator.of(context).pop(clean);
                } else {
                  unawaited(_search(_query.text));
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
                        widget.emptyText,
                        style: AppTextStyle.footnote.of(context).copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ListView.builder(
                      itemCount: _items.length,
                      itemBuilder: (context, i) {
                        final item = _items[i];
                        final subtitle = widget.subtitleOf(item);
                        return PressSurface(
                          fill: const Color(0x00000000),
                          shape: AppShape.all(context.corner(AppCorner.sm)),
                          padding: widget.itemPadding,
                          onPressed: () =>
                              Navigator.of(context).pop(widget.itemValue(item)),
                          child: Row(
                            children: [
                              widget.leadingOf(context, item),
                              SizedBox(width: widget.leadingGap),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      widget.titleOf(context, item),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyle.subheadline
                                          .of(context, emphasized: true)
                                          .copyWith(color: scheme.onSurface),
                                    ),
                                    if (subtitle.isNotEmpty)
                                      Text(
                                        subtitle,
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
      final List<({String label, String insert, String avatar})> next;
      if (widget.trigger.kind == InlineTriggerKind.mention) {
        final users = await repo.mentionCandidates(widget.trigger.query);
        next = [
          for (final u in users.take(12))
            (label: u.name, insert: '@${u.name} ', avatar: u.avatar),
        ];
      } else {
        final topics = await repo.topicCandidates(widget.trigger.query);
        next = [
          for (final t in topics.take(12))
            (label: '#${t.title}#', insert: '#${t.title}# ', avatar: ''),
        ];
      }
      if (!mounted || seq != _seq) return;
      setState(() => _items = next);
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
