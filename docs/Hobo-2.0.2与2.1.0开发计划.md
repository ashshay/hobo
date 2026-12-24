# Hobo 2.0.2 与 2.1.0 开发计划

> 定稿日期：2026-12-24  
> 当前基线：`2.0.1+43`（工作区含未提交的全弹层预测性返回改动；`test/version_code_test.dart` 当前 `highestShippedBuildNumber = 41`）  
> 目标版本：`2.0.2+44`（24 项，含收口与文档更新） / `2.1.0` 与长期计划（5 项）  
> 说明：本文档基于 2026-12-24 逐项确认结果整理，当前仅落盘计划，确认后按批次开工。

---

## 1. 版本范围总览

| 版本 | 主题 | 项数 |
| --- | --- | --- |
| **2.0.2+44** | 收口预测性返回 + 微博核心能力补齐 + 播放器/看图/分享增强 + 本地备份与系统集成 | **24 项** |
| **2.1.0 / 长期** | 超话与分组管理写操作 + iOS 播放器/下载流式对齐 + 桌面端扩展 | **5 项** |
| **暂不做** | 经确认本轮明确排除的功能（见 §4） | 7 项 |

---

## 2. Hobo 2.0.2（24 项，分 6 批推进）

### Batch 0：预测性返回收口与基线稳定（1 项）

| # | 功能 | 范围与要点 |
| --- | --- | --- |
| 1 | 收口当前工作区未提交的预测性返回改动 | 审查 `packages/prism_ui/lib/{predictive_back.dart,predictive_back_edge.dart,sheet.dart}` 与 `TiebaFrosted` 的差异（**注意：当前 Hobo 侧多出 `!isActive` 守卫、竖滑让位、`didUpdateWidget/dispose` 清理、独立 `_handleCancel` 与 `sheet.dart` 的 `predictiveInProgress` 线性分支，切勿盲目用 TiebaFrosted 反向覆盖**）；决定是否回传修复到 `TiebaFrosted` 并跑通 `predictive_back*_test.dart` 后提交基线。 |

**验收**：`flutter analyze --no-pub --no-fatal-infos` 0 error/warning；`test/predictive_back*.dart` 全绿；单独 commit 固定基线。

---

### Batch 1：浏览、搜索、栏目与屏蔽增强（5 项）

| # | 功能 | 主要落点 | 要点 |
| --- | --- | --- | --- |
| 2 | 搜索结果排序（综合 / 实时 / 最热） | `lib/ui/pages/search_page.dart`（复用 `lib/data/repo.dart` 既有 `SearchSort`） | 在搜索结果页「综合」Tab 内增加 `综合 / 最新 / 最热` 切换控件（胶囊/Chip），切换时重置游标并丢弃旧请求；保留话题频道已有逻辑。 |
| 3 | 首页栏目自定义拖动排序 + 补齐「仅原创」栏目 | `lib/data/settings.dart`、`lib/ui/pages/settings_page.dart`、`lib/ui/pages/feed_page.dart` | 扩展栏目顺序持久化键（兼容既有 `feed_tabs_visible`）；设置页提供拖动排序与显隐勾选；为预留的 `FeedTabItem.original` 补齐取数与过滤实现（关注流/分组流服务端或客户端过滤语义明确标注）。 |
| 4 | 信息流下拉刷新保留旧内容 + 新旧分割线 | `lib/ui/widgets/feed_list.dart` | 参考 TiebaFrosted 1.5.1：刷新拿到新首屏后，若存在重叠 id 或新增条目，插入「以下是上次看到的内容」分割条；支持「点分割线回顶/清除」或保持旧内容不闪烁清空。 |
| 5 | 屏蔽规则增强 | `lib/data/block_rules.dart`、`lib/data/settings.dart`、`lib/ui/pages/settings_block_page.dart` | 新增：屏蔽转发微博开关、屏蔽推广/购物外链（如商品/带货 `sinaurl`/卡片域名）开关、规则命中次数统计（本机持久化，支持清零与展示）、规则单独导出（JSON 字符串/分享/复制）。白名单保持最高优先级。 |
| 6 | 移动网络省流 / 无图模式 | `lib/data/settings.dart`、`lib/data/image_disk_cache.dart`、`lib/ui/widgets/remote_image.dart`、原生网络类型查询（Android `ConnectivityManager` / iOS 判定） | 新增设置项（关闭 / 蜂窝网络省流 / 始终省流）：蜂窝下可选择不自动加载 GIF/动图或仅加载低清缩略图，点按占位手动加载原图。 |

