import 'package:prism_ui/icons/icons.dart';

/// 应用自己的图标。prism_ui 只带通用 glyph，这里补上底栏、操作栏与设置页用得到的那些。
/// 路径取自 Material Icons（Apache-2.0），24 栅格、实心绘制，视觉上与 prism 的线条图标同一套网格。
abstract final class HoboGlyphs {
  static const home = Glyph([
    GlyphPath('M10 20v-6h4v6h5v-8h3L12 3 2 12h3v8z'),
  ]);

  static const explore = Glyph([
    GlyphPath(
      'M12 2C6.48 2 2 6.48 2 12s4.48 10 10 10 10-4.48 10-10S17.52 2 12 2zm2.19 12.19L6 18l3.81-8.19L18 6l-3.81 8.19z',
    ),
    GlyphCircle(12, 12, 1.1, role: GlyphRole.detail, solid: true),
  ]);

  static const messages = Glyph([
    GlyphPath(
      'M20 2H4c-1.1 0-2 .9-2 2v18l4-4h14c1.1 0 2-.9 2-2V4c0-1.1-.9-2-2-2z',
    ),
  ]);

  static const person = Glyph([
    GlyphPath(
      'M12 12c2.21 0 4-1.79 4-4s-1.79-4-4-4-4 1.79-4 4 1.79 4 4 4zm0 2c-2.67 0-8 1.34-8 4v2h16v-2c0-2.66-5.33-4-8-4z',
    ),
  ]);

  static const add = Glyph([
    GlyphPath('M19 13h-6v6h-2v-6H5v-2h6V5h2v6h6v2z'),
  ]);

  static const like = Glyph([
    GlyphPath(
      'M12 21.35l-1.45-1.32C5.4 15.36 2 12.28 2 8.5 2 5.42 4.42 3 7.5 3c1.74 0 3.41.81 4.5 2.09C13.09 3.81 14.76 3 16.5 3 19.58 3 22 5.42 22 8.5c0 3.78-3.4 6.86-8.55 11.54L12 21.35z',
    ),
  ]);

  static const likeOutline = Glyph([
    GlyphPath(
      'M16.5 3c-1.74 0-3.41.81-4.5 2.09C10.91 3.81 9.24 3 7.5 3 4.42 3 2 5.42 2 8.5c0 3.78 3.4 6.86 8.55 11.54L12 21.35l1.45-1.32C18.6 15.36 22 12.28 22 8.5 22 5.42 19.58 3 16.5 3z',
      role: GlyphRole.line,
    ),
  ]);

  static const comment = Glyph([
    GlyphPath(
      'M21.99 4c0-1.1-.89-2-1.99-2H4c-1.1 0-2 .9-2 2v12c0 1.1.9 2 2 2h14l4 4-.01-18z',
    ),
  ]);

  static const repost = Glyph([
    GlyphPath(
      'M7 7h10v3l4-4-4-4v3H5v6h2V7zm10 10H7v-3l-4 4 4 4v-3h12v-6h-2v4z',
    ),
  ]);

  static const bookmark = Glyph([
    GlyphPath(
      'M17 3H7c-1.1 0-1.99.9-1.99 2L5 21l7-3 7 3V5c0-1.1-.9-2-2-2z',
    ),
  ]);

  static const bookmarkOutline = Glyph([
    GlyphPath(
      'M17 3H7c-1.1 0-1.99.9-1.99 2L5 21l7-3 7 3V5c0-1.1-.9-2-2-2zm0 15l-5-2.18L7 18V5h10v13z',
      role: GlyphRole.line,
    ),
  ]);

  static const more = Glyph([
    GlyphCircle(6, 12, 1.8, solid: true),
    GlyphCircle(12, 12, 1.8, solid: true),
    GlyphCircle(18, 12, 1.8, solid: true),
  ]);

  static const play = Glyph([
    GlyphPath('M8 5v14l11-7z'),
  ]);

  static const pause = Glyph([
    GlyphPath('M6 19h4V5H6v14zm8-14v14h4V5h-4z'),
  ]);

  static const image = Glyph([
    GlyphPath(
      'M21 19V5c0-1.1-.9-2-2-2H5c-1.1 0-2 .9-2 2v14c0 1.1.9 2 2 2h14c1.1 0 2-.9 2-2zM8.5 13.5l2.5 3.01L14.5 12l4.5 6H5l3.5-4.5z',
    ),
  ]);

