import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../data/repo.dart';
import 'capsule.dart';
import 'glyphs.dart';

/// 微博上线的年份，作为时间选择器的最早可选年份。
const int _kMinWeiboYear = 2009;

enum _TimePickerMode { yearMonth, calendar }

/// 打开可视化「按时间查找」半屏面板：
/// - 顶部快捷预设（不限 / 近24小时 / 近7天 / 近30天 / 今年 / 去年）
/// - 「按年月快选」：快速定位某年某月或整年微博
/// - 「按日历自选」：点选单日或任意起止日期区间
///
/// 取消返回 null；确认返回选中的 [WeiboTimeSelection]（含「不限」）。
Future<WeiboTimeSelection?> showWeiboTimeRangeSheet(
  BuildContext context, {
  WeiboTimeSelection initial = WeiboTimeSelection.any,
  String title = '按时间查找',
  DateTime? now,
}) {
  return showSheet<WeiboTimeSelection>(
    context: context,
    builder: (sheetContext) => _WeiboTimeRangeSheet(
      initial: initial,
      title: title,
      today: dateOnly(now ?? DateTime.now()),
    ),
  );
}

/// 统一的「按时间」筛选胶囊按钮，供个人主页、搜 TA 的微博、全站搜索与超话搜索复用。
class WeiboTimeFilterPill extends StatelessWidget {
  const WeiboTimeFilterPill({
    super.key,
    required this.selection,
    required this.onTap,
    this.onClear,
    this.emptyLabel = '按时间',
    this.now,
  });

