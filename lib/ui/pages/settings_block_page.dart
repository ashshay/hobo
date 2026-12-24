import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/block_rules.dart';
import '../../data/settings.dart';
import '../routes.dart';
import '../widgets/capsule.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';

/// 屏蔽与白名单设置页：关键词 / 正则 / 用户（优先 UID）/ 话题规则管理。
class SettingsBlockPage extends StatefulWidget {
  const SettingsBlockPage({super.key});

  @override
  State<SettingsBlockPage> createState() => _SettingsBlockPageState();
}

class _SettingsBlockPageState extends State<SettingsBlockPage> {
  final TextEditingController _search = TextEditingController();
  bool _searching = false;
  String _keyword = '';
  int _modeFilter = 0; // 0=全部, 1=屏蔽, 2=白名单

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _openEditor({BlockRule? existing}) async {
    final result = await showFloatingDialog<BlockRule>(
      context: context,
      child: _BlockRuleEditorDialog(existing: existing),
    );
    if (result == null || !mounted) return;
    final list = context.read<BlockList>();
    if (existing != null && existing.id > 0) {
      list.updateRule(result);
      showHoboToast(context, '已更新规则');
    } else {
      list.addRule(
        type: result.type,
        value: result.value,
        label: result.label,
        isRegex: result.isRegex,
        isWhitelist: result.isWhitelist,
      );
      showHoboToast(
        context,
        result.isWhitelist ? '已添加白名单规则' : '已添加屏蔽规则',
      );
    }
  }

  String _typeLabel(BlockRule r) {
    final base = r.type == BlockRuleType.keyword && r.isRegex
        ? '正则'
        : r.type.label;
    return r.isWhitelist ? '白名单·$base' : base;
  }

