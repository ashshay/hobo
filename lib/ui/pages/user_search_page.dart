import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/models.dart';
import '../../data/repo.dart';
import '../routes.dart';
import '../widgets/common.dart';
import '../widgets/date_range_picker.dart';
import '../widgets/feed_list.dart';
import '../widgets/glyphs.dart';

/// 个人主页「搜 TA 的微博」：支持关键词、按时间区间与内容类型组合查找博主的历史微博，
/// 也支持不输入关键词直接按时间（某年/某月/自定义日期）查找。
class UserSearchPage extends StatefulWidget {
  const UserSearchPage({
    super.key,
    required this.user,
    this.initialTimeSelection = WeiboTimeSelection.any,
  });

  final User user;
  final WeiboTimeSelection initialTimeSelection;

  @override
  State<UserSearchPage> createState() => _UserSearchPageState();
}

class _UserSearchPageState extends State<UserSearchPage> {
  final TextEditingController _input = TextEditingController();
  final FocusNode _focus = FocusNode();
  String _query = '';
  late SearchFilter _filter = widget.initialTimeSelection.applyTo(
    SearchFilter.empty,
  );
  FeedController? _feed;

  WeiboTimeSelection get _timeSelection =>
      WeiboTimeSelection.fromFilter(_filter);

  bool get _hasCriteria => _query.isNotEmpty || _filter.hasTimeFilter;

  @override
  void initState() {
    super.initState();
    if (_filter.hasTimeFilter) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _runSearch();
      });
    }
  }

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    _feed?.dispose();
    super.dispose();
  }

  void _runSearch() {
    final q = _input.text.trim();
    final filter = _filter;
    if (q.isEmpty && !filter.hasTimeFilter) {
      _feed?.dispose();
      setState(() {
        _query = '';
        _feed = null;
      });
      return;
    }
    _focus.unfocus();
    _feed?.dispose();
    final uid = widget.user.id;
    final repo = context.read<Repo>();
    setState(() {
      _query = q;
      _feed = FeedController((cursor, {required force}) {
        return repo.searchUserStatusesByFilter(
          uid,
          query: q,
          cursor: cursor,
          filter: filter,
          force: force,
        );
      });
    });
    unawaited(_feed?.ensureLoaded());
  }

  void _submit(String raw) {
    final q = raw.trim();
    if (q.isEmpty && !_filter.hasTimeFilter) return;
    _runSearch();
  }

  Future<void> _pickTimeRange() async {
    _focus.unfocus();
    final name = widget.user.name.isEmpty ? 'TA' : widget.user.name;
    final picked = await showWeiboTimeRangeSheet(
      context,
      initial: _timeSelection,
      title: '按时间查找 $name 的微博',
    );
    if (picked == null || !mounted) return;
    final next = _filter.withTimeSelection(picked);
    setState(() => _filter = next);
    if (_input.text.trim().isNotEmpty || next.hasTimeFilter) {
      _runSearch();
    } else if (_feed != null) {
      _feed?.dispose();
      setState(() {
        _query = '';
        _feed = null;
      });
    }
  }

  void _clearTimeRange() {
    final next = _filter.withTimeSelection(WeiboTimeSelection.any);
    setState(() => _filter = next);
    _runSearch();
  }

  void _selectMediaType(SearchMediaType media) {
    if (media == _filter.mediaType) return;
    setState(() => _filter = _filter.copyWith(mediaType: media));
    if (_hasCriteria || _input.text.trim().isNotEmpty) {
      _runSearch();
    }
  }

  Widget _buildFilterStrip(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: SizedBox(
        height: 36,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            WeiboTimeFilterPill(
              key: const ValueKey('user-search-time-pill'),
              selection: _timeSelection,
              onTap: _pickTimeRange,
              onClear: _filter.hasTimeFilter ? _clearTimeRange : null,
            ),
            const SizedBox(width: 8),
            for (final media in SearchMediaType.values) ...[
              if (context.isM3)
                FilterChip(
                  label: media.label,
                  selected: _filter.mediaType == media,
                  onSelected: (_) => _selectMediaType(media),
                )
              else
                Chip(
                  label: media.label,
                  selected: _filter.mediaType == media,
                  onPressed: () => _selectMediaType(media),
                ),
              const SizedBox(width: 8),
            ],
          ],
        ),
      ),
    );
  }

  String _emptyTitle() {
    if (_query.isNotEmpty && _filter.hasTimeFilter) {
      return '在「${_timeSelection.shortLabel()}」没有找到「$_query」';
    }
    if (_filter.hasTimeFilter) {
      return '在「${_timeSelection.shortLabel()}」没有找到微博';
    }
    return '没有找到「$_query」';
  }

  String _emptyMessage() {
    if (_filter.hasTimeFilter) {
      return '可更换时间范围、关键词，或确认博主是否仅展示半年内微博';
    }
    return '换个关键词或按时间查找试试';
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.user.name.isEmpty ? 'TA' : widget.user.name;
    final feed = _feed;
    final scheme = context.colorScheme;
    return PrismScaffold(
      bar: HoboAppBar(
        leading: const HoboBackButton(),
        title: SearchField(
          controller: _input,
          focusNode: _focus,
          autofocus: !_filter.hasTimeFilter,
          hintText: '搜索 $name 的微博',
          onSubmitted: () => _submit(_input.text),
          onChanged: (_) {},
        ),
        actions: [
          IconButton(
            key: const ValueKey('user-search-bar-time-button'),
            onPressed: _pickTimeRange,
            tooltip: '按时间查找',
            icon: GlyphIcon(
              HoboGlyphs.clock,
              size: 20,
              color: _filter.hasTimeFilter ? scheme.primary : null,
            ),
          ),
        ],
        titleSpacing: 0,
        toolbarHeight: 56,
        bottom: feed == null
            ? null
            : PreferredSize(
                preferredSize: const Size.fromHeight(44),
                child: _buildFilterStrip(context),
              ),
      ),
      body: feed == null
          ? HoboEmpty(
              title: '搜 $name 的微博',
              message: '输入关键词，或直接按时间查找 TA 发布过的历史微博',
              action: FilledButton(
                key: const ValueKey('user-search-empty-time-button'),
                onPressed: _pickTimeRange,
                child: const Text('按时间查找'),
              ),
            )
          : Builder(
              builder: (context) => StatusList(
                controller: feed,
                applyBlockFilter: false,
                dockInset: false,
                padding: EdgeInsets.fromLTRB(
                  16,
                  pageTopInset(context),
                  16,
                  pageBottomInset(context),
                ),
                emptyTitle: _emptyTitle(),
                emptyMessage: _emptyMessage(),
                onOpenStatus: (status) => openStatus(context, status),
                onOpenUser: (user) => openUser(context, user),
                onOpenImage: (pics, index) =>
                    openImages(context, pics: pics, index: index),
                onOpenVideo: (videos, index) =>
                    openVideos(context, videos, index: index),
                onLink: (url) => handleLink(context, url),
                onOpenArticle: (article) => openArticle(context, article),
                onEditHistory: (status) => openStatusEditHistory(context, status),
                onLongPressStatus: (status) => showStatusActions(context, status),
              ),
            ),
    );
  }
}
