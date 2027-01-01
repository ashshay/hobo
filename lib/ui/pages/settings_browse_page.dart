import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../routes.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';

/// 浏览与显示：信息流与栏目、图片与省流、视频播放与辅助工具。
class SettingsBrowsePage extends StatefulWidget {
  const SettingsBrowsePage({super.key});

  @override
  State<SettingsBrowsePage> createState() => _SettingsBrowsePageState();
}

class _SettingsBrowsePageState extends State<SettingsBrowsePage> {
  Future<void> _pickFeedTabs(Settings settings) async {
    final repo = context.read<Repo>();
    var groups = const <FollowGroup>[];
    try {
      groups = await repo.followGroups();
    } on Object {
      groups = const [];
    }
    if (!mounted) return;
    // 默认顺序和首页栏目条一致；再叠加用户已保存的拖动排序。
    const order = [
      FeedTabItem.follow,
      FeedTabItem.recommend,
      FeedTabItem.original,
      FeedTabItem.circle,
      FeedTabItem.special,
      FeedTabItem.secret,
      FeedTabItem.local,
      FeedTabItem.favorites,
      FeedTabItem.nearby,
    ];
    final baseOptions = <FeedTabSelection>[
      for (final item in order) FeedTabSelection(item),
      for (final group in groups) FeedTabSelection(FeedTabItem.group, group),
    ];
    final options = orderFeedTabs(
      baseOptions,
      (option) => option.key,
      settings.feedTabOrder,
    );
    final saved = settings.visibleFeedTabs;
    final initial = saved ?? {for (final option in options) option.key};
    final result = await showFloatingDialog<
      ({Set<String> visible, List<String> order})
    >(
      context: context,
      child: _FeedTabsDialog(options: options, selected: initial),
    );
    if (result == null || !mounted) return;
    // 本次没拉到的关注分组（接口失败）不要因为保存而从已选或顺序里消失。
    final known = {for (final option in options) option.key};
    final keptVisible =
        saved?.where((key) => !known.contains(key)) ?? const <String>{};
    final keys = {...result.visible, ...keptVisible};
    final keptOrder =
        settings.feedTabOrder?.where((key) => !known.contains(key)) ??
        const <String>[];
    settings.applyFeedTabOrder([...result.order, ...keptOrder]);
    settings.applyVisibleFeedTabs(keys);
    if (!keys.contains(settings.feedTab.key)) {
      final fallback = options.firstWhere(
        (option) => keys.contains(option.key),
        orElse: () => options.first,
      );
      settings.applyFeedTab(fallback);
      settings.applyFeedTabKey(fallback.key);
    }
  }

  Future<void> _pickFeedTabLayout(Settings settings) async {
    final picked = await showHoboChoices<FeedTabLayout>(
      context,
      title: '栏目展示方式',
      choices: [
        for (final layout in FeedTabLayout.values)
          HoboChoice(
            value: layout,
            label: layout.label,
            subtitle: layout.summary,
            selected: layout == settings.feedTabLayout,
          ),
      ],
    );
    if (picked != null && mounted) settings.applyFeedTabLayout(picked);
  }

  Future<void> _pickStatusDisplayStyle(Settings settings) async {
    final picked = await showHoboChoices<StatusDisplayStyle>(
      context,
      title: '微博展示风格',
      choices: [
        for (final style in StatusDisplayStyle.values)
          HoboChoice(
            value: style,
            label: style.label,
            subtitle: style.summary,
            selected: style == settings.statusDisplayStyle,
          ),
      ],
    );
    if (picked != null && mounted) settings.applyStatusDisplayStyle(picked);
  }

  Future<void> _pickTopBarButtons(Settings settings) async {
    final result = await showFloatingDialog<List<FeedTopBarButton>>(
      context: context,
      child: _TopBarButtonsDialog(selected: settings.feedTopBarButtons),
    );
    if (result == null || !mounted) return;
    settings.applyFeedTopBarButtons(result);
  }

  Future<void> _pickHotBoards(Settings settings) async {
    final selected = {...settings.hotBoards};
    await showFloatingDialog<void>(
      context: context,
      child: _HotBoardDialog(selected: selected, settings: settings),
    );
  }