  static const tune = Glyph([
    GlyphPath(
      'M3 17v2h6v-2H3zM3 5v2h10V5H3zm10 16v-2h8v-2h-8v-2h-2v6h2zM7 9v2H3v2h4v2h2V9H7zm14 4v-2H11v2h10zm-6-4h2V7h4V5h-4V3h-2v6z',
    ),
  ]);

  /// 扳手：Material 的 build 轮廓，线性描边后和其它顶栏图标一致。
  static const wrench = Glyph([
    GlyphPath(
      'M22.7 19l-9.1-9.1c.9-2.3.4-5-1.5-6.9-2-2-5-2.4-7.4-1.3L9 6 6 9 1.6 4.7C.4 7.1.9 10.1 2.9 12.1c1.9 1.9 4.6 2.4 6.9 1.5l9.1 9.1c.4.4 1 .4 1.4 0l2.3-2.3c.5-.4.5-1.1.1-1.4z',
    ),
  ]);

  static const edit = Glyph([
    GlyphPath(
      'M3 17.25V21h3.75L17.81 9.94l-3.75-3.75L3 17.25zM20.71 7.04a1 1 0 0 0 0-1.41l-2.34-2.34a1 1 0 0 0-1.41 0l-1.83 1.83 3.75 3.75 1.83-1.83z',
    ),
  ]);

  static const delete = Glyph([
    GlyphPath(
      'M6 19c0 1.1.9 2 2 2h8c1.1 0 2-.9 2-2V7H6v12zM19 4h-3.5l-1-1h-5l-1 1H5v2h14V4z',
    ),
  ]);

  static const location = Glyph([
    GlyphPath(
      'M12 2C8.13 2 5 5.13 5 9c0 5.25 7 13 7 13s7-7.75 7-13c0-3.87-3.13-7-7-7zm0 9.5a2.5 2.5 0 0 1 0-5 2.5 2.5 0 0 1 0 5z',
    ),
  ]);

  static const clock = Glyph([
    GlyphCircle(12, 12, 9, role: GlyphRole.line),
    GlyphPath('M11.5 7H13v6l4.2 2.5-0.8 1.3-4.9-3z'),
  ]);

  static const logout = Glyph([
    GlyphPath(
      'M17 7l-1.41 1.41L18.17 11H8v2h10.17l-2.58 2.58L17 17l5-5zM4 5h8V3H4c-1.1 0-2 .9-2 2v14c0 1.1.9 2 2 2h8v-2H4V5z',
    ),
  ]);

  static const refresh = Glyph([
    GlyphPath(
      'M17.65 6.35A7.958 7.958 0 0 0 12 4c-4.42 0-7.99 3.58-7.99 8s3.57 8 7.99 8c3.73 0 6.84-2.55 7.73-6h-2.08A5.99 5.99 0 0 1 12 18c-3.31 0-6-2.69-6-6s2.69-6 6-6c1.66 0 3.14.69 4.22 1.78L13 11h7V4l-2.35 2.35z',
    ),
  ]);

  static const send = Glyph([
    GlyphPath('M2.01 21L23 12 2.01 3 2 10l15 2-15 2z'),
  ]);

  static const vote = Glyph([
    GlyphPath(
      'M19 3h-1V1h-2v2H8V1H6v2H5c-1.11 0-1.99.9-1.99 2L3 19c0 1.1.89 2 2 2h14c1.1 0 2-.9 2-2V5c0-1.1-.9-2-2-2zm-1 16H6V8h12v11z',
    ),
  ]);

  static const trending = Glyph([
    GlyphPath('M16 6l2.29 2.29-4.88 4.88-4-4L2 16.59 3.41 18l6-6 4 4 6.3-6.29L22 12V6z'),
  ]);

  static const topic = Glyph([
    GlyphPath('M16 6l2.29 2.29-4.88 4.88-4-4L2 16.59 3.41 18l6-6 4 4 6.3-6.29L22 12V6h-6z'),
  ]);

  static const tag = Glyph([
    GlyphPath(
      'M17.63 5.84C17.27 5.33 16.67 5 16 5L5 5.01C3.9 5.01 3 5.9 3 7v10c0 1.1.9 1.99 2 1.99L16 19c.67 0 1.27-.33 1.63-.84L22 12l-4.37-6.16z',
    ),
  ]);

