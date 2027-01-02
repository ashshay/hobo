import 'dart:async';

import 'package:flutter/foundation.dart';

/// 首页底栏 / 侧栏按钮的指示器状态。
enum HomeIndicatorMode {
  /// 默认首页按钮（「微博」）。
  home,

  /// 信息流滚动浏览后切换为刷新按钮（「刷新」）。
  refresh,

  /// 点击刷新后正在拉取最新微博（旋转刷新图标）。
  refreshing,

  /// 刷新完成，展示本次刷新出的新微博数量（超过 99 显示 `99+`），一段时间后变回 [home]。
  count,
}

/// 首页的「顶栏 / 底栏是否隐藏」、「回到顶部」、「刷新到最新」与「首页按钮指示器」状态。
///
/// 信息流滚动时由 [FeedPage] 置位，外壳据此把顶栏和底栏一起滑走并切换首页按钮形态；
/// 单击已选中的底栏「微博」通过 [requestHomeTop] 响应（刷新按钮态直接刷新，其余回顶或刷新），
/// 双击底栏「微博」通过 [requestHomeRefresh] 回顶并刷新到最新一条。
class ChromeController extends ChangeNotifier {
  ChromeController({
    this.countDisplayDuration = defaultCountDisplayDuration,
  });

  /// 刷新数量指示器展示时长，到期后自动恢复为首页按钮。
  static const Duration defaultCountDisplayDuration = Duration(
    milliseconds: 3200,
  );

  final Duration countDisplayDuration;
  bool _hidden = false;
  int _homeTopRequests = 0;
  int _homeRequests = 0;
  HomeIndicatorMode _homeIndicator = HomeIndicatorMode.home;
  int _refreshedCount = 0;
  Timer? _indicatorResetTimer;
  HomeIndicatorMode _discoverIndicator = HomeIndicatorMode.home;
  int _discoverRefreshedCount = 0;
  int _discoverTopRequests = 0;
  int _discoverRefreshRequests = 0;
  Timer? _discoverIndicatorResetTimer;

  bool get hidden => _hidden;

  /// 单击已选中「微博」格的累加计数：列表不在顶部时平滑回顶，刷新按钮态或已在顶部时刷新。
  int get homeTopRequests => _homeTopRequests;

  /// 双击底栏「微博」的累加计数，按钮在收不到命令时才复用。
  int get homeRequests => _homeRequests;

  /// 首页按钮当前所处的指示器形态。
  HomeIndicatorMode get homeIndicator => _homeIndicator;

  /// 最近一次刷新得到的新微博数量（用于 [HomeIndicatorMode.count]）。
  int get refreshedCount => _refreshedCount;

  /// 格式化刷新出的微博数量：超过 99 显示 `99+`。
  static String formatRefreshedCount(int count) {
    if (count <= 0) return '0';
    return count > 99 ? '99+' : '$count';
  }

  /// 当前数量指示器要展示的文案。
  String get refreshedCountLabel => formatRefreshedCount(_refreshedCount);

  void setHidden(bool value) {
    if (_hidden == value) return;
    _hidden = value;
    notifyListeners();
  }

  void requestHomeTop() {
    _homeTopRequests++;
    notifyListeners();
  }

  void requestHomeRefresh() {
    _homeRequests++;
    notifyListeners();
  }

  /// 滚动信息流时切换首页按钮是否显示为「刷新按钮」。
  /// 正在刷新或展示刷新数量期间不打断当前反馈。
  void setHomeRefreshPrompt(bool show) {
    if (_homeIndicator == HomeIndicatorMode.refreshing ||
        _homeIndicator == HomeIndicatorMode.count) {
      return;
    }
    final next = show ? HomeIndicatorMode.refresh : HomeIndicatorMode.home;
    if (_homeIndicator == next) return;
    _homeIndicator = next;
    notifyListeners();
  }

  /// 开始刷新：立刻进入旋转刷新态。
  void beginHomeRefresh() {
    _indicatorResetTimer?.cancel();
    _indicatorResetTimer = null;
    if (_homeIndicator == HomeIndicatorMode.refreshing) return;
    _homeIndicator = HomeIndicatorMode.refreshing;
    notifyListeners();
  }

  /// 刷新完成：切为新微博数量指示器，并在 [countDisplayDuration] 后自动恢复为首页按钮。
  void completeHomeRefresh(int count) {
    _indicatorResetTimer?.cancel();
    _refreshedCount = count < 0 ? 0 : count;
    _homeIndicator = HomeIndicatorMode.count;
    notifyListeners();
    _indicatorResetTimer = Timer(countDisplayDuration, () {
      _indicatorResetTimer = null;
      if (_homeIndicator == HomeIndicatorMode.count) {
        _homeIndicator = HomeIndicatorMode.home;
        notifyListeners();
      }
    });
  }