**验收**：新增对应单测与 widget 测试（栏目顺序迁移、刷新分割线、屏蔽转发/推广/统计/导出、搜索排序传参、省流策略纯函数）。

---

### Batch 2：微博核心内容、详情页与评论互动（7 项）

| # | 功能 | 主要落点 | 要点 |
| --- | --- | --- | --- |
| 7 | 评论区默认排序设置 | `lib/data/settings.dart`、`lib/ui/pages/settings_page.dart`、`lib/ui/pages/detail_page.dart` | 新增 `default_comment_sort`（按热度 / 按时间），进详情页按设置初始化 `_sort`，页内仍可临时切换。 |
| 8 | 评论区删除自己的评论 | `lib/data/repo.dart`、`lib/ui/routes.dart`、`lib/ui/pages/detail_page.dart`、`lib/ui/pages/replies_page.dart` | 新增 `Repo.deleteComment(cid)`（对接 `m.weibo.cn/comments/destroy`）；长按自己发出的评论时显示「删除评论」并二次确认，成功后本地移除并更新评论计数。 |
| 9 | 微博详情页「转发列表」&「赞列表」 | `lib/data/repo.dart`、`lib/data/models.dart`、`lib/ui/pages/detail_page.dart` | 对接转发列表与点赞列表接口（兼容 `m.weibo.cn` 与桌面 `weibo.com/ajax` 回退）；详情页评论区头部升级为 `评论 / 转发 / 赞` 切换（复用 `HoboCapsule` / `FilterChip`），各自保留分页状态与加载态。 |
| 10 | 头条文章卡片与原生无广告阅读页 | `lib/data/models.dart`、`lib/data/repo.dart`、`lib/ui/widgets/status_card.dart`、`lib/ui/pages/article_page.dart`（新） | 解析 `page_info` 中 `article` / `ttarticle` 卡片；实现原生阅读页（标题、封面、作者、正文排版与图文混排），自动适配深色/AMOLED 纯黑及字号字重调节；解析失败或需验证时优雅回退内置网页。 |
| 11 | 外链网页摘要卡 + 地理位置 POI + 主页置顶标识 | `lib/data/models.dart`、`lib/ui/widgets/status_card.dart` | 解析 `page_info` 的 `webpage` 摘要卡（标题/来源/缩略图，点击走 `handleLink`）；解析并展示微博地理位置 POI 标签；解析 `mblogtype == 1` / `isTop == 1` 并在个人主页微博卡片右上角展示「置顶」徽标。 |
| 12 | 半屏回复面板支持「带图评论」 | `lib/data/repo.dart`、`lib/ui/widgets/reply_sheet.dart` | `Repo.comment` / `Repo.replyComment` 接通 `pic_id` 上传（复用 `uploadImage` 与 `image_picker`）；半屏面板增加选图、缩略图预览与移除按钮，草稿箱保留兼容（若仅带图未填字也允许提交）。 |
| 13 | 个人主页「搜 TA 的微博」 | `lib/data/repo.dart`、`lib/ui/pages/profile_page.dart` | 主页顶栏/微博栏补充搜索入口，按 `uid + keyword` 调用用户微博搜索接口（`weibo.com/ajax/statuses/searchProfile` 或 `m.weibo.cn` 对应容器）并支持分页。 |

**验收**：模型解析夹具单测（头条文章、`webpage`、POI、置顶、转发/赞列表）、删评论与默认排序测试；涉及微博写接口（删评论、带图评论）若未真机实测则按项目惯例在发版说明如实标注并做好错误透传。

---

### Batch 3：视频播放器、看图与系统分享（6 项）

