import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../data/system_browser.dart';
import '../../data/update.dart';
import '../../data/update_downloader.dart';
import '../../platform_support.dart';
import '../routes.dart';
import 'common.dart';

/// 更新提示弹窗的返回结果。
class UpdateDialogResult {
  const UpdateDialogResult({required this.update, required this.dontRemind});

  /// 用户点击了「立即更新」。
  final bool update;

  /// 用户勾选了「此版本不再提醒」。
  final bool dontRemind;
}

/// 跳转到 GitHub 最新 Release 页面：优先调系统浏览器，找不到浏览器时回退到内置网页。
Future<void> openReleasePage(BuildContext context, [UpdateInfo? info]) async {
  final target = info?.targetReleaseUrl ?? Updater.latestReleasePage;
  final opened = await SystemBrowser.open(target);
  if (!opened && context.mounted) {
    openWeb(context, target, title: 'Hobo 更新');
  }
}

/// 开始应用更新：Android 且具备 APK 直链时走内建下载器与系统安装器；
/// iOS 或无附件直链时回退打开 GitHub Release 页面。
Future<void> startAppUpdate(BuildContext context, UpdateInfo info) async {
  if (hoboIsIOS || info.downloadUrl.trim().isEmpty) {
    await openReleasePage(context, info);
    return;
  }
  await showUpdateDownloadDialog(context, info);
}

/// 打开内建更新下载 / 安装进度弹窗。关闭弹窗不会中断后台下载。
Future<void> showUpdateDownloadDialog(
  BuildContext context,
  UpdateInfo info, {
  UpdateDownloader? downloader,
}) {
  return showFloatingDialog<void>(
    context: context,
    child: _UpdateDownloadDialog(
      info: info,
      downloader: downloader ?? UpdateDownloader.instance,
    ),
  );
}

