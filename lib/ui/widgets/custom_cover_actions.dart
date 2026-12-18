import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/custom_images.dart';
import '../../data/settings.dart';
import 'common.dart';

/// 个人页头图的动作菜单：选一张新图，或恢复微博默认头图。
Future<void> chooseProfileCover(BuildContext context, String uid) async {
  if (uid.isEmpty) return;
  final settings = context.read<Settings>();
  final hasCustom = storedImageExists(settings.profileCoverFor(uid));
  await showHoboActionSheet(
    context,
    title: '个人页头图',
    actions: [
      (
        hasCustom ? '更换头图' : '从相册选择头图',
        () {
          unawaited(pickProfileCover(context, uid));
        },
      ),
      if (hasCustom)
        (
          '恢复默认头图',
          () {
            unawaited(resetProfileCover(context, uid));
          },
        ),
    ],
  );
}

/// 从相册选头图，复制进本机私有目录并记到该 uid 名下（不写回微博）。
Future<void> pickProfileCover(BuildContext context, String uid) async {
  if (uid.isEmpty) return;
  final settings = context.read<Settings>();
  final old = settings.profileCoverFor(uid);
  final safeUid = uid.replaceAll(RegExp(r'[^0-9A-Za-z_-]'), '_');
  try {
    final path = await pickAndStoreImage(
      category: 'profile',
      name: 'cover_$safeUid',
      maxWidth: 2000,
    );
    if (path == null) return;
    if (!context.mounted) {
      unawaited(deleteStoredImage(path));
      return;
    }
    settings.applyProfileCover(uid, path);
    unawaited(deleteStoredImage(old));
    showHoboToast(context, '个人页头图已更新（仅本机生效）');
  } on Object catch (e) {
    if (context.mounted) {
      showHoboToast(context, '选择图片失败：$e', level: BannerLevel.error);
    }
  }
}

/// 清掉该 uid 的本机头图，回到微博资料里的默认封面。
Future<void> resetProfileCover(BuildContext context, String uid) async {
  if (uid.isEmpty) return;
  final settings = context.read<Settings>();
  final old = settings.profileCoverFor(uid);
  if (old.isEmpty) return;
  settings.clearProfileCover(uid);
  unawaited(deleteStoredImage(old));
  if (context.mounted) showHoboToast(context, '已恢复微博默认头图');
}