  static const people = Glyph([
    GlyphPath(
      'M16 11c1.66 0 2.99-1.34 2.99-3S17.66 5 16 5c-1.66 0-3 1.34-3 3s1.34 3 3 3zm-8 0c1.66 0 2.99-1.34 2.99-3S9.66 5 8 5C6.34 5 5 6.34 5 8s1.34 3 3 3zm0 2c-2.33 0-7 1.17-7 3.5V19h14v-2.5c0-2.33-4.67-3.5-7-3.5zm8 0c-.29 0-.62.02-.97.05 1.16.84 1.97 1.97 1.97 3.45V19h6v-2.5c0-2.33-4.67-3.5-7-3.5z',
    ),
  ]);

  static const star = Glyph([
    GlyphPath(
      'M12 17.27L18.18 21l-1.64-7.03L22 9.24l-7.19-.61L12 2 9.19 8.63 2 9.24l5.46 4.73L5.82 21z',
    ),
  ]);

  static const info = Glyph([
    GlyphCircle(12, 12, 9, role: GlyphRole.line),
    GlyphCircle(12, 7.4, 1.1, solid: true),
    GlyphPath('M11.2 10.4h1.6v6.2h-1.6z'),
  ]);

  static const download = Glyph([
    GlyphPath('M19 9h-4V3H9v6H5l7 7 7-7zM5 18v2h14v-2H5z'),
  ]);

  static const moon = Glyph([
    GlyphPath(
      'M12.34 2.02C6.59 1.82 2 6.42 2 12c0 5.52 4.48 10 10 10 3.71 0 6.93-2.02 8.66-5.02-7.51-.25-12.09-8.43-8.32-14.96z',
    ),
  ]);

  static const textSize = Glyph([
    GlyphPath('M9 4v3h5v12h3V7h5V4H9zm-5 6v3h3v6h3v-6h3v-3H4z'),
  ]);

  static const palette = Glyph([
    GlyphPath(
      'M12 3a9 9 0 0 0 0 18c.83 0 1.5-.67 1.5-1.5 0-.39-.15-.74-.39-1.01-.23-.26-.38-.61-.38-.99 0-.83.67-1.5 1.5-1.5H16a5 5 0 0 0 5-5c0-4.42-4.03-8-9-8zm-5.5 9a1.5 1.5 0 1 1 0-3 1.5 1.5 0 0 1 0 3zm3-4a1.5 1.5 0 1 1 0-3 1.5 1.5 0 0 1 0 3zm5 0a1.5 1.5 0 1 1 0-3 1.5 1.5 0 0 1 0 3zm3 4a1.5 1.5 0 1 1 0-3 1.5 1.5 0 0 1 0 3z',
    ),
  ]);

  static const share = Glyph([
    GlyphPath(
      'M18 16.08c-.76 0-1.44.3-1.96.77L8.91 12.7c.05-.23.09-.46.09-.7s-.04-.47-.09-.7l7.05-4.11c.54.5 1.25.81 2.04.81a3 3 0 1 0-3-3c0 .24.04.47.09.7L8.04 9.81A3 3 0 1 0 6 15c.79 0 1.5-.31 2.04-.81l7.12 4.16c-.05.21-.08.43-.08.65a2.92 2.92 0 1 0 2.92-2.92z',
    ),
  ]);

  static const link = Glyph([
    GlyphPath(
      'M3.9 12c0-1.71 1.39-3.1 3.1-3.1h4V7H7c-2.76 0-5 2.24-5 5s2.24 5 5 5h4v-1.9H7c-1.71 0-3.1-1.39-3.1-3.1zM8 13h8v-2H8v2zm9-6h-4v1.9h4c1.71 0 3.1 1.39 3.1 3.1s-1.39 3.1-3.1 3.1h-4V17h4c2.76 0 5-2.24 5-5s-2.24-5-5-5z',
    ),
  ]);

  /// 「到外部去」：Material 的 open_in_new。内置网页的工具栏用它表示「用浏览器打开」。
  static const openExternal = Glyph([
    GlyphPath(
      'M19 19H5V5h7V3H5c-1.11 0-2 .9-2 2v14c0 1.1.89 2 2 2h14c1.1 0 2-.9 2-2v-7h-2v7zM14 3v2h3.59l-9.83 9.83 1.41 1.41L19 6.41V10h2V3h-7z',
    ),
  ]);

  static const camera = Glyph([
    GlyphPath(
      'M12 15.2a3.2 3.2 0 1 0 0-6.4 3.2 3.2 0 0 0 0 6.4zM9 2L7.17 4H4a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2V6a2 2 0 0 0-2-2h-3.17L15 2H9zm3 15a5 5 0 1 1 0-10 5 5 0 0 1 0 10z',
    ),
  ]);

