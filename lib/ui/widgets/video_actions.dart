import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/media_saver.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import 'common.dart';

/// 保存一条微博里的视频：单段就是「保存视频」，多段就是「一键保存全部视频」。
///
/// 与批量存图同一套收尾方式：提前拿到全局 [BannerHostState]，
/// 用户中途返回上一页也能收到结果；多段时横幅里带「第 n/N 个」。
Future<void> saveAllVideosToGallery(
  BuildContext context,
  List<VideoInfo> videos,
) async {
  final targets = [
    for (final video in videos)
      if (video.url.trim().isNotEmpty) video,
  ];
  if (targets.isEmpty) {
    showHoboToast(context, '没有可保存的视频', level: BannerLevel.warning);
    return;
  }
  final repo = context.read<Repo>();
  final banner = BannerHost.maybeOf(context);
  final total = targets.length;
  var saved = 0;
  final failures = <Object>[];

  for (var i = 0; i < total; i++) {
    if (banner != null && banner.mounted) {
      banner.show(
        total > 1 ? '正在保存第 ${i + 1}/$total 个视频…' : '正在保存视频…',
      );
    }
    try {
      await MediaSaver.saveVideo(targets[i].url, cookie: repo.cookie());
      saved++;
    } on Object catch (e) {
      failures.add(e);
    }
  }

  final message = switch ((saved, failures.isEmpty)) {
    (_, true) when total > 1 => '已保存 $saved 个视频到相册',
    (_, true) => '已保存视频到相册',
    (0, false) => '保存失败：${failures.first}',
    _ => '已保存 $saved/$total 个视频，失败 ${failures.length} 个',
  };
  final level = failures.isEmpty
      ? BannerLevel.info
      : (saved == 0 ? BannerLevel.error : BannerLevel.warning);

  if (banner != null && banner.mounted) {
    banner.show(message, level: level);
  } else if (context.mounted) {
    showHoboToast(context, message, level: level);
  }
}
