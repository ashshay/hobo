import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/models.dart';
import '../../data/repo.dart';
import '../routes.dart';
import '../widgets/capsule.dart';
import '../widgets/common.dart';
import '../widgets/feed_list.dart';

/// 超话内帖子搜索：关键词限定在该超话标记下，结果复用详情页的微博列表。
class SuperTopicSearchPage extends StatefulWidget {
  const SuperTopicSearchPage({
    super.key,
    required this.containerId,
    required this.title,
    this.initialQuery = '',
  });

  final String containerId;
  final String title;
  final String initialQuery;

  @override
  State<SuperTopicSearchPage> createState() => _SuperTopicSearchPageState();
}

class _SuperTopicSearchPageState extends State<SuperTopicSearchPage> {
  final TextEditingController _input = TextEditingController();
  final FocusNode _focus = FocusNode();
  FeedController? _feed;
  String _query = '';
  SearchSort _sort = SearchSort.comprehensive;

  @override
  void initState() {
    super.initState();
    _input.text = widget.initialQuery;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.initialQuery.trim().isNotEmpty) {
        _submit(widget.initialQuery);
      } else {
        _focus.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _feed?.dispose();
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  FeedController _createFeed(String query, SearchSort sort) {
    return FeedController((cursor, {required force}) async {
      final page = int.tryParse(cursor ?? '1') ?? 1;
      final result = await context.read<Repo>().searchSuperTopicPosts(
        widget.containerId,
        widget.title,
        query,
        page: page,
        sort: sort,
        force: force,
      );
      return FeedPage(
        result.items,
        result.hasMore == false ? null : '${page + 1}',
        hasMore: result.hasMore,
      );
    });
  }

  void _submit(String raw) {
    final query = raw.trim();
    if (query.isEmpty) return;
    _focus.unfocus();
    _feed?.dispose();
    setState(() {
      _query = query;
      _input
        ..text = query
        ..selection = TextSelection.collapsed(offset: query.length);
      _feed = _createFeed(query, _sort);
    });
    unawaited(_feed!.ensureLoaded());
  }

  void _switchSort(SearchSort sort) {
    if (sort == _sort || _query.isEmpty) return;
    _feed?.dispose();
    setState(() {
      _sort = sort;
      _feed = _createFeed(_query, sort);
    });
    unawaited(_feed!.ensureLoaded());
  }

  @override
  Widget build(BuildContext context) {
    final topInset = pageTopInset(context);
    final cleanTitle = widget.title
        .replaceFirst(RegExp(r'^(?:【超话】|\[超话\])\s*'), '')
        .replaceAll(RegExp(r'^#+|#+$'), '')
        .trim();
    final title = cleanTitle.isEmpty ? '超话' : cleanTitle;

    return HoboPage(
      title: '超话搜索',
      leading: const HoboBackButton(),
      body: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(16, topInset + 4, 16, 8),
            child: SearchField(
              key: const ValueKey('super-topic-search-field'),
              controller: _input,
              focusNode: _focus,
              hintText: '在 #$title# 内搜索帖子',
              onSubmitted: () => _submit(_input.text),
              onChanged: (_) {},
            ),
          ),
          Expanded(
            child: _query.isEmpty || _feed == null
                ? HoboEmpty(title: '搜索超话内帖子', message: '输入关键词，查找 #$title# 里的帖子')
                : StatusList(
                    controller: _feed!,
                    hiddenSuperTopicId: widget.containerId,
                    padding: EdgeInsets.fromLTRB(
                      16,
                      0,
                      16,
                      pageBottomInset(context),
                    ),
                    refreshInset: 0,
                    dockInset: false,
                    leading: [
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: HoboCapsule<SearchSort>(
                            value: _sort,
                            onChanged: _switchSort,
                            segments: [
                              for (final sort in SearchSort.values)
                                (sort, sort.label),
                            ],
                            height: 34,
                          ),
                        ),
                      ),
                    ],
                    emptyTitle: '没有找到相关帖子',
                    emptyMessage: '换个关键词试试',
                    onOpenStatus: (status) => openStatus(context, status),
                    onOpenUser: (user) => openUser(context, user),
                    onOpenImage: (pics, index) =>
                        openImages(context, pics: pics, index: index),
                    onOpenVideo: (videos, index) =>
                        openVideos(context, videos, index: index),
                    onLink: (url) => handleLink(context, url),
                    onEditHistory: (status) =>
                        openStatusEditHistory(context, status),
                    onLongPressStatus: (status) =>
                        showStatusActions(context, status),
                  ),
          ),
        ],
      ),
    );
  }
}