  static const check = Glyph([
    GlyphPath('M9 16.17L4.83 12l-1.42 1.41L9 19 21 7l-1.41-1.41z'),
  ]);

  static const top = Glyph([
    GlyphPath('M4 12l1.41 1.41L11 7.83V20h2V7.83l5.58 5.59L20 12l-8-8-8 8z'),
  ]);

  static const list = Glyph([
    GlyphPath('M3 13h2v-2H3v2zm0 4h2v-2H3v2zm0-8h2V7H3v2zm4 4h14v-2H7v2zm0 4h14v-2H7v2zM7 7v2h14V7H7z'),
  ]);

  /// 网格视图：和「列表」切换卡片布局。
  static const grid = Glyph([
    GlyphPath(
      'M4 11h5V5H4v6zm0 7h5v-6H4v6zm6 0h5v-6h-5v6zm6 0h5v-6h-5v6zm-6-7h5V5h-5v6zm6-6v6h5V5h-5z',
    ),
  ]);

  /// 设置里的「平板模式」：一块横放的屏幕，左侧留出竖栏的位置。
  static const tablet = Glyph([
    GlyphPath(
      'M21 4H3c-1.1 0-2 .9-2 2v12c0 1.1.9 2 2 2h18c1.1 0 2-.9 2-2V6c0-1.1-.9-2-2-2zm0 14H3V6h18v12z',
    ),
    // 左栏的分隔线，一眼看出「侧栏 + 内容」而不是一台普通显示器。
    GlyphPath('M8 6h1.6v12H8z'),
  ]);

  /// 超话：微博官方双环螺旋钻石轮廓。
  static const superTopic = Glyph([
    GlyphPath(
      'M12 15.1L6.7 9.8L8.3 7.5L15.7 7.5L17.3 9.8L9.8 17.3L2.5 9.8L6.4 4.3L17.6 4.3L21.5 9.8L12 19.7',
      role: GlyphRole.line,
    ),
  ]);

  /// 实况图：外圈点环 + 同心圆环 + 实心中心点。
  static const livePhoto = Glyph([
    GlyphCircle(12, 12, 2.3, solid: true),
    GlyphCircle(12, 12, 5.4, role: GlyphRole.line),
    GlyphCircle(12.0, 2.8, 0.95, solid: true),
    GlyphCircle(16.6, 4.03, 0.95, solid: true),
    GlyphCircle(19.97, 7.4, 0.95, solid: true),
    GlyphCircle(21.2, 12.0, 0.95, solid: true),
    GlyphCircle(19.97, 16.6, 0.95, solid: true),
    GlyphCircle(16.6, 19.97, 0.95, solid: true),
    GlyphCircle(12.0, 21.2, 0.95, solid: true),
    GlyphCircle(7.4, 19.97, 0.95, solid: true),
    GlyphCircle(4.03, 16.6, 0.95, solid: true),
    GlyphCircle(2.8, 12.0, 0.95, solid: true),
    GlyphCircle(4.03, 7.4, 0.95, solid: true),
    GlyphCircle(7.4, 4.03, 0.95, solid: true),
  ]);

  /// 开启声音。
  static const volumeOn = Glyph([
    GlyphPath(
      'M3 9v6h4l5 5V4L7 9H3zm13.5 3c0-1.77-1.02-3.29-2.5-4.03v8.05c1.48-.73 2.5-2.25 2.5-4.02zM14 3.23v2.06c2.89.86 5 3.54 5 6.71s-2.11 5.85-5 6.71v2.06c4.01-.91 7-4.49 7-8.77s-2.99-7.86-7-8.77z',
    ),
  ]);

  /// 静音。
  static const volumeOff = Glyph([
    GlyphPath(
      'M16.5 12c0-1.77-1.02-3.29-2.5-4.03v2.21l2.45 2.45c.03-.2.05-.41.05-.63zm2.5 0c0 .94-.2 1.82-.54 2.64l1.51 1.51C20.63 14.91 21 13.5 21 12c0-4.28-2.99-7.86-7-8.77v2.06c2.89.86 5 3.54 5 6.71zM4.27 3L3 4.27 7.73 9H3v6h4l5 5v-6.73l4.25 4.25c-.67.52-1.42.93-2.25 1.18v2.06c1.38-.31 2.63-.95 3.69-1.81L19.73 21 21 19.73l-9-9L4.27 3zM12 4L9.91 6.09 12 8.18V4z',
    ),
  ]);