  String? _ruleSubtitle(BlockRule r) {
    final parts = <String>[
      if (r.type == BlockRuleType.user && r.label.isNotEmpty) 'UID ${r.value}',
      if (r.type == BlockRuleType.keyword && r.isRegex) '正则表达式',
      if (!r.isWhitelist && r.hitCount > 0) '已命中 ${r.hitCount} 次',
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  Future<void> _showMoreMenu(BlockList blockList) async {
    await showHoboActionSheet(
      context,
      title: '规则工具',
      actions: [
        (
          '导出规则（复制 JSON）',
          () => copyText(context, blockList.exportRulesJson()),
        ),
        (
          '导入规则 JSON',
          () => _importRulesDialog(blockList),
        ),
        if (blockList.rules.any((r) => r.hitCount > 0))
          (
            '清零命中统计',
            () {
              blockList.resetHitCounts();
              showHoboToast(context, '命中统计已清零');
            },
          ),
      ],
    );
  }

  Future<void> _importRulesDialog(BlockList blockList) async {
    final raw = await showFloatingDialog<String>(
      context: context,
      child: const _ImportBlockRulesDialog(),
    );
    if (raw == null || raw.trim().isEmpty || !mounted) return;
    try {
      final count = blockList.importRulesJson(raw);
      showHoboToast(context, '已导入 $count 条规则');
    } on Object catch (e) {
      showHoboToast(context, '导入失败：$e', level: BannerLevel.error);
    }
  }

  List<BlockRule> _filtered(List<BlockRule> all) {
    final q = _keyword.trim().toLowerCase();
    return [
      for (final r in all)
        if ((_modeFilter == 0 ||
                (_modeFilter == 1 && !r.isWhitelist) ||
                (_modeFilter == 2 && r.isWhitelist)) &&
            (q.isEmpty ||
                r.value.toLowerCase().contains(q) ||
                r.label.toLowerCase().contains(q)))
          r,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    final blockList = context.watch<BlockList>();
    final scheme = context.colorScheme;
    final visible = _filtered(blockList.rules);

    return HoboPage(
      title: _searching ? '' : '屏蔽与白名单',
      titleWidget: _searching
          ? SearchField(
              controller: _search,
              autofocus: true,
              hintText: '搜索关键词 / 用户 / 话题规则',
              onChanged: (v) => setState(() => _keyword = v),
              onSubmitted: () => setState(() => _keyword = _search.text),
            )
          : null,
      leading: const HoboBackButton(),
      actions: _searching
          ? [
              TextButton(
                onPressed: () {
                  _search.clear();
                  setState(() {
                    _searching = false;
                    _keyword = '';
                  });
                },
                child: const Text('取消'),
              ),
            ]
          : [
              if (blockList.rules.isNotEmpty)
                IconButton(
                  onPressed: () => setState(() => _searching = true),
                  tooltip: '搜索规则',
                  icon: const GlyphIcon(Glyphs.search, size: 19),
                ),
              IconButton(
                onPressed: () => _openEditor(),
                tooltip: '添加规则',
                icon: const GlyphIcon(HoboGlyphs.add, size: 22),
              ),
              IconButton(
                onPressed: () => _showMoreMenu(blockList),
                tooltip: '更多',
                icon: const GlyphIcon(HoboGlyphs.more, size: 22),
              ),
            ],
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          0,
          pageTopInset(context),
          0,
          pageBottomInset(context),
        ),
        children: [
          HoboSection(
            title: '总开关',
            children: [
              HoboRow(
                title: '启用屏蔽规则',
                subtitle: '作用于信息流、转发块、评论、楼中楼与热搜榜',
                leading: const GlyphIcon(HoboGlyphs.shield, size: 20),
                trailing: Switch(
                  value: settings.enableBlock,
                  onChanged: settings.applyEnableBlock,
                ),
              ),
              HoboRow(
                title: '屏蔽视频微博',
                subtitle: '在信息流自动隐藏带视频的微博（白名单优先放行）',
                leading: const GlyphIcon(HoboGlyphs.play, size: 20),
                trailing: Switch(
                  value: settings.blockVideoStatus,
                  onChanged: settings.applyBlockVideoStatus,
                ),
              ),
              HoboRow(
                title: '屏蔽转发微博',
                subtitle: '仅看原创动态，隐藏信息流中的转发内容（白名单优先）',
                leading: const GlyphIcon(HoboGlyphs.repost, size: 20),
                trailing: Switch(
                  value: settings.blockRetweetStatus,
                  onChanged: settings.applyBlockRetweetStatus,
                ),
              ),
              HoboRow(
                title: '屏蔽推广 / 购物外链',
                subtitle: '隐藏包含常见电商、返利与带货文案的外链微博（白名单优先）',
                leading: const GlyphIcon(HoboGlyphs.link, size: 20),
                trailing: Switch(
                  value: settings.blockPromoLinks,
                  onChanged: settings.applyBlockPromoLinks,
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
            child: HoboCard(
              padding: const EdgeInsets.all(6),
              child: HoboCapsule<int>(
                value: _modeFilter,
                onChanged: (v) => setState(() => _modeFilter = v),
                segments: const [(0, '全部'), (1, '屏蔽'), (2, '白名单')],
              ),
            ),
          ),
          if (visible.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 42),
              child: HoboEmpty(
                title: blockList.rules.isEmpty ? '暂无屏蔽规则' : '没有匹配的规则',
                message: blockList.rules.isEmpty
                    ? '点右上角「+」添加关键词、正则、用户或话题规则，白名单优先放行'
                    : '换个筛选分类或搜索词试试',
                icon: HoboGlyphs.shield,
              ),
            )
          else
            HoboSection(
              title: '规则列表（共 ${visible.length} 条 · 点按编辑，右侧删除）',
              children: [
                for (final rule in visible)
                  HoboRow(
                    leading: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: ShapeDecoration(
                        color: (rule.isWhitelist ? scheme.primary : scheme.error)
                            .withValues(alpha: 0.14),
                        shape: AppShape.full,
                      ),
                      child: Text(
                        _typeLabel(rule),
                        style: AppTextStyle.caption2.of(context).copyWith(
                          color: rule.isWhitelist
                              ? scheme.primary
                              : scheme.error,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    title: rule.displayTitle,
                    subtitle: _ruleSubtitle(rule),
                    trailing: IconButton(
                      tooltip: '删除规则',
                      onPressed: () {
                        blockList.removeRule(rule.id);
                        showHoboToast(context, '已删除规则');
                      },
                      icon: GlyphIcon(
                        HoboGlyphs.delete,
                        size: 18,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    onPressed: () => _openEditor(existing: rule),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _BlockRuleEditorDialog extends StatefulWidget {
  const _BlockRuleEditorDialog({this.existing});

  final BlockRule? existing;

  @override
  State<_BlockRuleEditorDialog> createState() => _BlockRuleEditorDialogState();
}

class _BlockRuleEditorDialogState extends State<_BlockRuleEditorDialog> {
  late BlockRuleType _type = widget.existing?.type ?? BlockRuleType.keyword;
  late bool _isWhitelist = widget.existing?.isWhitelist ?? false;
  late bool _isRegex = widget.existing?.isRegex ?? false;
  late final TextEditingController _value = TextEditingController(
    text: widget.existing?.value ?? '',
  );
  late final TextEditingController _label = TextEditingController(
    text: widget.existing?.label ?? '',
  );
  String? _error;

  @override
  void dispose() {
    _value.dispose();
    _label.dispose();
    super.dispose();
  }

  void _save() {
    final val = _value.text.trim();
    if (val.isEmpty) {
      setState(() => _error = '请输入匹配内容');
      return;
    }
    if (_type == BlockRuleType.keyword && _isRegex) {
      final err = validateBlockRegex(val);
      if (err != null) {
        setState(() => _error = err);
        return;
      }
    }
    final next = (widget.existing ?? BlockRule(type: _type, value: val))
        .copyWith(
          type: _type,
          value: val,
          label: _label.text.trim(),
          isRegex: _type == BlockRuleType.keyword && _isRegex,
          isWhitelist: _isWhitelist,
        );
    Navigator.of(context).pop(next);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final hint = switch (_type) {
      BlockRuleType.keyword => _isRegex ? '输入正则表达式，例如 抽奖|转发抽' : '输入要匹配的关键词',
      BlockRuleType.user => '输入用户 UID（推荐）或精确昵称',
      BlockRuleType.topic => '输入话题词（不必带 #）',
    };
    return AlertDialog(
      title: widget.existing == null ? '添加规则' : '编辑规则',
      showRim: false,
      hasFields: true,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        TextButton(onPressed: _save, child: const Text('保存')),
      ],
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 260, maxWidth: 340),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            HoboCapsule<bool>(
              value: _isWhitelist,
              onChanged: (v) => setState(() => _isWhitelist = v),
              segments: const [(false, '黑名单屏蔽'), (true, '白名单放行')],
            ),
            const SizedBox(height: 10),
            HoboCapsule<BlockRuleType>(
              value: _type,
              onChanged: (v) => setState(() {
                _type = v;
                _error = null;
              }),
              segments: const [
                (BlockRuleType.keyword, '关键词'),
                (BlockRuleType.user, '用户'),
                (BlockRuleType.topic, '话题'),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _value,
              autofocus: true,
              decoration: InputDecoration(hintText: hint),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              onSubmitted: (_) => _save(),
            ),
            if (_type == BlockRuleType.user) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _label,
                decoration: const InputDecoration(hintText: '备注昵称（可选，便于识别）'),
              ),
            ],
            if (_type == BlockRuleType.keyword) ...[
              const SizedBox(height: 8),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _isRegex = !_isRegex),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Checkbox(
                        value: _isRegex,
                        onChanged: (v) => setState(() => _isRegex = v ?? false),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '按正则表达式匹配',
                        style: AppTextStyle.footnote.of(context).copyWith(
                          color: scheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 6),
              Text(
                _error!,
                style: AppTextStyle.caption1.of(context).copyWith(
                  color: scheme.error,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ImportBlockRulesDialog extends StatefulWidget {
  const _ImportBlockRulesDialog();

  @override
  State<_ImportBlockRulesDialog> createState() =>
      _ImportBlockRulesDialogState();
}

class _ImportBlockRulesDialogState extends State<_ImportBlockRulesDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _pasteClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (!mounted || text.isEmpty) return;
    _controller.text = text;
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: '导入规则 JSON',
      showRim: false,
      hasFields: true,
      actions: [
        TextButton(
          onPressed: _pasteClipboard,
          child: const Text('粘贴'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('导入'),
        ),
      ],
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 260, maxWidth: 340),
        child: TextField(
          controller: _controller,
          autofocus: true,
          minLines: 4,
          maxLines: 8,
          decoration: const InputDecoration(hintText: '粘贴导出的规则 JSON…'),
        ),
      ),
    );
  }
}
