import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/font_scale.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/text_diff.dart';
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
                  // 版本按时间倒序排列，下一条就是它的上一个版本。
                  final older = versionIndex + 1 < _versions.length
                      ? _versions[versionIndex + 1]
                      : null;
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
                    older: older,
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
    this.older,
    required this.versionNumber,
    required this.isCurrent,
    required this.isInitial,
  });

  final String mid;
  final int index;
  final EditVersion version;

  /// 上一个版本（更早的一版）；置空或修改内容不可比对时按全文展示。
  final EditVersion? older;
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
    final oldVersion = older;
    final canDiff =
        oldVersion != null &&
        version.note.isEmpty &&
        version.textHtml.isNotEmpty &&
        oldVersion.textHtml.isNotEmpty &&
        version.plainText != oldVersion.plainText;
    final diffRuns = canDiff
        ? diffText(oldVersion.plainText, version.plainText)
        : const <TextDiffRun>[];
    // 图片差异（仅在两边都是正常内容版本时比较）：新版多出来的图右上角标「新增」，
    // 旧版有而新版删掉的图追加在末尾、盖遮罩标「删除」。
    final canComparePics =
        oldVersion != null &&
        version.note.isEmpty &&
        oldVersion.note.isEmpty;
    final oldPics = canComparePics ? oldVersion.pics : const <Pic>[];
    final oldPicKeys = {for (final pic in oldPics) _picKey(pic)};
    final newPicKeys = {for (final pic in version.pics) _picKey(pic)};
    final addedPicKeys = canComparePics
        ? {
            for (final pic in version.pics)
              if (!oldPicKeys.contains(_picKey(pic))) _picKey(pic),
          }
        : const <String>{};
    final removedPics = canComparePics
        ? [
            for (final pic in oldPics)
              if (!newPicKeys.contains(_picKey(pic))) pic,
          ]
        : const <Pic>[];
    final displayPics = [...version.pics, ...removedPics];
    final bodyStyle = context.tuneText(
      AppTextStyle.body,
      FontCategory.body,
      fontSize: 15,
      height: 1.44,
      color: scheme.onSurface,
    );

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
            if (canDiff)
              // 相对上一版本：删除内容红色加删除线，新增内容高亮。
              _DiffText(runs: diffRuns, style: bodyStyle)
            else
              SizedBox(
                width: double.infinity,
                child: WeiboText(
                  html: version.textHtml,
                  onLink: (url) => handleLink(context, url),
                  style: bodyStyle,
                  textAlign: TextAlign.justify,
                ),
              ),
          ],
          if (displayPics.isNotEmpty) ...[
            const SizedBox(height: 10),
            PicGrid(
              pics: displayPics,
              heroScope: 'edit:$mid:$index',
              onOpen: (taggedPics, picIndex) => openImages(
                context,
                pics: taggedPics.take(version.pics.length).toList(),
                index: picIndex,
              ),
              onLongPress: (taggedPics, picIndex) => showImageActions(
                context,
                pics: taggedPics.take(version.pics.length).toList(),
                index: picIndex,
              ),
              // 已删除的旧图只作展示，不响应点击 / 长按。
              canInteract: (picIndex, _) => picIndex < version.pics.length,
              overlayBuilder: (picIndex, pic) {
                if (picIndex >= version.pics.length) {
                  return const _RemovedPicOverlay();
                }
                if (addedPicKeys.contains(_picKey(pic))) {
                  return const _AddedPicBadge();
                }
                return null;
              },
            ),
          ],
        ],
      ),
    );
  }
}

/// 编辑历史里图片比对用的稳定标识：忽略协议与查询串，只比较图片路径。
String _picKey(Pic pic) {
  final raw = (pic.large.isNotEmpty ? pic.large : pic.thumb).trim();
  return raw.replaceFirst(RegExp(r'^https?://'), '').split('?').first;
}

/// 相对上一版本被删除的图片：压暗遮罩上居中显示红色「删除」。
class _RemovedPicOverlay extends StatelessWidget {
  const _RemovedPicOverlay();

  @override
  Widget build(BuildContext context) {
    return const Positioned.fill(
      child: ColoredBox(
        color: Color(0x99000000),
        child: Center(
          child: Text(
            '删除',
            style: TextStyle(
              color: Color(0xFFFF4D4F),
              fontSize: 14,
              fontWeight: FontWeight.w700,
              height: 1.2,
              shadows: [Shadow(color: Color(0x88000000), blurRadius: 4)],
            ),
          ),
        ),
      ),
    );
  }
}

/// 相对上一版本新增的图片：右上角带边框与浅色背景的「新增」提示。
class _AddedPicBadge extends StatelessWidget {
  const _AddedPicBadge();

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: 6,
      right: 6,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xFFEAF8EF),
          border: Border.all(color: const Color(0xFF34A853), width: 1),
          borderRadius: BorderRadius.circular(6),
          boxShadow: const [
            BoxShadow(color: Color(0x33000000), blurRadius: 3),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Text(
            '新增',
            style: AppTextStyle.caption2.of(context).copyWith(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              height: 1.15,
              color: const Color(0xFF0B7A3B),
            ),
          ),
        ),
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

/// 版本差异正文：相同内容保持正文样式，删除内容红色加删除线，新增内容高亮。
class _DiffText extends StatelessWidget {
  const _DiffText({required this.runs, required this.style});

  final List<TextDiffRun> runs;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final deleteColor = scheme.error;
    final insertColor = dark
        ? const Color(0xFF9BE7B5)
        : const Color(0xFF0B7A3B);
    final insertBg = (dark ? const Color(0xFF3FA96A) : const Color(0xFF43C463))
        .withValues(alpha: dark ? 0.26 : 0.20);
    final spans = <InlineSpan>[
      for (final run in runs)
        if (run.isDelete)
          TextSpan(
            text: run.text,
            style: TextStyle(
              color: deleteColor,
              decoration: TextDecoration.lineThrough,
              decorationColor: deleteColor,
              decorationThickness: 1.4,
            ),
          )
        else if (run.isInsert)
          TextSpan(
            text: run.text,
            style: TextStyle(
              color: insertColor,
              backgroundColor: insertBg,
              fontWeight: FontWeight.w600,
            ),
          )
        else
          TextSpan(text: run.text),
    ];
    return Text.rich(TextSpan(style: style, children: spans));
  }
}