  Future<void> _pickImageQuality(Settings settings) async {
    await showHoboActionSheet(
      context,
      title: '看图默认画质',
      actions: [
        for (final quality in ImageBrowseQuality.values)
          (quality.label, () => settings.applyImageBrowseQuality(quality)),
      ],
    );
  }

  String _dataSaverSummary(Settings settings) =>
      switch (settings.dataSaverMode) {
        DataSaverMode.off => '关闭',
        DataSaverMode.cellular =>
          settings.dataSaverHideImages ? '仅移动网络 · 无图占位' : '仅移动网络 · 低清缩略图 / 禁自动动图',
        DataSaverMode.always =>
          settings.dataSaverHideImages ? '始终无图占位' : '始终省流 · 低清缩略图 / 禁自动动图',
      };

  Future<void> _pickDataSaver(Settings settings) async {
    final picked = await showHoboChoices<DataSaverMode>(
      context,
      title: '省流 / 无图模式',
      choices: [
        for (final mode in DataSaverMode.values)
          HoboChoice(
            value: mode,
            label: mode.label,
            subtitle: switch (mode) {
              DataSaverMode.off => '正常加载列表缩略图与动图',
              DataSaverMode.cellular => '使用蜂窝流量时自动降级，连上 Wi-Fi 恢复',
              DataSaverMode.always => '无论 Wi-Fi 或蜂窝网络都启用省流策略',
            },
            selected: mode == settings.dataSaverMode,
          ),
      ],
    );
    if (picked != null) settings.applyDataSaverMode(picked);
  }

  Future<void> _pickVideoSpeed(Settings settings) async {
    await showHoboActionSheet(
      context,
      title: '视频倍速',
      actions: [
        for (final speed in VideoSpeed.values)
          (
            speed == VideoSpeed.normal ? '${speed.label}（原速）' : speed.label,
            () => settings.applyVideoSpeed(speed),
          ),
      ],
    );
  }

  Future<void> _pickVideoQualityPref(Settings settings) async {
    const options = <(String, String)>[
      ('', '自动（默认最高）'),
      ('1080', '1080P 超清'),
      ('720', '720P 高清'),
      ('480', '480P 标清'),
      ('360', '360P 流畅'),
    ];
    final picked = await showHoboChoices<String>(
      context,
      title: '视频默认清晰度',
      choices: [
        for (final (value, label) in options)
          HoboChoice(
            value: value,
            label: label,
            selected: settings.videoQualityPref == value,
          ),
      ],
    );
    if (picked != null) settings.applyVideoQualityPref(picked);
  }

  Future<void> _pickDefaultCommentSort(Settings settings) async {
    await showHoboActionSheet(
      context,
      title: '默认评论排序',
      actions: [
        ('按热度（默认）', () => settings.applyDefaultCommentSort(CommentSort.hot)),
        ('按时间（最新在前）', () => settings.applyDefaultCommentSort(CommentSort.time)),
      ],
    );
  }