| # | 功能 | 主要落点 | 要点 |
| --- | --- | --- | --- |
| 14 | 视频播放器：画面横滑快进 / 快退 | `lib/ui/pages/video_page.dart` | 画面区域横向拖动调节进度（避开进度条本身与边缘返回区冲突，注意与 `DragBackRouteMixin` / 兜底边缘返回的竞技场优先级）；拖动时浮出目标时间与 `±Xs` HUD 预览，松手执行 `seekTo`。 |
| 15 | 视频播放器：双击播放 / 暂停 | `lib/ui/pages/video_page.dart` | 按确认范围**仅做双击播放 / 暂停**（不做左右分区双击快进快退）；与单击显隐控件做合理防抖（避免单击迟滞过多或双击误触）。 |
| 16 | 视频播放器：全屏锁屏防误触 + 单视频循环开关 | `lib/ui/pages/video_page.dart` | 全屏时左侧提供「锁定」图标，锁定后屏蔽播放/进度/手势并仅保留短暂唤醒解锁按钮；控制栏/更多菜单提供「单视频循环」开关（`setLooping`，多视频连播时优先单视频循环）。 |
| 17 | 视频播放器：Android 画中画（PiP）悬浮播放 | `android/.../MainActivity.kt`、`android/.../AndroidManifest.xml`、`lib/data/video_device_control.dart`、`lib/ui/pages/video_page.dart` | `MainActivity` 增加 `supportsPictureInPicture="true"` 与 `hobo/player` 的 `enterPiP(width, height)` 方法；播放页提供 PiP 按钮，进入 PiP 时自动隐藏控制浮层并响应 `onPictureInPictureModeChanged`；非 Android 或系统不支持时隐藏入口。 |
| 18 | 系统直接分享（Share Sheet） | `android/.../MainActivity.kt`、`android/.../res/xml/file_paths.xml`、`ios/Runner/HoboShare.swift`（新）、`lib/data/system_share.dart`（新）、`lib/ui/pages/image_viewer_page.dart`、`lib/ui/pages/long_image_page.dart`、`lib/ui/routes.dart` | 通过原生通道复用已有 `FileProvider`（Android `ACTION_SEND`）与 `UIActivityViewController`（iOS），支持直接分享文本/链接以及本地临时图片/长图 PNG，无需引入重型第三方插件、无需先存相册。 |
| 19 | 看图页：原图大小与下载进度显示 | `lib/data/image_disk_cache.dart`、`lib/ui/pages/image_viewer_page.dart` | 在下载原图/加载原图字节时回调 `received / total`，底栏或顶部展示百分比与文件大小（如 `3.2 MB · 68%`）；不做 90° 手动旋转。 |

**验收**：横滑位移→目标时间纯函数单测、锁屏/循环/双击状态测试、原图进度格式化测试；Android 模拟器验证播放器手势与分享弹窗拉起。

---

### Batch 4：本地备份与系统集成（4 项）

| # | 功能 | 主要落点 | 要点 |
| --- | --- | --- | --- |
| 20 | 设置与本地数据备份 / 恢复（本地 JSON） | `lib/data/backup.dart`（新）、`lib/ui/pages/settings_page.dart`、`lib/data/store.dart`、`lib/data/settings.dart`、`lib/data/block_rules.dart`、`lib/data/follow_tags.dart` | 导出/导入带 `schemaVersion` 的 JSON（**默认不含 Cookie/会话**）：外观与偏好设置、自定义调色盘、5 分类字体调校、屏蔽与白名单规则、本地用户备注、本地特别/悄悄关注标记、本地收藏与草稿元数据；导入支持「校验预览 + 合并/覆盖」选择，损坏或高版本文件拒绝覆盖。不含 WebDAV。 |
| 21 | 微博深链接管（Android `ACTION_VIEW`） | `android/.../AndroidManifest.xml`、`android/.../MainActivity.kt`、`lib/ui/shell.dart`、`lib/ui/routes.dart` | 注册 `weibo.com`、`m.weibo.cn`、`weibo.cn` 的 `ACTION_VIEW`（支持冷启动 `getInitialLink` 与 `onNewIntent` 热启动），统一交由既有 `handleLink()` 分发进详情、主页、超话或话题页（含未登录态与未知路径回退内置网页）。 |
| 22 | 回前台剪贴板微博链接识别 | `lib/data/settings.dart`、`lib/ui/pages/settings_page.dart`、`lib/ui/shell.dart` | 新增开关（默认可开启或明确提示，设置页随时关）；`resumed` 时异步读取剪贴板，仅匹配微博站内链接且对同一条链接去重避免重复打扰，在顶栏弹 `BannerHost` 轻提示「检测到微博链接，点击打开」。 |
| 23 | Android 桌面长按快捷方式 | `android/.../res/xml/shortcuts.xml`（新）、`android/.../AndroidManifest.xml`、`android/.../MainActivity.kt`、`lib/ui/shell.dart` | 配置 3 个静态快捷方式：**发微博**、**热搜榜**、**搜索**；经与深链同一个启动动作通道路由到对应页面（需注意 `AndroidManifest.xml` 的桌面入口挂在 `.IconRounded` 和 `.IconCircle` 两个 `activity-alias` 上，两处都要声明 `android.app.shortcuts` metadata！）。 |

**验收**：备份 JSON 序列化/反序列化/合并/异常回滚单测；剪贴板链接正则与去重单测；深链与快捷方式 `adb shell am start` 实测（覆盖圆角/圆形双图标 alias）。

---

### Batch 5：文档、站点与发版收口（1 项）

