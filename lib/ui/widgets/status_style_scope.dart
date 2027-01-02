import 'package:flutter/widgets.dart';

import '../../data/font_scale.dart';
import '../../data/settings.dart';

/// 列表层一次性订阅的样式与省流配置快照，避免每张卡片和每张图片各自注册
/// 十余个 `context.select<Settings, ...>` 监听器。
@immutable
class StatusStyleData {
  const StatusStyleData({
    required this.flatStatusStyle,
    required this.dataSaverMode,
    required this.dataSaverHideImages,
    required this.lineHeightScale,
    required this.authorTuning,
    required this.bodyTuning,
    required this.retweetTuning,
    required this.commentTuning,
    required this.subcommentTuning,
    required this.remarksRevision,
    required this.userRemarks,
  });

  factory StatusStyleData.fromSettings(Settings s) => StatusStyleData(
    flatStatusStyle: s.flatStatusStyle,
    dataSaverMode: s.dataSaverMode,
    dataSaverHideImages: s.dataSaverHideImages,
    lineHeightScale: s.lineHeightScale,
    authorTuning: s.tuningOf(FontCategory.author),
    bodyTuning: s.tuningOf(FontCategory.body),
    retweetTuning: s.tuningOf(FontCategory.retweet),
    commentTuning: s.tuningOf(FontCategory.comment),
    subcommentTuning: s.tuningOf(FontCategory.subcomment),
    remarksRevision: s.remarksRevision,
    userRemarks: s.userRemarksView,
  );

  final bool flatStatusStyle;
  final DataSaverMode dataSaverMode;
  final bool dataSaverHideImages;
  final double lineHeightScale;
  final FontTuning authorTuning;
  final FontTuning bodyTuning;
  final FontTuning retweetTuning;
  final FontTuning commentTuning;
  final FontTuning subcommentTuning;
  final int remarksRevision;
  final Map<String, String> userRemarks;

  FontTuning tuningOf(FontCategory category) => switch (category) {
    FontCategory.author => authorTuning,
    FontCategory.body => bodyTuning,
    FontCategory.retweet => retweetTuning,
    FontCategory.comment => commentTuning,
    FontCategory.subcomment => subcommentTuning,
  };

  String remarkForUser(String uid) =>
      uid.isEmpty ? '' : (userRemarks[uid] ?? '');

  String nameForUser(String uid, String fallback) {
    final remark = remarkForUser(uid);
    return remark.isEmpty ? fallback : remark;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is StatusStyleData &&
          flatStatusStyle == other.flatStatusStyle &&
          dataSaverMode == other.dataSaverMode &&
          dataSaverHideImages == other.dataSaverHideImages &&
          lineHeightScale == other.lineHeightScale &&
          authorTuning == other.authorTuning &&
          bodyTuning == other.bodyTuning &&
          retweetTuning == other.retweetTuning &&
          commentTuning == other.commentTuning &&
          subcommentTuning == other.subcommentTuning &&
          remarksRevision == other.remarksRevision;

  @override
  int get hashCode => Object.hash(
    flatStatusStyle,
    dataSaverMode,
    dataSaverHideImages,
    lineHeightScale,
    authorTuning,
    bodyTuning,
    retweetTuning,
    commentTuning,
    subcommentTuning,
    remarksRevision,
  );
}

/// 向下传递 [StatusStyleData] 的轻量作用域；未挂载时各组件自动回退到
/// 原有的 `context.select<Settings, ...>` 路径，兼容独立预览与单测。
class StatusStyleScope extends InheritedWidget {
  const StatusStyleScope({
    super.key,
    required this.data,
    required super.child,
  });

  final StatusStyleData data;

  static StatusStyleData? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<StatusStyleScope>()?.data;

  @override
  bool updateShouldNotify(covariant StatusStyleScope oldWidget) =>
      data != oldWidget.data;
}
