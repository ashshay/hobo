# Hobo 1.19.2

这一版把**平板适配**做完整（侧栏 + 双栏 + 设置里可切形态），并同步了 TiebaFrosted 1.4.2 里几件同源的改动。
**实况图保存仍未通过验收**：能看、能存实况视频，但存出来的图在系统相册里只是一张普通照片——原因与现状写在文末，欢迎带样张反馈。

## 安装

| 文件 | 适用 |
| --- | --- |
| `hobo-1.19.2-arm64.apk` | arm64 手机 / 平板（AOT，推荐） |

- 应用名 **Hobo**，包名 `com.hobo.app`，`versionName=1.19.2`、`versionCode=31`
- minSdk 24（Android 7.0）/ targetSdk 36
- **使用 debug 签名**，仅供测试与自装；正式分发请自行签名
- 可直接覆盖 1.18.x 升级

```powershell
adb install -r hobo-1.19.2-arm64.apk
```

## 重点更新

### 1. 平板适配（侧栏 + 双栏）

- 短边 ≥ 600dp 用**左侧栏**（48dp，可展到 220dp）；宽度 ≥ 720dp 再开**双栏**
- 点列表项 → 详情写进右栏，右栏内下钻（楼中楼 / 用户主页）留在右半边；返回键三段接力：退下钻页 → 清空右栏 → 退出确认
- 列表里被右栏打开的那条描一圈主色边；右栏空态是「点左边任意一条看详情」
- 推入页与网格按内容列限宽；单图/视频上限 720dp；个人页封面、相册、微博网格不再拿整屏宽计算

### 2. 平板模式开关（设置 → 外观）

三态：**跟随屏幕 / 总是平板 / 总是手机**。拨开关当场换骨架，窄屏也能用侧栏、平板也能退回底栏；
双栏仍要求宽度 ≥ 720dp；钉住的只是骨架，弹窗口径不变。

### 3. 评论区

- **融合样式现在也能看到楼中楼回复**（此前只有一条「查看全部 N 条回复」横条）：最多三行回复 + 博主标 + 查看全部，与卡片样式同一块卡；列表没带预览数据时自动补拉首屏回复（每页最多 4 条）
- **行距与留白**可调（70%–160%，5% 取整），等比缩放楼间距与楼内留白，设置里有实时预览
- 「赞 / 回复」用固定计数位，赞数位数不同也不再逐楼错开

### 4. 内置浏览器外链协议

`bdnetdisk://`、`intent://`、`mailto:`、`tel:` 等非 http 协议现在会拦下交给系统拉起对应 App，不再变成 `net::ERR_UNKNOWN_URL_SCHEME` 白页；`file:`/`content:`/`chrome:` 等本地协议拒绝；`intent://` 带 `browser_fallback_url` 时会回落网页。

### 5. 其它

- 修复冷启动偶发红屏（`ThemeCrossFade` 在首次布局前抓 0×0 截图抛 `Invalid image dimensions`）
- 内置浏览器只把 http(s) 记为当前地址，「复制链接 / 用浏览器打开」不再指向打不开的 scheme

## 已知问题

### 实况图保存后相册不认（Android / 尤其 OPPO ColorOS）

**现状**：实况图能在应用内正常播放；「保存实况视频」正常；**「保存实况图」存出的文件在系统相册里只是一张静态照片**，没有「动态照片 / 实况」标记，也不会动。

**已经做过的尝试**（都按公开规范与真机样本对齐，仍未通过）：

| 层 | 已实现 |
| --- | --- |
| 结构 | JPEG → APP0 → XMP APP1 → … → EOI，尾部紧贴 MP4；`MicroVideoOffset` 与文件尾距离一致 |
| MP4 | 只保留一条视频轨（微博源视频偶发 5 条轨）、`moov` 提到 `mdat` 之前（faststart）、重写 `stco`/`co64` |
| XMP | Google `GCamera:Camera` + `Container:Version` + 双项目录；小米 `MicroVideo*`；OPPO `OpCamera:*`（Owner=oplus / OLivePhotoVersion=2 / VideoLength / MotionPhotoEnable）|
| OPPO 私有 | `MPF` APP2 段、`moov` 内 `lpex` box（`LivePhotoExtension` + `OppoMotionVideoExt` JSON，插入后修偏移）、文件尾 `uuid` trailer（`cameralbum!` + 43 字节 tail）|
| 媒体库 | 写入 `DATE_TAKEN` / `DATE_MODIFIED` |

**判断**：很可能是该 ROM 还要求厂商私有字段（例如 EXIF `UserComment=Oplus_8388608`、`lpex` 的 `videoOrientation`/`coverFramePts` 具体取值）与本机相机写出的字节级一致。这些需要**该机型上拍出的原生动态照片**做对照，目前手上没有样本。

**你需要的话可以这样帮**：在该手机上拍一张原生动态照片，用文件管理器把 `DCIM/Camera/` 里的 `IMG_*.jpg` 拷到电脑（**不要走微信/QQ 直接发图，会被剥掉隐藏段**），或用 `adb pull` 取原文件。拿到样张后可以逐字节对齐。

在此之前请用「保存实况视频」保存动态部分。

## 测试情况

- `flutter analyze --no-fatal-infos`：16 条既有 info / 0 error / 0 warning
- `flutter test`：**271 通过**
- 雷电模拟器（Android 14）：平板档（1097×617dp）侧栏 + 双栏、手机形态不变量、形态开关、评论区两种样式、外链协议逐项走查
- release 包在模拟器（x86_64）上安装、启动、进设置抽查

## 升级说明

- 直接覆盖安装即可（versionCode 31 > 30）
- 若之前装过 1.19.0/1.19.1/1.19.2 build 26~30，同样可覆盖