  /// 刷新中断或失败时退出旋转刷新态。
  void cancelHomeRefresh({bool restoreRefresh = false}) {
    _indicatorResetTimer?.cancel();
    _indicatorResetTimer = null;
    final next = restoreRefresh
        ? HomeIndicatorMode.refresh
        : HomeIndicatorMode.home;
    if (_homeIndicator == next) return;
    _homeIndicator = next;
    notifyListeners();
  }

  /// 切换栏目 / 账号时重置首页按钮回默认态。
  void resetHomeIndicator() {
    _indicatorResetTimer?.cancel();
    _indicatorResetTimer = null;
    if (_homeIndicator == HomeIndicatorMode.home && _refreshedCount == 0) {
      return;
    }
    _homeIndicator = HomeIndicatorMode.home;
    _refreshedCount = 0;
    notifyListeners();
  }

  // ---- 发现页（底栏第 2 格）的指示器：与首页同一套形态与交互 ----

  /// 发现页按钮当前所处的指示器形态。
  HomeIndicatorMode get discoverIndicator => _discoverIndicator;

  /// 最近一次刷新推荐博文得到的新条目数量（用于发现页的 [HomeIndicatorMode.count]）。
  int get discoverRefreshedCount => _discoverRefreshedCount;

  /// 单击已选中「发现」格的累加计数。
  int get discoverTopRequests => _discoverTopRequests;

  /// 双击底栏「发现」的累加计数。
  int get discoverRefreshRequests => _discoverRefreshRequests;

  void requestDiscoverTop() {
    _discoverTopRequests++;
    notifyListeners();
  }

  void requestDiscoverRefresh() {
    _discoverRefreshRequests++;
    notifyListeners();
  }

  /// 滚动发现页时切换「发现」按钮是否显示为「刷新按钮」。
  void setDiscoverRefreshPrompt(bool show) {
    if (_discoverIndicator == HomeIndicatorMode.refreshing ||
        _discoverIndicator == HomeIndicatorMode.count) {
      return;
    }
    final next = show ? HomeIndicatorMode.refresh : HomeIndicatorMode.home;
    if (_discoverIndicator == next) return;
    _discoverIndicator = next;
    notifyListeners();
  }

  /// 开始刷新发现页：立刻进入旋转刷新态。
  void beginDiscoverRefresh() {
    _discoverIndicatorResetTimer?.cancel();
    _discoverIndicatorResetTimer = null;
    if (_discoverIndicator == HomeIndicatorMode.refreshing) return;
    _discoverIndicator = HomeIndicatorMode.refreshing;
    notifyListeners();
  }

  /// 发现页刷新完成：切为数量指示器，并在 [countDisplayDuration] 后恢复为「发现」。
  void completeDiscoverRefresh(int count) {
    _discoverIndicatorResetTimer?.cancel();
    _discoverRefreshedCount = count < 0 ? 0 : count;
    _discoverIndicator = HomeIndicatorMode.count;
    notifyListeners();
    _discoverIndicatorResetTimer = Timer(countDisplayDuration, () {
      _discoverIndicatorResetTimer = null;
      if (_discoverIndicator == HomeIndicatorMode.count) {
        _discoverIndicator = HomeIndicatorMode.home;
        notifyListeners();
      }
    });
  }

  /// 发现页刷新中断或失败时退出旋转刷新态。
  void cancelDiscoverRefresh({bool restoreRefresh = false}) {
    _discoverIndicatorResetTimer?.cancel();
    _discoverIndicatorResetTimer = null;
    final next = restoreRefresh
        ? HomeIndicatorMode.refresh
        : HomeIndicatorMode.home;
    if (_discoverIndicator == next) return;
    _discoverIndicator = next;
    notifyListeners();
  }

  /// 切换发现页栏目 / 账号时重置发现页按钮回默认态。
  void resetDiscoverIndicator() {
    _discoverIndicatorResetTimer?.cancel();
    _discoverIndicatorResetTimer = null;
    if (_discoverIndicator == HomeIndicatorMode.home &&
        _discoverRefreshedCount == 0) {
      return;
    }
    _discoverIndicator = HomeIndicatorMode.home;
    _discoverRefreshedCount = 0;
    notifyListeners();
  }

  @override
  void dispose() {
    _indicatorResetTimer?.cancel();
    _indicatorResetTimer = null;
    _discoverIndicatorResetTimer?.cancel();
    _discoverIndicatorResetTimer = null;
    super.dispose();
  }
}