| # | 功能 | 主要落点 | 要点 |
| --- | --- | --- | --- |
| 24 | 同步更新 README 与 GitHub Pages 站点 + 版本号收口 | `README.md`、`docs/index.html`、`docs/release-notes-v2.0.2.md`、`pubspec.yaml`、`lib/data/update.dart`、`test/version_code_test.dart` | 版本号升至 `2.0.2+44`，把 `README.md`（当前停留在 `v1.21.0`）和 `docs/index.html`（当前停留在 `v1.20.0`）同步到 2.0.2（补齐 MD Glass 2.0 与本版重点更新），并补写 release notes；发版后同步更新 `highestShippedBuildNumber`。 |

---

## 3. Hobo 2.1.0 与长期计划（5 项）

| # | 功能 | 版本归属 | 切入点与说明 |
| --- | --- | --- | --- |
| 1 | 超话内发帖 + 关注 / 取关超话 | 2.1.0 | `lib/data/repo.dart`、`lib/ui/pages/super_topic_page.dart`、`lib/ui/pages/compose_page.dart`：携带超话 `containerid` / 话题标签发帖，以及超话头部关注/取关接口与状态同步。 |
| 2 | 关注分组管理 + 自己微博修改可见范围与置顶 | 2.1.0 | `lib/data/repo.dart`、`lib/ui/pages/settings_page.dart` / 分组管理页、`lib/ui/routes.dart`：分组新建/重命名/删除（刷新 `followGroups` 缓存）；本人微博「更多」菜单新增修改可见范围与置顶/取消置顶。 |
| 3 | iOS 端补齐 `HoboPlayer.swift` | 2.1.0 | 对齐 Android `hobo/player` 与 TiebaFrosted 2.0.1 的 `TiebaScreenAwake.swift`：补齐播放期 `UIApplication.shared.isIdleTimerDisabled` 常亮及 `UIScreen.main.brightness` 亮度调节。 |
| 4 | iOS 端大视频保存改用 `URLSessionDownloadTask` 流式落盘 | 2.1.0 | `ios/Runner/HoboNativeHttp.swift`、`lib/data/api.dart`：替换大文件整包进内存的 `dataTask` 路径，降低保存长视频/高清视频时的 jetsam OOM 风险（见 `docs/iOS适配说明.md` §7）。 |
| 5 | 桌面端扩展（Windows 适配 + 键盘快捷键） | 长期计划 | 复用现有平板侧栏与双栏骨架，补充 Windows 工程/窗口配置及常用快捷键（`Ctrl+1..4`、`Ctrl+R`、`J/K`、`Space`、`Esc`）。 |

---

## 4. 明确暂不做（本轮排除备查）

1. 底栏/侧栏「消息」未读红点 + `@我` 并入通知中心
2. 评论区「只看博主」筛选
3. 看图页图片 90° 手动旋转
4. 看图页长按识别图中二维码
5. WebDAV 云备份
6. 外部应用分享图文到 Hobo 发博（`ACTION_SEND` / `ACTION_SEND_MULTIPLE`）
7. Android 后台系统通知（含超话一键全签进度条）与隐私应用锁 / 多任务模糊遮罩

---

## 5. 关键风险与验证约定

1. **双图标 alias 快捷方式坑**：Hobo 桌面入口在 `.IconRounded` 和 `.IconCircle` 上而非 `.MainActivity`，配置 `shortcuts.xml` 时必须两处同步挂载并实测切图标后快捷方式仍可用。
2. **播放器手势冲突**：画面横滑快进退需明确让位给边缘返回区与底部 `VideoSeekBar`，避免与预测性返回或进度条打架。
3. **`prism_ui` 同步保护**：Batch 0 收口时先审 diff 再同步，避免用旧版本覆盖 Hobo 工作区已补上的预测性返回修复。
4. **微博接口兼容性**：删评论、带图评论、头条文章正文、搜 TA 的微博、转发/赞列表等均需兼容 `m.weibo.cn` 与 `weibo.com/ajax` 返回结构及 `-100`/风控错误，未在真实账号实测的写接口必须在 release notes 如实标注。
5. **每次批次收尾必跑验证**：
   - `flutter analyze --no-pub --no-fatal-infos`（0 error / 0 warning）
   - `flutter test --no-pub`（重点包含 `tablet_layout_test.dart`、`version_code_test.dart` 与本批新增测试；既有 `comment_pics_render_test.dart` 若缺本机 fixture 单独注明）
   - 涉及设备侧行为时在雷电模拟器（严禁改 `wm size` / `wm density`）实测并通过后收尾检查无 override。