  /// 亮度（Material brightness_high）。
  static const brightness = Glyph([
    GlyphPath(
      'M20 8.69V4h-4.69L12 .69 8.69 4H4v4.69L.69 12 4 15.31V20h4.69L12 23.31 15.31 20H20v-4.69L23.31 12 20 8.69zM12 18c-3.31 0-6-2.69-6-6s2.69-6 6-6 6 2.69 6 6-2.69 6-6 6zm0-10c-2.21 0-4 1.79-4 4s1.79 4 4 4 4-1.79 4-4-1.79-4-4-4z',
    ),
  ]);

  /// 快进 / 倍速。
  static const fastForward = Glyph([
    GlyphPath('M4 18l8.5-6L4 6v12zm9-12v12l8.5-6L13 6z'),
  ]);

  /// 进入全屏（四角朝外）。
  static const fullscreen = Glyph([
    GlyphPath(
      'M7 14H5v5h5v-2H7v-3zm-2-4h2V7h3V5H5v5zm12 7h-3v2h5v-5h-2v3zM14 5v2h3v3h2V5h-5z',
    ),
  ]);

  /// 退出全屏（四角朝内）。
  static const fullscreenExit = Glyph([
    GlyphPath(
      'M5 16h3v3h2v-5H5v2zm3-8H5v2h5V5H8v3zm6 11h2v-3h3v-2h-5v5zm2-11V5h-2v5h5V8h-3z',
    ),
  ]);

  /// 屏蔽 / 白名单盾牌。
  static const shield = Glyph([
    GlyphPath(
      'M12 1L3 5v6c0 5.55 3.84 10.74 9 12 5.16-1.26 9-6.45 9-12V5l-9-4zm0 10.99h7c-.53 4.12-3.28 7.79-7 8.94V12H5V6.3l7-3.11v8.8z',
    ),
  ]);

  /// 拉黑禁止圆圈。
  static const block = Glyph([
    GlyphPath(
      'M12 2C6.48 2 2 6.48 2 12s4.48 10 10 10 10-4.48 10-10S17.52 2 12 2zM4 12c0-4.42 3.58-8 8-8 1.85 0 3.55.63 4.9 1.69L5.69 16.9A7.902 7.902 0 0 1 4 12zm8 8c-1.85 0-3.55-.63-4.9-1.69L18.31 7.1A7.902 7.902 0 0 1 20 12c0 4.42-3.58 8-8 8z',
    ),
  ]);

  /// 表情笑脸。
  static const emoji = Glyph([
    GlyphPath(
      'M11.99 2C6.47 2 2 6.48 2 12s4.47 10 9.99 10C17.52 22 22 17.52 22 12S17.52 2 11.99 2zM12 20c-4.42 0-8-3.58-8-8s3.58-8 8-8 8 3.58 8 8-3.58 8-8 8zm3.5-9c.83 0 1.5-.67 1.5-1.5S16.33 8 15.5 8 14 8.67 14 9.5s.67 1.5 1.5 1.5zm-7 0c.83 0 1.5-.67 1.5-1.5S9.33 8 8.5 8 7 8.67 7 9.5 7.67 11 8.5 11zm3.5 6.5c2.33 0 4.31-1.46 5.11-3.5H6.89c.8 2.04 2.78 3.5 5.11 3.5z',
    ),
  ]);

  /// @ 提及。
  static const at = Glyph([
    GlyphPath(
      'M12 2C6.48 2 2 6.48 2 12s4.48 10 10 10h5v-2h-5c-4.34 0-8-3.66-8-8s3.66-8 8-8 8 3.66 8 8v1.43c0 .79-.71 1.57-1.5 1.57s-1.5-.78-1.5-1.57V12c0-2.76-2.24-5-5-5s-5 2.24-5 5 2.24 5 5 5c1.38 0 2.64-.56 3.54-1.47.65.89 1.77 1.47 2.96 1.47 1.97 0 3.5-1.6 3.5-3.57V12c0-5.52-4.48-10-10-10zm0 13c-1.66 0-3-1.34-3-3s1.34-3 3-3 3 1.34 3 3-1.34 3-3 3z',
    ),
  ]);