/// 发现新版本时的首页提示弹窗：展示版本号、更新说明、可选「此版本不再提醒」勾选框，
/// 点「立即更新」后由调用方跳转到 GitHub 最新 Release 页面。
Future<UpdateDialogResult> showUpdateDialog(
  BuildContext context,
  UpdateInfo info, {
  String currentVersion = '',
  bool showDontRemind = true,
}) async {
  var dontRemind = false;
  final result = await showFloatingDialog<UpdateDialogResult>(
    context: context,
    child: _UpdateDialog(
      info: info,
      currentVersion: currentVersion,
      showDontRemind: showDontRemind,
      onDontRemindChanged: (value) => dontRemind = value,
    ),
  );
  // 点背景蒙层或按返回键关闭弹窗时（result == null），依然保留用户勾选的「不再提醒」。
  return result ?? UpdateDialogResult(update: false, dontRemind: dontRemind);
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({
    required this.info,
    required this.currentVersion,
    required this.showDontRemind,
    required this.onDontRemindChanged,
  });

  final UpdateInfo info;
  final String currentVersion;
  final bool showDontRemind;
  final ValueChanged<bool> onDontRemindChanged;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  bool _dontRemind = false;

  void _toggleDontRemind() {
    final next = !_dontRemind;
    setState(() => _dontRemind = next);
    widget.onDontRemindChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final notes = Updater.plainReleaseNotes(widget.info.notes);
    final meta = [
      if (widget.currentVersion.isNotEmpty) '当前版本 v${widget.currentVersion}',
      if (widget.info.sizeLabel.isNotEmpty)
        '${hoboIsIOS ? 'IPA' : '安装包'} ${widget.info.sizeLabel}',
    ].join(' · ');

    return AlertDialog(
      title: '发现新版本 v${widget.info.version}',
      showRim: false,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context)
              .pop(UpdateDialogResult(update: false, dontRemind: _dontRemind)),
          child: const Text('稍后'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context)
              .pop(UpdateDialogResult(update: true, dontRemind: _dontRemind)),
          child: Text(hoboIsIOS ? '前往发布页' : '立即更新'),
        ),
      ],
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 240, maxWidth: 300),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (meta.isNotEmpty)
              Text(
                meta,
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: scheme.onSurfaceVariant),
              ),
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: SingleChildScrollView(
                child: Text(
                  notes.isNotEmpty
                      ? notes
                      : hoboIsIOS
                      ? '已发布新版本，请前往 GitHub 发布页查看更新说明与 iOS 安装方式。'
                      : '已发布新版本，可前往 GitHub 查看更新说明并下载最新安装包。',
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(color: scheme.onSurface, height: 1.45),
                ),
              ),
            ),
            if (hoboIsIOS) ...[
              const SizedBox(height: 8),
              Text(
                'iOS 版不在应用内下载安装；未签名 IPA 需自行签名安装。',
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: scheme.onSurfaceVariant, height: 1.4),
              ),
            ],
            if (widget.showDontRemind) ...[
              const SizedBox(height: 12),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _toggleDontRemind,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Checkbox(
                        value: _dontRemind,
                        onChanged: (_) => _toggleDontRemind(),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '此版本不再提醒',
                        style: AppTextStyle.footnote
                            .of(context)
                            .copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _UpdateDownloadDialog extends StatefulWidget {
  const _UpdateDownloadDialog({required this.info, required this.downloader});

  final UpdateInfo info;
  final UpdateDownloader downloader;

  @override
  State<_UpdateDownloadDialog> createState() => _UpdateDownloadDialogState();
}

class _UpdateDownloadDialogState extends State<_UpdateDownloadDialog>
    with WidgetsBindingObserver {
  bool _autoInstallAttempted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.downloader.addListener(_onDownloaderChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final d = widget.downloader;
      if (d.state == UpdateDownloadState.ready &&
          d.info?.downloadUrl == widget.info.downloadUrl) {
        return;
      }
      if (!d.isBusy || d.info?.downloadUrl != widget.info.downloadUrl) {
        unawaited(d.start(widget.info));
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.downloader.removeListener(_onDownloaderChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(widget.downloader.recheckInstallPermission());
    }
  }

  void _onDownloaderChanged() {
    if (!mounted) return;
    final d = widget.downloader;
    if (!_autoInstallAttempted &&
        d.state == UpdateDownloadState.ready &&
        d.info?.downloadUrl == widget.info.downloadUrl) {
      _autoInstallAttempted = true;
      unawaited(d.install());
    }
  }

  void _backgroundClose() {
    final nav = Navigator.of(context);
    showHoboToast(context, '正在后台下载更新，可在设置「检查更新」查看进度');
    nav.pop();
  }

  Future<void> _retry() async {
    _autoInstallAttempted = false;
    await widget.downloader.start(widget.info);
  }

  Future<void> _cancel() async {
    final nav = Navigator.of(context);
    await widget.downloader.cancel();
    if (mounted) nav.pop();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.downloader,
      builder: (context, _) {
        final d = widget.downloader;
        final sameTarget = d.info?.downloadUrl == widget.info.downloadUrl;
        final state = sameTarget ? d.state : UpdateDownloadState.downloading;
        final scheme = context.colorScheme;
        final progress = sameTarget ? d.progress : null;
        final pct = progress != null ? '${(progress * 100).round()}%' : null;
        final speed = sameTarget ? formatTransferSpeed(d.bytesPerSecond) : '';
        final transferred = sameTarget
            ? (d.total > 0
                  ? '${formatTransferBytes(d.received)} / ${formatTransferBytes(d.total)}'
                  : formatTransferBytes(d.received))
            : widget.info.sizeLabel;

        final title = switch (state) {
          UpdateDownloadState.verifying => '正在校验安装包…',
          UpdateDownloadState.ready => '安装包已就绪',
          UpdateDownloadState.needPermission => '需要安装权限',
          UpdateDownloadState.failed => '更新下载失败',
          UpdateDownloadState.cancelled => '已取消下载',
          _ => '正在下载 v${widget.info.version}',
        };

        final actions = switch (state) {
          UpdateDownloadState.ready => [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('稍后'),
            ),
            TextButton(
              onPressed: () => unawaited(d.install()),
              child: const Text('立即安装'),
            ),
          ],
          UpdateDownloadState.needPermission => [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('稍后'),
            ),
            TextButton(
              onPressed: () =>
                  unawaited(UpdateInstaller.openInstallPermissionSettings()),
              child: const Text('前往授权'),
            ),
          ],
          UpdateDownloadState.failed || UpdateDownloadState.cancelled => [
            TextButton(
              onPressed: () {
                Navigator.of(context).pop();
                unawaited(openReleasePage(context, widget.info));
              },
              child: const Text('浏览器下载'),
            ),
            TextButton(
              onPressed: () => unawaited(_retry()),
              child: const Text('重试'),
            ),
          ],
          _ => [
            TextButton(
              onPressed: () => unawaited(_cancel()),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: _backgroundClose,
              child: const Text('后台下载'),
            ),
          ],
        };

        return AlertDialog(
          title: title,
          showRim: false,
          actions: actions,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 240, maxWidth: 300),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (state == UpdateDownloadState.downloading ||
                    state == UpdateDownloadState.idle ||
                    state == UpdateDownloadState.verifying) ...[
                  LinearProgressIndicator(
                    value: state == UpdateDownloadState.verifying
                        ? null
                        : progress,
                    minHeight: 6,
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          state == UpdateDownloadState.verifying
                              ? '正在核对 SHA-256 完整性…'
                              : [
                                  if (transferred.isNotEmpty) transferred,
                                  if (speed.isNotEmpty) speed,
                                ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.caption1
                              .of(context)
                              .copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
                      if (pct != null && state != UpdateDownloadState.verifying)
                        Text(
                          pct,
                          style: AppTextStyle.caption1
                              .of(context)
                              .copyWith(
                                fontWeight: FontWeight.w600,
                                color: scheme.onSurface,
                              ),
                        ),
                    ],
                  ),
                ] else if (state == UpdateDownloadState.ready) ...[
                  Text(
                    'Hobo v${widget.info.version} 已下载完成（${formatTransferBytes(d.total > 0 ? d.total : d.received)}），点击「立即安装」调起系统安装器。',
                    style: AppTextStyle.footnote
                        .of(context)
                        .copyWith(color: scheme.onSurface, height: 1.45),
                  ),
                ] else if (state == UpdateDownloadState.needPermission) ...[
                  Text(
                    'Android 需要允许 Hobo「安装未知应用」后才能启动安装器。授权后返回此页面即可点击「立即安装」。',
                    style: AppTextStyle.footnote
                        .of(context)
                        .copyWith(color: scheme.onSurface, height: 1.45),
                  ),
                ] else ...[
                  Text(
                    d.error ?? '下载未完成，可点击重试继续下载，或改用浏览器打开发布页。',
                    style: AppTextStyle.footnote
                        .of(context)
                        .copyWith(color: scheme.onSurface, height: 1.45),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
