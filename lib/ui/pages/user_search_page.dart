import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/models.dart';
import '../../data/repo.dart';
import '../routes.dart';
import '../widgets/common.dart';
import '../widgets/feed_list.dart';

/// 个人主页「搜 TA 的微博」：按关键词搜索某个博主的历史微博。
class UserSearchPage extends StatefulWidget {
  const UserSearchPage({super.key, required this.user});

  final User user;

  @override
  State<UserSearchPage> createState() => _UserSearchPageState();
}

class _UserSearchPageState extends State<UserSearchPage> {
  final TextEditingController _input = TextEditingController();
  final FocusNode _focus = FocusNode();
  String _query = '';
  FeedController? _feed;

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    _feed?.dispose();
    super.dispose();
  }

  void _submit(String raw) {
    final q = raw.trim();
    if (q.isEmpty) return;
    _focus.unfocus();
    _feed?.dispose();
    final uid = widget.user.id;
    setState(() {
      _query = q;
      _feed = FeedController.paged((page, {required force}) async {
        final res = await context.read<Repo>().searchUserStatuses(
          uid,
          q,
          page: page,
          force: force,
        );
        return res;
      });
    });
    _feed?.ensureLoaded();
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.user.name.isEmpty ? 'TA' : widget.user.name;
    final feed = _feed;
    return PrismScaffold(
      bar: HoboAppBar(
        leading: const HoboBackButton(),
        title: SearchField(
          controller: _input,
          focusNode: _focus,
          autofocus: true,
          hintText: '搜索 $name 的微博',
          onSubmitted: () => _submit(_input.text),
          onChanged: (_) {},
        ),
        titleSpacing: 0,
        toolbarHeight: 56,
      ),
      body: feed == null
          ? HoboEmpty(
              title: '搜 $name 的微博',
              message: '输入关键词后按回车搜索 TA 发布过的历史微博',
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
                emptyTitle: '没有找到「$_query」',
                emptyMessage: '换个关键词试试',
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