  /// # 话题。
  static const hash = Glyph([
    GlyphPath(
      'M20 10V8h-4V4h-2v4h-4V4H8v4H4v2h4v4H4v2h4v4h2v-4h4v4h2v-4h4v-2h-4v-4h4zm-6 4h-4v-4h4v4z',
    ),
  ]);

  /// 免打扰铃铛。
  static const bellOff = Glyph([
    GlyphPath(
      'M20 18.69L7.84 6.14 5.27 3.49 4 4.76l2.8 2.8v.01c-.52.99-.8 2.16-.8 3.42v5l-2 2v1h13.73l2 2L21 19.72l-1-1.03zM12 22c1.11 0 2-.89 2-2h-4c0 1.11.89 2 2 2zm6-7.32V11c0-3.08-1.64-5.64-4.5-6.32V4c0-.83-.67-1.5-1.5-1.5s-1.5.67-1.5 1.5v.68c-.15.03-.29.08-.42.12-.1.03-.2.07-.3.11h-.01c-.01 0-.01 0-.02.01-.23.09-.46.2-.68.31 0 0-.01 0-.01.01L18 14.68z',
    ),
  ]);

  /// 左箭头 / 右箭头（已选图片调序）。
  static const arrowLeft = Glyph([
    GlyphPath('M15.41 7.41L14 6l-6 6 6 6 1.41-1.41L10.83 12z'),
  ]);

  static const arrowRight = Glyph([
    GlyphPath('M10 6L8.59 7.41 13.17 12l-4.58 4.59L10 18l6-6z'),
  ]);

  /// 生成长图 / 海报。
  static const longImage = Glyph([
    GlyphPath(
      'M19 3H5c-1.1 0-2 .9-2 2v14c0 1.1.9 2 2 2h14c1.1 0 2-.9 2-2V5c0-1.1-.9-2-2-2zm0 16H5V5h14v14zM7 7h10v2H7V7zm0 4h10v2H7v-2zm0 4h6v2H7v-2z',
    ),
  ]);

  /// 清晰度 HD 标。
  static const hd = Glyph([
    GlyphPath(
      'M19 3H5c-1.11 0-2 .9-2 2v14c0 1.1.89 2 2 2h14c1.1 0 2-.9 2-2V5c0-1.1-.9-2-2-2zm-8 12H9.5v-2h-2v2H6V9h1.5v2.5h2V9H11v6zm2-6h4c.55 0 1 .45 1 1v4c0 .55-.45 1-1 1h-4V9zm1.5 4.5h2v-3h-2v3z',
    ),
  ]);

  /// 锁定屏幕（全屏防误触）。
  static const lock = Glyph([
    GlyphPath(
      'M18 8h-1V6c0-2.76-2.24-5-5-5S7 3.24 7 6v2H6c-1.1 0-2 .9-2 2v10c0 1.1.9 2 2 2h12c1.1 0 2-.9 2-2V10c0-1.1-.9-2-2-2zm-6 9c-1.1 0-2-.9-2-2s.9-2 2-2 2 .9 2 2-.9 2-2 2zm3.1-9H8.9V6c0-1.71 1.39-3.1 3.1-3.1 1.71 0 3.1 1.39 3.1 3.1v2z',
    ),
  ]);

  /// 解锁屏幕。
  static const lockOpen = Glyph([
    GlyphPath(
      'M12 17c1.1 0 2-.9 2-2s-.9-2-2-2-2 .9-2 2 .9 2 2 2zm6-9h-1V6c0-2.76-2.24-5-5-5S7 3.24 7 6h1.9c0-1.71 1.39-3.1 3.1-3.1 1.71 0 3.1 1.39 3.1 3.1v2H6c-1.1 0-2 .9-2 2v10c0 1.1.9 2 2 2h12c1.1 0 2-.9 2-2V10c0-1.1-.9-2-2-2zm0 12H6V10h12v10z',
    ),
  ]);

  /// 单曲 / 单视频循环。
  static const repeat = Glyph([
    GlyphPath(
      'M7 7h10v3l4-4-4-4v3H5v6h2V7zm10 10H7v-3l-4 4 4 4v-3h12v-6h-2v4z',
    ),
  ]);

  /// 画中画（PiP）。
  static const pip = Glyph([
    GlyphPath(
      'M19 11h-8v6h8v-6zm4 8V4.98C23 3.88 22.1 3 21 3H3c-1.1 0-2 .88-2 1.98V19c0 1.1.9 2 2 2h18c1.1 0 2-.9 2-2zm-2 .02H3V4.97h18v14.05z',
    ),
  ]);
}
