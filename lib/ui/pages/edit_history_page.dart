import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/font_scale.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import '../font_tuning.dart';
import '../routes.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/copy_dialog.dart';
import '../widgets/image_actions.dart';
import '../widgets/refresh.dart';
import '../widgets/status_card.dart';
import '../widgets/weibo_text.dart';

/// 编辑历史：展示一条微博的历次修改版本、发布时间、正文与完整配图。
class EditHistoryPage extends StatefulWidget {
  const EditHistoryPage({
    super.key,
    required this.mid,
    this.loader,
  });

  final String mid;

  /// 可选注入的分页加载器（测试或自定义数据源用）；不传则走 [Repo.editHistoryPage]。
  final Future<EditHistoryPageData> Function(int page, int loadedBefore)?
  loader;

  @override
  State<EditHistoryPage> createState() => _EditHistoryPageState();
}

class _EditHistoryPageState extends State<EditHistoryPage> {
  final List<EditVersion> _versions = [];
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = false;
  int _page = 1;
  int _total = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<EditHistoryPageData> _fetch(int page, int loadedBefore) {
    final custom = widget.loader;
    if (custom != null) return custom(page, loadedBefore);
    return context.read<Repo>().editHistoryPage(
      widget.mid,
      page: page,
      loadedBefore: loadedBefore,
    );
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadingMore = false;
      _error = null;
    });
    try {
      final result = await _fetch(1, 0);
      if (!mounted) return;
      setState(() {
        _versions
          ..clear()
          ..addAll(result.versions);
        _page = 1;
        _total = math.max(result.total, _versions.length);
        _hasMore = result.hasMore;
        _loading = false;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore) return;
    setState(() => _loadingMore = true);
    try {
      final nextPage = _page + 1;
      final result = await _fetch(nextPage, _versions.length);
      if (!mounted) return;
      final added = appendUnique(
        _versions,
        result.versions,
        (version) => version.dedupeKey,
      );
      setState(() {
        _page = nextPage;
        _total = math.max(_total, math.max(result.total, _versions.length));
        _hasMore = result.hasMore && added > 0;
        _loadingMore = false;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _loadingMore = false);
      showHoboToast(context, '加载更多失败：$e', level: BannerLevel.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final topInset = pageTopInset(context);
    return HoboPage(
      title: '编辑历史',
      leading: const HoboBackButton(),
      body: _loading && _versions.isEmpty
          ? const HoboLoading(label: '正在加载编辑历史…')
          : _versions.isEmpty
          ? HoboEmpty(
              title: _error != null ? '无法加载编辑历史' : '没有编辑历史',
              message: _error ?? '这条微博发布后没有修改过',
              action: TextButton(onPressed: _load, child: const Text('重试')),
            )
          : HoboRefresh(
              onRefresh: _load,
              topInset: topInset,
              child: ListView.separated(
                padding: EdgeInsets.fromLTRB(
                  16,
                  topInset,
                  16,
                  pageBottomInset(context),
                ),
                physics: const AlwaysScrollableScrollPhysics(
                  parent: ClampingScrollPhysics(),
                ),
                // 顶部摘要 + 各版本卡片 + 底部翻页/收尾行。
                itemCount: _versions.length + 2,
                separatorBuilder: (_, index) =>
                    SizedBox(height: index == 0 ? 8 : 10),
                itemBuilder: (context, index) {
                  if (index == 0) {
                    final count = math.max(_total, _versions.length);
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text(
                        '共 $count 条编辑记录 · 最新版本在最上方',
                        style: AppTextStyle.caption1.of(context).copyWith(
                          fontSize: 12,
                          color: context.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    );
                  }
                  if (index > _versions.length) {
                    return _buildFooter(context);
                  }
                  final versionIndex = index - 1;
                  final version = _versions[versionIndex];
                  final displayTotal = math.max(_total, _versions.length);
                  final versionNumber = math.max(1, displayTotal - versionIndex);
                  final isCurrent = versionIndex == 0;
                  final isInitial =
                      versionIndex == _versions.length - 1 &&
                      !_hasMore &&
                      _versions.length > 1;
                  return _VersionCard(
                    mid: widget.mid,
                    index: versionIndex,
                    version: version,
                    versionNumber: versionNumber,
                    isCurrent: isCurrent,
                    isInitial: isInitial,
                  );
                },
              ),
            ),
    );
  }

  Widget _buildFooter(BuildContext context) {
    if (_hasMore) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: TextButton(
            onPressed: _loadingMore ? null : _loadMore,
            child: _loadingMore
                ? const ActivityIndicator(size: 16)
                : const Text('加载更多编辑历史'),
          ),
        ),
      );
    }
    if (_versions.length <= 1) return const SizedBox.shrink();
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Text(
          '已显示全部编辑历史',
          style: AppTextStyle.caption1.of(context).copyWith(
            fontSize: 12,
            color: context.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _VersionCard extends StatelessWidget {
  const _VersionCard({
    required this.mid,
    required this.index,
    required this.version,
    required this.versionNumber,
    required this.isCurrent,
    required this.isInitial,
  });

  final String mid;
  final int index;
  final EditVersion version;
  final int versionNumber;
  final bool isCurrent;
  final bool isInitial;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final meta = joinMeta([
      formatWeiboTime(version.createdAt),
      if (isRelativeWeiboTime(version.createdAt))
        formatWeiboTimeExact(version.createdAt),
      if (version.source.isNotEmpty) version.source,
      if (version.region.isNotEmpty) version.region,
    ]);
    final copyable = version.plainText.trim();

    return HoboCard(
      onLongPress: copyable.isEmpty
          ? null
          : () => showHoboCopyDialog(context, copyable),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _VersionBadge(
                label: isCurrent
                    ? '当前版本'
                    : isInitial
                    ? '初始版本'
                    : '第 $versionNumber 版',
                highlighted: isCurrent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  meta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: AppTextStyle.caption1.of(context).copyWith(
                    fontSize: 11.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          if (version.note.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              version.note,
              style: AppTextStyle.body.of(context).copyWith(
                fontSize: 14,
                height: 1.4,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ] else if (version.textHtml.isNotEmpty) ...[
            const SizedBox(height: 8),
            WeiboText(
              html: version.textHtml,
              onLink: (url) => handleLink(context, url),
              style: context.tuneText(
                AppTextStyle.body,
                FontCategory.body,
                fontSize: 15,
                height: 1.44,
                color: scheme.onSurface,
              ),
            ),
          ],
          if (version.pics.isNotEmpty) ...[
            const SizedBox(height: 10),
            PicGrid(
              pics: version.pics,
              heroScope: 'edit:$mid:$index',
              onOpen: (pics, picIndex) =>
                  openImages(context, pics: pics, index: picIndex),
              onLongPress: (pics, picIndex) =>
                  showImageActions(context, pics: pics, index: picIndex),
            ),
          ],
        ],
      ),
    );
  }
}

class _VersionBadge extends StatelessWidget {
  const _VersionBadge({required this.label, required this.highlighted});

  final String label;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
      decoration: ShapeDecoration(
        color: highlighted
            ? scheme.primary
            : scheme.surfaceContainerHighest.withValues(alpha: 0.85),
        shape: AppShape.full,
      ),
      child: Text(
        label,
        style: AppTextStyle.caption2.of(context).copyWith(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: highlighted ? scheme.onPrimary : scheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
