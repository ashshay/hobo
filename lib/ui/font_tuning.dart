import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../data/font_scale.dart';
import '../data/settings.dart';
import 'widgets/status_style_scope.dart';

/// 把分类排版设置接到文字上：字号按倍数缩放，行距按全局行高倍率缩放，字重按档位覆盖。
extension HoboFontTuning on BuildContext {
  /// 只在该分类的配置变化时重建调用方，拖动别的分类不会牵动整页。
  /// 独立组件单测未注入 [Settings] 时安全退回默认配置。
  FontTuning fontTuningOf(FontCategory category) {
    final scoped = StatusStyleScope.maybeOf(this);
    if (scoped != null) return scoped.tuningOf(category);
    try {
      return select<Settings, FontTuning>(
        (settings) => settings.tuningOf(category),
      );
    } on ProviderNotFoundException {
      return const FontTuning();
    }
  }

  /// 读取全局行距倍率；独立组件单测未注入 [Settings] 时安全退回 `1.0`。
  double lineHeightScale() {
    final scoped = StatusStyleScope.maybeOf(this);
    if (scoped != null) return scoped.lineHeightScale;
    try {
      return select<Settings, double>((settings) => settings.lineHeightScale);
    } on ProviderNotFoundException {
      return 1.0;
    }
  }

  /// 将分类字号倍数、字重与全局行距倍率应用到 [base] 上。
  ///
  /// [fontSize] 指定该处的基准字号（分类缩放会乘在它上面）；
  /// [emphasized] 仅在字重选「默认」时决定沿用常规还是强调字重；
  /// 行距仅作用于正文/转发/评论/楼中楼以及显式指定 [height] 的行内作者名。
  TextStyle tuneText(
    AppTextStyle base,
    FontCategory category, {
    bool emphasized = false,
    double? fontSize,
    double? height,
    Color? color,
  }) {
    final resolved = base.of(this, emphasized: emphasized);
    final baseSize = fontSize ?? resolved.fontSize;
    final tuning = fontTuningOf(category);
    final baseHeight = height ?? resolved.height;
    final scaleHeight = category != FontCategory.author || height != null;
    final effectiveHeight = (scaleHeight && baseHeight != null)
        ? baseHeight * lineHeightScale()
        : baseHeight;
    return resolved.copyWith(
      fontSize: baseSize == null ? null : baseSize * tuning.scale,
      fontWeight: tuning.weight.weight ?? resolved.fontWeight,
      height: effectiveHeight,
      color: color ?? resolved.color,
    );
  }
}