  Future<void> _editTranslateConfig(Settings settings) async {
    final endpointCtrl = TextEditingController(text: settings.translateEndpoint);
    final keyCtrl = TextEditingController(text: settings.translateApiKey);
    final modelCtrl = TextEditingController(text: settings.translateModel);
    final langCtrl = TextEditingController(text: settings.translateTargetLang);
    final saved = await showFloatingDialog<bool>(
      context: context,
      child: AlertDialog(
        title: '翻译引擎设置',
        showRim: false,
        hasFields: true,
        actions: [
          TextButton(
            onPressed: () {
              endpointCtrl.clear();
              keyCtrl.clear();
              modelCtrl.clear();
              langCtrl.text = 'zh-CN';
            },
            child: const Text('清空'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('保存'),
          ),
        ],
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 260, maxWidth: 340),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: endpointCtrl,
                decoration: const InputDecoration(
                  hintText: '端点 URL（留空优先微博翻译；支持 OpenAI/DeepL）',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: keyCtrl,
                obscureText: true,
                decoration: const InputDecoration(hintText: 'API Key（仅存本机）'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: modelCtrl,
                decoration: const InputDecoration(
                  hintText: '模型名（如 gpt-4o-mini，DeepL 可留空）',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: langCtrl,
                decoration: const InputDecoration(
                  hintText: '目标语言（默认 zh-CN）',
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (saved == true) {
      settings.applyTranslateConfig(
        endpoint: endpointCtrl.text,
        apiKey: keyCtrl.text,
        model: modelCtrl.text,
        targetLang: langCtrl.text,
      );
      if (mounted) showHoboToast(context, '翻译设置已保存');
    }
    endpointCtrl.dispose();
    keyCtrl.dispose();
    modelCtrl.dispose();
    langCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    return HoboPage(
      title: '浏览与显示',
      leading: const HoboBackButton(),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          0,
          pageTopInset(context),
          0,
          pageBottomInset(context),
        ),
        children: [
          HoboSection(
            title: '信息流与栏目',
            children: [
              HoboRow(
                title: '微博页栏目',
                subtitle: settings.visibleFeedTabs == null
                    ? '全部栏目'
                    : '已选 ${settings.visibleFeedTabs!.length} 个栏目',
                leading: const GlyphIcon(HoboGlyphs.list, size: 20),
                showChevron: true,
                onPressed: () => _pickFeedTabs(settings),
              ),
              HoboRow(
                title: '栏目展示方式',
                subtitle: settings.feedTabLayout.label,
                leading: const GlyphIcon(Glyphs.sort, size: 20),
                showChevron: true,
                onPressed: () => _pickFeedTabLayout(settings),
              ),
              HoboRow(
                title: '微博展示风格',
                subtitle: settings.statusDisplayStyle.label,
                leading: const GlyphIcon(HoboGlyphs.grid, size: 20),
                showChevron: true,
                onPressed: () => _pickStatusDisplayStyle(settings),
              ),
              HoboRow(
                title: '顶栏固定按钮',
                subtitle: settings.feedTopBarButtons.length ==
                        FeedTopBarButton.values.length
                    ? '可排序增删（当前全部显示）'
                    : '已显示 ${settings.feedTopBarButtons.length} 个：'
                          '${settings.feedTopBarButtons.map((b) => b.label).join('、')}',
                leading: const GlyphIcon(HoboGlyphs.list, size: 20),
                showChevron: true,
                onPressed: () => _pickTopBarButtons(settings),
              ),
              HoboRow(
                title: '微博底色跟随 Monet',
                subtitle: settings.monetColorEnabled
                    ? '按主题取色给微博列表与详情页铺一层淡淡的主色底'
                    : '已被「Monet 取色总开关」关闭',
                leading: const GlyphIcon(HoboGlyphs.palette, size: 20),
                trailing: Switch(
                  value: settings.statusColorsMonetActive,
                  onChanged: settings.monetColorEnabled
                      ? settings.applyStatusColorsMonet
                      : null,
                ),
              ),
              HoboRow(
                title: '逆序浏览',
                subtitle: '刷新后新微博插在当前微博上方，从下往上浏览（仅时间排序栏目）',
                leading: const GlyphIcon(HoboGlyphs.refresh, size: 20),
                trailing: Switch(
                  value: settings.reverseBrowse,
                  onChanged: settings.applyReverseBrowse,
                ),
              ),
              HoboRow(
                title: '附近城市',
                subtitle: settings.nearbyCustom
                    ? settings.nearbyPlaceName
                    : '跟随设备定位',
                leading: const GlyphIcon(HoboGlyphs.location, size: 20),
                showChevron: true,
                onPressed: () => openNearby(context),
              ),
              HoboRow(
                title: '热搜榜',
                subtitle: settings.hotBoards.isEmpty
                    ? '已隐藏'
                    : settings.hotBoards.map((b) => b.label).join('、'),
                leading: const GlyphIcon(HoboGlyphs.trending, size: 20),
                showChevron: true,
                onPressed: () => _pickHotBoards(settings),
              ),
            ],
          ),
          HoboSection(
            title: '图片与省流',
            children: [
              HoboRow(
                title: '看图默认画质',
                subtitle: settings.imageBrowseQuality.label,
                leading: const GlyphIcon(HoboGlyphs.image, size: 20),
                showChevron: true,
                onPressed: () => _pickImageQuality(settings),
              ),
              HoboRow(
                title: '省流 / 无图模式',
                subtitle: _dataSaverSummary(settings),
                leading: const GlyphIcon(SettingsGlyphs.mediaSaver, size: 20),
                showChevron: true,
                onPressed: () => _pickDataSaver(settings),
              ),
              if (settings.dataSaverMode != DataSaverMode.off)
                HoboRow(
                  title: '省流时隐藏图片（点按加载）',
                  subtitle: '开启后只显示占位块，点按单图才下载；关闭则仅禁 GIF 自动加载并降低缩略图清晰度',
                  leading: const GlyphIcon(SettingsGlyphs.mediaSaver, size: 20),
                  trailing: Switch(
                    value: settings.dataSaverHideImages,
                    onChanged: settings.applyDataSaverHideImages,
                  ),
                ),
            ],
          ),
          HoboSection(
            title: '视频播放',
            children: [
              HoboRow(
                title: '视频倍速',
                subtitle: settings.videoSpeed == VideoSpeed.normal
                    ? '原速播放'
                    : '默认 ${settings.videoSpeed.label}',
                leading: const GlyphIcon(HoboGlyphs.play, size: 20),
                showChevron: true,
                onPressed: () => _pickVideoSpeed(settings),
              ),
              HoboRow(
                title: '视频默认清晰度',
                subtitle: videoQualityPrefLabel(settings.videoQualityPref),
                leading: const GlyphIcon(HoboGlyphs.hd, size: 20),
                showChevron: true,
                onPressed: () => _pickVideoQualityPref(settings),
              ),
              HoboRow(
                title: '后台音频播放',
                subtitle: '切到后台或息屏时保持视频声音继续播放',
                leading: const GlyphIcon(HoboGlyphs.volumeOn, size: 20),
                trailing: Switch(
                  value: settings.backgroundAudio,
                  onChanged: settings.applyBackgroundAudio,
                ),
              ),
            ],
          ),
          HoboSection(
            title: '辅助工具',
            children: [
              HoboRow(
                title: '翻译引擎设置',
                subtitle: settings.translateEndpoint.isEmpty
                    ? '优先微博翻译（可自填 OpenAI 兼容 / DeepL 端点）'
                    : '自定义端点：${settings.translateTargetLang}',
                leading: const GlyphIcon(HoboGlyphs.link, size: 20),
                showChevron: true,
                onPressed: () => _editTranslateConfig(settings),
              ),
              HoboRow(
                title: '默认评论排序',
                subtitle: settings.defaultCommentSort == CommentSort.time
                    ? '按时间（最新在前）'
                    : '按热度（默认）',
                leading: const GlyphIcon(Glyphs.sort, size: 20),
                showChevron: true,
                onPressed: () => _pickDefaultCommentSort(settings),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 热搜榜多选。
class _HotBoardDialog extends StatefulWidget {
  const _HotBoardDialog({required this.selected, required this.settings});

  final Set<HotBoard> selected;
  final Settings settings;

  @override
  State<_HotBoardDialog> createState() => _HotBoardDialogState();
}

class _HotBoardDialogState extends State<_HotBoardDialog> {
  late final Set<HotBoard> _selected = {...widget.selected};

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: '热搜榜',
      showRim: false,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('完成'),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final board in HotBoard.values)
            HoboRow(
              title: board.label,
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              trailing: Switch(
                value: _selected.contains(board),
                onChanged: (value) {
                  setState(() {
                    if (value) {
                      _selected.add(board);
                    } else {
                      _selected.remove(board);
                    }
                  });
                  widget.settings.applyHotBoards(_selected);
                },
              ),
            ),
          const SizedBox(height: 4),
          Text(
            '一个都不选时，发现页不显示热搜区块',
            style: AppTextStyle.caption1
                .of(context)
                .copyWith(
                  fontSize: 11,
                  color: context.colorScheme.onSurfaceVariant,
                ),
          ),
        ],
      ),
    );
  }
}

/// 微博页栏目管理：支持勾选显隐与拖动调整顺序。
class _FeedTabsDialog extends StatefulWidget {
  const _FeedTabsDialog({required this.options, required this.selected});

  final List<FeedTabSelection> options;
  final Set<String> selected;

  @override
  State<_FeedTabsDialog> createState() => _FeedTabsDialogState();
}

class _FeedTabsDialogState extends State<_FeedTabsDialog> {
  late final List<FeedTabSelection> _items = List<FeedTabSelection>.of(
    widget.options,
  );
  late final Set<String> _selected = {...widget.selected};
  bool _emptyHint = false;

  void _toggle(String key) {
    setState(() {
      if (!_selected.remove(key)) _selected.add(key);
      _emptyHint = false;
    });
  }

  void _reorder(int oldIndex, int newIndex) {
    setState(() {
      final moved = _items.removeAt(oldIndex);
      _items.insert(newIndex.clamp(0, _items.length), moved);
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return AlertDialog(
      title: '微博页栏目（可拖动排序）',
      showRim: false,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: () {
            if (_selected.isEmpty) {
              setState(() => _emptyHint = true);
              return;
            }
            Navigator.of(context).pop((
              visible: _selected,
              order: [for (final item in _items) item.key],
            ));
          },
          child: const Text('保存'),
        ),
      ],
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.55,
          minWidth: 260,
          maxWidth: 340,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: ReorderableList(
                shrinkWrap: true,
                itemCount: _items.length,
                onReorderItem: _reorder,
                itemBuilder: (context, index) {
                  final option = _items[index];
                  return Container(
                    key: ValueKey('tab-order-${option.key}'),
                    child: HoboRow(
                      title: option.label,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 2,
                      ),
                      leading: ReorderableDragStartListener(
                        index: index,
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: GlyphIcon(
                            HoboGlyphs.list,
                            size: 16,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      onPressed: () => _toggle(option.key),
                      trailing: Checkbox(
                        value: _selected.contains(option.key),
                        onChanged: (_) => _toggle(option.key),
                      ),
                    ),
                  );
                },
              ),
            ),
            if (_emptyHint)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '至少保留一个栏目',
                  style: AppTextStyle.caption1
                      .of(context)
                      .copyWith(color: scheme.error),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 顶栏固定按钮管理：支持勾选显隐与拖动调整顺序，至少保留一个按钮。
class _TopBarButtonsDialog extends StatefulWidget {
  const _TopBarButtonsDialog({required this.selected});

  final List<FeedTopBarButton> selected;

  @override
  State<_TopBarButtonsDialog> createState() => _TopBarButtonsDialogState();
}

class _TopBarButtonsDialogState extends State<_TopBarButtonsDialog> {
  late final List<FeedTopBarButton> _items;
  late final Set<FeedTopBarButton> _selected;
  bool _emptyHint = false;

  @override
  void initState() {
    super.initState();
    _selected = {...widget.selected};
    // 已选按钮排前面并保持保存顺序，未选按钮按默认顺序补在后面，方便重新加入。
    _items = [
      ...widget.selected,
      for (final button in FeedTopBarButton.values)
        if (!widget.selected.contains(button)) button,
    ];
  }

  void _toggle(FeedTopBarButton button) {
    setState(() {
      if (!_selected.remove(button)) _selected.add(button);
      _emptyHint = false;
    });
  }

  void _reorder(int oldIndex, int newIndex) {
    setState(() {
      final moved = _items.removeAt(oldIndex);
      _items.insert(newIndex.clamp(0, _items.length), moved);
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return AlertDialog(
      title: '顶栏固定按钮（可拖动排序）',
      showRim: false,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: () {
            if (_selected.isEmpty) {
              setState(() => _emptyHint = true);
              return;
            }
            Navigator.of(context).pop([
              for (final button in _items)
                if (_selected.contains(button)) button,
            ]);
          },
          child: const Text('保存'),
        ),
      ],
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.55,
          minWidth: 260,
          maxWidth: 340,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: ReorderableList(
                shrinkWrap: true,
                itemCount: _items.length,
                onReorderItem: _reorder,
                itemBuilder: (context, index) {
                  final button = _items[index];
                  return Container(
                    key: ValueKey('topbar-order-${button.key}'),
                    child: HoboRow(
                      title: button.label,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 2,
                      ),
                      leading: ReorderableDragStartListener(
                        index: index,
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: GlyphIcon(
                            HoboGlyphs.list,
                            size: 16,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      onPressed: () => _toggle(button),
                      trailing: Checkbox(
                        value: _selected.contains(button),
                        onChanged: (_) => _toggle(button),
                      ),
                    ),
                  );
                },
              ),
            ),
            if (_emptyHint)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '至少保留一个按钮',
                  style: AppTextStyle.caption1
                      .of(context)
                      .copyWith(color: scheme.error),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
