import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:provider/provider.dart';

import '../../data/settings.dart';
import 'glyphs.dart';
import 'status_style_scope.dart';

/// 昵称与备注状态一次性读取：在 [StatusStyleScope] 内走 O(1) 作用域查找，
/// 独立组件回退为单次 `context.select`，避免同一卡片重复订阅两次 [Settings]。
({String name, bool hasRemark}) remarkInfoOf(
  BuildContext context,
  String uid,
  String fallback,
) {
  if (uid.isEmpty) return (name: fallback, hasRemark: false);
  final scoped = StatusStyleScope.maybeOf(context);
  if (scoped != null) {
    final remark = scoped.remarkForUser(uid);
    return remark.isEmpty
        ? (name: fallback, hasRemark: false)
        : (name: remark, hasRemark: true);
  }
  try {
    return context.select<Settings, ({String name, bool hasRemark})>((
      settings,
    ) {
      final remark = settings.remarkForUser(uid);
      return remark.isEmpty
          ? (name: fallback, hasRemark: false)
          : (name: remark, hasRemark: true);
    });
  } on ProviderNotFoundException {
    // 组件单测经常只挂 Settings 不挂 Store：这时按原昵称显示即可，不把测试逼死。
    return (name: fallback, hasRemark: false);
  }
}

/// 昵称展示的统一切口：设过本地备注就用备注，否则用接口给的昵称。
///
/// 卡片、评论、楼中楼预览、主页标题都走这里，备注才会处处生效；
/// `context.select` 只订阅「这个人」的备注，改别人的备注不会让整列表重建。
String remarkNameOf(BuildContext context, String uid, String fallback) {
  if (uid.isEmpty) return fallback;
  final scoped = StatusStyleScope.maybeOf(context);
  if (scoped != null) return scoped.nameForUser(uid, fallback);
  try {
    return context.select<Settings, String>(
      (settings) => settings.nameForUser(uid, fallback),
    );
  } on ProviderNotFoundException {
    // 组件单测经常只挂 Settings 不挂 Store：这时按原昵称显示即可，不把测试逼死。
    return fallback;
  }
}

/// 这个用户有没有本地备注（用于显示图钉标记）。
bool hasRemarkOf(BuildContext context, String uid) {
  if (uid.isEmpty) return false;
  final scoped = StatusStyleScope.maybeOf(context);
  if (scoped != null) return scoped.remarkForUser(uid).isNotEmpty;
  try {
    return context.select<Settings, bool>(
      (settings) => settings.remarkForUser(uid).isNotEmpty,
    );
  } on ProviderNotFoundException {
    return false;
  }
}

/// 名字后面那枚小标记：提醒「这是你起的备注，不是对方昵称」。
class AuthorRemarkMark extends StatelessWidget {
  const AuthorRemarkMark({super.key, required this.color, this.size = 11});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 2),
      child: GlyphIcon(HoboGlyphs.tag, size: size, color: color),
    );
  }
}
