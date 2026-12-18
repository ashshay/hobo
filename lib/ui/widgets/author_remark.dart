import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:provider/provider.dart';

import '../../data/settings.dart';
import 'glyphs.dart';

/// 昵称展示的统一切口：设过本地备注就用备注，否则用接口给的昵称。
///
/// 卡片、评论、楼中楼预览、主页标题都走这里，备注才会处处生效；
/// `context.select` 只订阅「这个人」的备注，改别人的备注不会让整列表重建。
String remarkNameOf(BuildContext context, String uid, String fallback) {
  if (uid.isEmpty) return fallback;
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