  final WeiboTimeSelection selection;
  final VoidCallback onTap;
  final VoidCallback? onClear;
  final String emptyLabel;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final active = selection.isActive;
    final label = selection.shortLabel(now: now, emptyLabel: emptyLabel);
    final bg = active
        ? scheme.primary.withValues(alpha: context.isM3 ? 0.16 : 0.14)
        : scheme.surfaceContainerHigh.withValues(alpha: 0.9);
    final fg = active ? scheme.primary : scheme.onSurfaceVariant;
    final border = active
        ? scheme.primary.withValues(alpha: 0.35)
        : scheme.outlineVariant.withValues(alpha: 0.4);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          container: true,
          button: true,
          label: active ? '按时间筛选，当前$label' : emptyLabel,
          excludeSemantics: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Container(
              height: 34,
              padding: EdgeInsets.fromLTRB(
                10,
                0,
                active && onClear != null ? 6 : 10,
                0,
              ),
              decoration: ShapeDecoration(
                color: bg,
                shape: RoundedSuperellipseBorder(
                  borderRadius: BorderRadius.circular(17),
                  side: BorderSide(color: border, width: 0.75),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  GlyphIcon(HoboGlyphs.clock, size: 15, color: fg),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.footnote.of(context).copyWith(
                        fontSize: 13,
                        fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                        color: fg,
                      ),
                    ),
                  ),
                  if (!active) ...[
                    const SizedBox(width: 2),
                    GlyphIcon(Glyphs.caretDown, size: 14, color: fg),
                  ],
                  if (active && onClear != null) ...[
                    const SizedBox(width: 4),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onClear,
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Text(
                          '✕',
                          style: AppTextStyle.caption2.of(context).copyWith(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: fg,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _WeiboTimeRangeSheet extends StatefulWidget {
  const _WeiboTimeRangeSheet({
    required this.initial,
    required this.title,
    required this.today,
  });

  final WeiboTimeSelection initial;
  final String title;
  final DateTime today;

  @override
  State<_WeiboTimeRangeSheet> createState() => _WeiboTimeRangeSheetState();
}

class _WeiboTimeRangeSheetState extends State<_WeiboTimeRangeSheet> {
  late WeiboTimeSelection _selection;
  late _TimePickerMode _mode;
  late int _viewYear;
  late int _calYear;
  late int _calMonth;

  @override
  void initState() {
    super.initState();
    _selection = widget.initial;
    final anchor = _selection.startDate ?? widget.today;
    _viewYear = anchor.year.clamp(_kMinWeiboYear, widget.today.year);
    _calYear = _viewYear;
    _calMonth = anchor.month;
    final isExactDays =
        _selection.timeRange == SearchTimeRange.custom &&
        _selection.startDate != null &&
        _selection.endDate != null &&
        !isWholeMonth(
          _selection.startDate!,
          _selection.endDate!,
          now: widget.today,
        ) &&
        !isWholeYear(
          _selection.startDate!,
          _selection.endDate!,
          now: widget.today,
        );
    _mode = isExactDays ? _TimePickerMode.calendar : _TimePickerMode.yearMonth;
  }

  void _selectPreset(WeiboTimeSelection next) {
    setState(() {
      _selection = next;
      if (next.startDate != null) {
        _viewYear = next.startDate!.year.clamp(
          _kMinWeiboYear,
          widget.today.year,
        );
        _calYear = _viewYear;
        _calMonth = next.startDate!.month;
      }
    });
  }

  void _shiftCalendarMonth(int delta) {
    final next = DateTime(_calYear, _calMonth + delta, 1);
    final minMonth = DateTime(_kMinWeiboYear, 1, 1);
    final maxMonth = DateTime(widget.today.year, widget.today.month, 1);
    if (next.isBefore(minMonth) || next.isAfter(maxMonth)) return;
    setState(() {
      _calYear = next.year;
      _calMonth = next.month;
      _viewYear = next.year;
    });
  }

  void _tapCalendarDay(DateTime day) {
    if (day.isAfter(widget.today)) return;
    setState(() {
      final s = _selection.startDate;
      final e = _selection.endDate;
      final hasSingleDay =
          _selection.timeRange == SearchTimeRange.custom &&
          s != null &&
          e != null &&
          isSameDay(s, e);
      if (hasSingleDay && !isSameDay(s, day)) {
        _selection = WeiboTimeSelection.customRange(s, day);
      } else {
        _selection = WeiboTimeSelection.day(day);
      }
    });
  }

  Widget _buildPresetChip(
    BuildContext context, {
    required String label,
    required bool selected,
    required VoidCallback onPressed,
  }) {
    if (context.isM3) {
      return FilterChip(
        label: label,
        selected: selected,
        onSelected: (_) => onPressed(),
      );
    }
    return Chip(label: label, selected: selected, onPressed: onPressed);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final thisYear = WeiboTimeSelection.year(
      widget.today.year,
      now: widget.today,
    );
    final lastYear = WeiboTimeSelection.year(
      widget.today.year - 1,
      now: widget.today,
    );

    final maxSheetHeight = MediaQuery.sizeOf(context).height * 0.88;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxSheetHeight),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.title3.of(context).copyWith(
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                  TextButton(
                    key: const ValueKey('time-range-reset'),
                    onPressed: _selection.isActive
                        ? () => _selectPreset(WeiboTimeSelection.any)
                        : null,
                    child: const Text('重置'),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: ShapeDecoration(
                          color: _selection.isActive
                              ? scheme.primary.withValues(alpha: 0.10)
                              : scheme.surfaceContainerHigh,
                          shape: AppShape.all(context.corner(AppCorner.md)),
                        ),
                        child: Row(
                          children: [
                            GlyphIcon(
                              HoboGlyphs.clock,
                              size: 16,
                              color: _selection.isActive
                                  ? scheme.primary
                                  : scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _selection.detailLabel(now: widget.today),
                                key: const ValueKey('time-range-summary'),
                                style: AppTextStyle.footnote
                                    .of(context)
                                    .copyWith(
                                      fontSize: 13,
                                      fontWeight: _selection.isActive
                                          ? FontWeight.w600
                                          : FontWeight.w400,
                                      color: _selection.isActive
                                          ? scheme.primary
                                          : scheme.onSurfaceVariant,
                                    ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          _buildPresetChip(
                            context,
                            label: '不限',
                            selected: !_selection.isActive,
                            onPressed: () =>
                                _selectPreset(WeiboTimeSelection.any),
                          ),
                          _buildPresetChip(
                            context,
                            label: '近24小时',
                            selected:
                                _selection.timeRange == SearchTimeRange.day,
                            onPressed: () => _selectPreset(
                              const WeiboTimeSelection(
                                timeRange: SearchTimeRange.day,
                              ),
                            ),
                          ),
                          _buildPresetChip(
                            context,
                            label: '近7天',
                            selected:
                                _selection.timeRange == SearchTimeRange.week,
                            onPressed: () => _selectPreset(
                              const WeiboTimeSelection(
                                timeRange: SearchTimeRange.week,
                              ),
                            ),
                          ),
                          _buildPresetChip(
                            context,
                            label: '近30天',
                            selected:
                                _selection.timeRange == SearchTimeRange.month,
                            onPressed: () => _selectPreset(
                              const WeiboTimeSelection(
                                timeRange: SearchTimeRange.month,
                              ),
                            ),
                          ),
                          _buildPresetChip(
                            context,
                            label: '今年',
                            selected: _selection == thisYear,
                            onPressed: () => _selectPreset(thisYear),
                          ),
                          if (widget.today.year > _kMinWeiboYear)
                            _buildPresetChip(
                              context,
                              label: '去年',
                              selected: _selection == lastYear,
                              onPressed: () => _selectPreset(lastYear),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 280),
                          child: HoboCapsule<_TimePickerMode>(
                            key: const ValueKey('time-picker-mode-capsule'),
                            segments: const [
                              (_TimePickerMode.yearMonth, '按年月快选'),
                              (_TimePickerMode.calendar, '按日历自选'),
                            ],
                            value: _mode,
                            onChanged: (next) => setState(() => _mode = next),
                            height: 34,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (_mode == _TimePickerMode.yearMonth)
                        _buildYearMonthGrid(context)
                      else
                        _buildCalendarGrid(context),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  key: const ValueKey('time-range-confirm'),
                  onPressed: () => Navigator.of(context).pop(_selection),
                  child: Text(_selection.isActive ? '确定查找' : '不限时间'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildYearMonthGrid(BuildContext context) {
    final scheme = context.colorScheme;
    final canPrevYear = _viewYear > _kMinWeiboYear;
    final canNextYear = _viewYear < widget.today.year;
    final wholeViewYear = WeiboTimeSelection.year(
      _viewYear,
      now: widget.today,
    );
    final isWholeYearSelected = _selection == wholeViewYear;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            IconButton(
              key: const ValueKey('time-picker-prev-year'),
              onPressed: canPrevYear
                  ? () => setState(() {
                      _viewYear--;
                      _calYear = _viewYear;
                    })
                  : null,
              tooltip: '上一年',
              icon: const GlyphIcon(Glyphs.chevronBack, size: 20),
            ),
            Expanded(
              child: Center(
                child: Text(
                  '$_viewYear年',
                  key: const ValueKey('time-picker-year-label'),
                  style: AppTextStyle.headline.of(context).copyWith(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                  ),
                ),
              ),
            ),
            IconButton(
              key: const ValueKey('time-picker-next-year'),
              onPressed: canNextYear
                  ? () => setState(() {
                      _viewYear++;
                      _calYear = _viewYear;
                      if (_calYear == widget.today.year &&
                          _calMonth > widget.today.month) {
                        _calMonth = widget.today.month;
                      }
                    })
                  : null,
              tooltip: '下一年',
              icon: const GlyphIcon(Glyphs.chevronForward, size: 20),
            ),
            const SizedBox(width: 4),
            _buildPresetChip(
              context,
              label: '选全年',
              selected: isWholeYearSelected,
              onPressed: () => _selectPreset(wholeViewYear),
            ),
          ],
        ),
        const SizedBox(height: 8),
        for (var row = 0; row < 3; row++) ...[
          if (row > 0) const SizedBox(height: 8),
          Row(
            children: [
              for (var col = 0; col < 4; col++) ...[
                if (col > 0) const SizedBox(width: 8),
                Expanded(
                  child: _buildMonthCell(
                    context,
                    month: row * 4 + col + 1,
                    yearSelected: isWholeYearSelected,
                  ),
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildMonthCell(
    BuildContext context, {
    required int month,
    required bool yearSelected,
  }) {
    final scheme = context.colorScheme;
    final disabled =
        _viewYear > widget.today.year ||
        (_viewYear == widget.today.year && month > widget.today.month);
    final candidate = WeiboTimeSelection.month(
      _viewYear,
      month,
      now: widget.today,
    );
    final selected = !disabled && _selection == candidate;
    final bg = selected
        ? scheme.primary
        : yearSelected && !disabled
        ? scheme.primary.withValues(alpha: 0.14)
        : scheme.surfaceContainerHigh;
    final fg = disabled
        ? scheme.onSurfaceVariant.withValues(alpha: 0.35)
        : selected
        ? scheme.onPrimary
        : yearSelected
        ? scheme.primary
        : scheme.onSurface;

    return Semantics(
      button: true,
      enabled: !disabled,
      selected: selected,
      label: '$_viewYear年$month月',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: disabled ? null : () => _selectPreset(candidate),
        child: Container(
          key: ValueKey('time-picker-month-$_viewYear-$month'),
          height: 36,
          alignment: Alignment.center,
          decoration: ShapeDecoration(
            color: bg,
            shape: AppShape.all(context.corner(AppCorner.sm)),
          ),
          child: Text(
            '$month月',
            style: AppTextStyle.footnote.of(context).copyWith(
              fontSize: 13,
              fontWeight: selected || yearSelected
                  ? FontWeight.w600
                  : FontWeight.w500,
              color: fg,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCalendarGrid(BuildContext context) {
    final scheme = context.colorScheme;
    final firstDay = DateTime(_calYear, _calMonth, 1);
    final daysInMonth = DateTime(_calYear, _calMonth + 1, 0).day;
    // Monday = 1 .. Sunday = 7 -> leading blanks 0..6
    final leadingBlanks = firstDay.weekday - 1;
    final totalCells = leadingBlanks + daysInMonth;
    final rows = (totalCells + 6) ~/ 7;

    final canPrevMonth =
        _calYear > _kMinWeiboYear || (_calYear == _kMinWeiboYear && _calMonth > 1);
    final canNextMonth =
        _calYear < widget.today.year ||
        (_calYear == widget.today.year && _calMonth < widget.today.month);

    const weekdays = ['一', '二', '三', '四', '五', '六', '日'];

    final selStart = _selection.timeRange == SearchTimeRange.custom
        ? _selection.startDate
        : null;
    final selEnd = _selection.timeRange == SearchTimeRange.custom
        ? _selection.endDate
        : null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            IconButton(
              key: const ValueKey('time-picker-cal-prev'),
              onPressed: canPrevMonth ? () => _shiftCalendarMonth(-1) : null,
              tooltip: '上一月',
              icon: const GlyphIcon(Glyphs.chevronBack, size: 20),
            ),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() {
                  _viewYear = _calYear;
                  _mode = _TimePickerMode.yearMonth;
                }),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Center(
                    child: Text(
                      '$_calYear年${_calMonth.toString().padLeft(2, '0')}月',
                      key: const ValueKey('time-picker-cal-title'),
                      style: AppTextStyle.headline.of(context).copyWith(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            IconButton(
              key: const ValueKey('time-picker-cal-next'),
              onPressed: canNextMonth ? () => _shiftCalendarMonth(1) : null,
              tooltip: '下一月',
              icon: const GlyphIcon(Glyphs.chevronForward, size: 20),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            for (final w in weekdays)
              Expanded(
                child: Center(
                  child: Text(
                    w,
                    style: AppTextStyle.caption2.of(context).copyWith(
                      fontSize: 11,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        for (var r = 0; r < rows; r++) ...[
          if (r > 0) const SizedBox(height: 4),
          Row(
            children: [
              for (var c = 0; c < 7; c++)
                Expanded(
                  child: _buildDayCell(
                    context,
                    cellIndex: r * 7 + c,
                    leadingBlanks: leadingBlanks,
                    daysInMonth: daysInMonth,
                    selStart: selStart,
                    selEnd: selEnd,
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        Text(
          '点选一天查当日，再点另一天查日期区间',
          style: AppTextStyle.caption2.of(context).copyWith(
            fontSize: 11,
            color: scheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _buildDayCell(
    BuildContext context, {
    required int cellIndex,
    required int leadingBlanks,
    required int daysInMonth,
    required DateTime? selStart,
    required DateTime? selEnd,
  }) {
    final dayNum = cellIndex - leadingBlanks + 1;
    if (dayNum < 1 || dayNum > daysInMonth) {
      return const SizedBox(height: 36);
    }
    final scheme = context.colorScheme;
    final day = DateTime(_calYear, _calMonth, dayNum);
    final disabled = day.isAfter(widget.today);
    final isToday = isSameDay(day, widget.today);
    final isStart = selStart != null && isSameDay(day, selStart);
    final isEnd = selEnd != null && isSameDay(day, selEnd);
    final isEdge = isStart || isEnd;
    final inRange =
        selStart != null &&
        selEnd != null &&
        day.isAfter(dateOnly(selStart)) &&
        day.isBefore(dateOnly(selEnd));

    final fg = disabled
        ? scheme.onSurfaceVariant.withValues(alpha: 0.30)
        : isEdge
        ? scheme.onPrimary
        : inRange || isToday
        ? scheme.primary
        : scheme.onSurface;

    return Semantics(
      button: true,
      enabled: !disabled,
      selected: isEdge || inRange,
      label: formatYmd(day),
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: disabled ? null : () => _tapCalendarDay(day),
        child: Container(
          key: ValueKey('time-picker-day-${formatYmd(day)}'),
          height: 32,
          alignment: Alignment.center,
          decoration: inRange
              ? BoxDecoration(color: scheme.primary.withValues(alpha: 0.14))
              : null,
          child: Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: isEdge
                ? ShapeDecoration(color: scheme.primary, shape: AppShape.full)
                : isToday
                ? ShapeDecoration(
                    shape: RoundedSuperellipseBorder(
                      borderRadius: BorderRadius.circular(15),
                      side: BorderSide(color: scheme.primary, width: 1.2),
                    ),
                  )
                : null,
            child: Text(
              '$dayNum',
              style: AppTextStyle.footnote.of(context).copyWith(
                fontSize: 13,
                fontWeight: isEdge || isToday
                    ? FontWeight.w600
                    : FontWeight.w400,
                color: fg,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
