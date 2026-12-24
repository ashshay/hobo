import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'app_dirs.dart';
import 'data/api.dart';
import 'data/app_icon.dart';
import 'data/cache_store.dart';
import 'data/follow_tags.dart';
import 'data/image_disk_cache.dart';
import 'data/repo.dart';
import 'data/settings.dart';
import 'data/store.dart';
import 'platform_support.dart';
import 'ui/predictive_back.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 适度调高内存图片缓存上限，减少多图微博信息流反复滑动时的纹理驱逐与重复解码。
  // iOS 的 jetsam 比 Android 更早介入，iPhone 内存余量小，单独压低到 96 MB。
  PaintingBinding.instance.imageCache
    ..maximumSize = 1500
    ..maximumSizeBytes = (hoboIsIOS ? 96 : 150) << 20;
  final prefs = await SharedPreferences.getInstance();
  // 预测性返回的 ROM 档位：先问原生是不是国产 ROM，再决定排除区与原生档，
  // 之后每次手势的真实结果都会自校准（见 lib/ui/predictive_back.dart）。
  unawaited(PredictiveBackCompat.probe());
  installPredictiveBackProbes();
  final settings = Settings(prefs);
  final dir = await appDataDir();
  final store = await Store.open(dir);
  final followTags = FollowTags(store);
  final repo = Repo(store: store, settings: settings, followTags: followTags);
  final cache = await CacheStore.instance();
  Api.cache = cache;
  await ImageDiskCache.init(cache.directory);
  runApp(
    HoboApp(
      settings: settings,
      repo: repo,
      store: store,
      followTags: followTags,
    ),
  );
  // 冷启动后顺手把网页登录态续一次；纯本地模式则提前领一个访客身份。
  unawaited(repo.refreshSessionIfStale());
  // 桌面图标形状跟设置对齐（换过包、清过数据时两边会不一致；一致时这行什么都不做）。
  unawaited(AppIcon.sync(settings.iconShape));
  if (repo.guest) {
    unawaited(repo.visitorForStartup());
  }
}
