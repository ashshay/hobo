package com.hobo.app

import android.Manifest
import android.app.PictureInPictureParams
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ComponentName
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapRegionDecoder
import android.graphics.Rect
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaCodecList
import android.media.MediaMetadataRetriever
import java.io.ByteArrayOutputStream
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.MediaStore
import android.provider.Settings
import android.util.Rational
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.webkit.CookieManager
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.renderer.FlutterRenderer
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.Locale
import kotlin.math.roundToInt

/**
 * 登录 WebView 与 App 共用系统 CookieManager，所以登录态的真源是它：
 * 登录完成后把整表读出来落盘，之后每次新建 WebView 再把本地那份补回去。
 * 对应 Kotlin 版 CookieVault.readDomains / inject / plant。
 *
 * 另外挂三条通道：
 *  - `hobo/media`：把图片 / 视频写进系统相册（MediaStore），Android 10 起不需要权限；
 *  - `hobo/icon`：切换桌面图标形状。两套图标是已经画好形状的位图，分别挂在
 *    `.IconRounded` / `.IconCircle` 两个 activity-alias 上，这里只负责开关它们；
 *  - `hobo/browser`：把网址交给系统浏览器（`Intent.ACTION_VIEW`），给内置网页的
 *    「用浏览器打开」按钮用。
 */
class MainActivity : FlutterActivity() {
    private val channelName = "hobo/cookies"
    private val mediaChannelName = "hobo/media"
    private val iconChannelName = "hobo/icon"
    private val browserChannelName = "hobo/browser"
    private val predictiveBackChannelName = "hobo/predictive_back"
    private val playerChannelName = "hobo/player"
    private val updaterChannelName = "hobo/updater"
    private val networkChannelName = "hobo/network"
    private val shareChannelName = "hobo/share"
    private val launchChannelName = "hobo/launch"
    private var playerChannel: MethodChannel? = null
    private var launchChannel: MethodChannel? = null
    private var pendingLaunchAction: Map<String, String>? = null
    private var initialIntentConsumed = false
    private val storageRequestCode = 0x4d44

    // 麒麟 SoC 的 OMX.hisi AVC 解码器要的输出缓冲比 Flutter 默认 ImageReader 纹理面能给的多
    // （setBufferCount 返回 EINVAL），ExoPlayer 初始化就失败：`MediaCodecVideoRenderer error
    // ... format_supported=YES`（flutter#166481 / #188560）。引擎只对 API <= 29 的 HUAWEI
    // 自动回退，这里在视频控制器初始化期间临时改走 SurfaceTexture，见 Dart 侧
    // VideoDeviceControl.withGlVideoTexture；它一结束就把开关关回去，别波及平台视图。
    private val needsGlTextureForVideo: Boolean by lazy {
        Build.VERSION.SDK_INT > Build.VERSION_CODES.Q && hasHiSiliconAvcDecoder
    }

    private val hasHiSiliconAvcDecoder: Boolean by lazy {
        runCatching {
            MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.any { codec ->
                codec.name.contains("hisi", ignoreCase = true) &&
                    codec.supportedTypes.any { it.equals("video/avc", ignoreCase = true) }
            }
        }.getOrDefault(false)
    }

    // ColorOS / HyperOS / OriginOS 等国产 ROM 默认可能不派发 onBackStarted /
    // onBackProgressed；在未确认原生可用时，仅在「可返回且开启手势」时对左右
    // 边缘 200dp 拇指区启用手势避让，把滑动交给 Flutter 应用内兜底识别器。
    private val predictiveBackEdgeCompat: Boolean by lazy { isDomesticRom() }
    private var predictiveBackEnabled = true
    private var predictiveBackCanPop = false
    // 应用内兜底是否武装：由 Dart 侧按每次手势的真实结果校准，不再是一次
    // 成功就永久撤销。原有 nativeBackProgressDetected 只保留诊断含义。
    private var predictiveBackArmed = true
    private var predictiveBackNativeUsable = false
    private var predictiveBackTouchY = -1f
    private var nativeBackProgressDetected = false
    private var exclusionLayoutListener: View.OnLayoutChangeListener? = null

    /** 形状 → activity-alias 后缀；`.IconRounded` 是 AndroidManifest 里的默认入口。 */
    private val iconAliases = listOf(
        "rounded" to ".IconRounded",
        "circle" to ".IconCircle",
    )

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        requestHighRefreshRate()
    }

    /**
     * 系统只允许单侧申报 200dp 的排除区，不能一次覆盖整屏。手指按下时记下
     * 它的纵向位置，把合法的排除窗口移到那里；下一次从该高度边缘起手，
     * Flutter 的整屏兜底识别器就能接到跟手事件（#33）。
     */
    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        if (ev.actionMasked == MotionEvent.ACTION_DOWN &&
            predictiveBackEdgeCompat &&
            predictiveBackEnabled &&
            predictiveBackCanPop &&
            predictiveBackArmed &&
            !predictiveBackNativeUsable
        ) {
            val height = window?.decorView?.height ?: 0
            if (height > 0) {
                val y = ev.y.coerceIn(0f, height.toFloat())
                if (predictiveBackTouchY < 0f || kotlin.math.abs(y - predictiveBackTouchY) >= 1f) {
                    predictiveBackTouchY = y
                    updatePredictiveBackExclusion()
                }
            }
        }
        return super.dispatchTouchEvent(ev)
    }

    /**
     * ColorOS / HyperOS 等机型的「智能刷新率」模式下，未显式声明帧率的应用常被
     * 系统限制在 90Hz。这里向窗口声明硬件支持的最高刷新率（120Hz 屏即 120f），
     * 同时指定对应的显示模式，让系统按 120Hz 驱动 Flutter 的 vsync；
     * 只取设备实际支持的最高值，60/90Hz 屏不会被强行拉高。
     */
    private fun requestHighRefreshRate() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        val bestMode = display.supportedModes.maxByOrNull { it.refreshRate } ?: return
        val attrs = window.attributes
        var changed = false
        if (attrs.preferredRefreshRate != bestMode.refreshRate) {
            attrs.preferredRefreshRate = bestMode.refreshRate
            changed = true
        }
        if (attrs.preferredDisplayModeId != bestMode.modeId) {
            attrs.preferredDisplayModeId = bestMode.modeId
            changed = true
        }
        if (changed) window.attributes = attrs
    }

    private var pendingSave: (() -> Unit)? = null
    private var pendingSaveFailure: ((String) -> Unit)? = null

    private val cookieUrls = linkedMapOf(
        "https://m.weibo.cn" to ".weibo.cn",
        "https://weibo.com" to ".weibo.com",
        "https://passport.weibo.cn" to "passport.weibo.cn",
        // 长期登录凭证 ALC / ALF 与 SUBP 所在域，漏读会导致无法静默续期。
        "https://passport.weibo.com" to "passport.weibo.com",
        "https://login.sina.com.cn" to "login.sina.com.cn",
        "https://sina.com.cn" to ".sina.com.cn",
    )

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        NotificationsBridge.register(flutterEngine, this, intent)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "read" -> result.success(readCookies())
                        "inject" -> {
                            @Suppress("UNCHECKED_CAST")
                            val cookies = call.argument<Map<String, String>>("cookies").orEmpty()
                            replaceCookies(cookies) { result.success(null) }
                        }
                        "plant" -> {
                            @Suppress("UNCHECKED_CAST")
                            val cookies = call.argument<Map<String, String>>("cookies").orEmpty()
                            plant(cookies)
                            result.success(null)
                        }
                        "clear" -> {
                            clearCookies { result.success(null) }
                        }
                        else -> result.notImplemented()
                    }
                } catch (t: Throwable) {
                    result.error("cookie_failed", t.message, null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, mediaChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveImage" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val name = call.argument<String>("name") ?: defaultName("jpg")
                        if (bytes == null || bytes.isEmpty()) {
                            result.error("save_failed", "图片内容为空", null)
                            return@setMethodCallHandler
                        }
                        saveToGallery(result) { insertImage(bytes, name) }
                    }
                    "saveVideo" -> {
                        val path = call.argument<String>("path").orEmpty()
                        val name = call.argument<String>("name") ?: defaultName("mp4")
                        val mime = call.argument<String>("mime") ?: "video/mp4"
                        if (path.isEmpty()) {
                            result.error("save_failed", "视频路径为空", null)
                            return@setMethodCallHandler
                        }
                        saveToGallery(result) { insertVideo(File(path), name, mime) }
                    }
                    "saveLivePhoto" -> {
                        val imageBytes = call.argument<ByteArray>("imageBytes")
                        val videoPath = call.argument<String>("videoPath").orEmpty()
                        val name = call.argument<String>("name")
                            ?: "MVIMG_${System.currentTimeMillis()}.jpg"
                        if (imageBytes == null || imageBytes.isEmpty()) {
                            result.error("save_failed", "实况静图内容为空", null)
                            return@setMethodCallHandler
                        }
                        if (videoPath.isEmpty()) {
                            result.error("save_failed", "实况视频路径为空", null)
                            return@setMethodCallHandler
                        }
                        saveToGallery(result) {
                            insertLivePhoto(imageBytes, File(videoPath), name)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, iconChannelName)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "currentShape" -> result.success(currentIconShape())
                        "applyShape" -> {
                            val shape = call.argument<String>("shape") ?: "rounded"
                            result.success(applyIconShape(shape))
                        }
                        else -> result.notImplemented()
                    }
                } catch (t: Throwable) {
                    result.error("icon_failed", t.message, null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, browserChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openUrl" -> {
                        val url = call.argument<String>("url").orEmpty()
                        result.success(openInBrowser(url))
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, predictiveBackChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // 启动时告诉 Dart 侧这台机器是不是国产 ROM，以及上次档位。
                    "probe" -> {
                        result.success(
                            mapOf(
                                "domestic" to predictiveBackEdgeCompat,
                                "nativeUsable" to predictiveBackNativeUsable,
                                "sdk" to Build.VERSION.SDK_INT,
                            )
                        )
                    }
                    "setState" -> {
                        predictiveBackEnabled = call.argument<Boolean>("enabled") ?: true
                        predictiveBackCanPop = call.argument<Boolean>("canPop") ?: false
                        predictiveBackArmed = call.argument<Boolean>("armed") ?: true
                        predictiveBackNativeUsable =
                            call.argument<Boolean>("nativeUsable") ?: false
                        updatePredictiveBackExclusion()
                        result.success(null)
                    }
                    "nativeProgressDetected" -> {
                        nativeBackProgressDetected = true
                        updatePredictiveBackExclusion()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        playerChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, playerChannelName).apply {
            setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "setKeepScreenOn" -> {
                            val enabled = call.argument<Boolean>("enabled") ?: false
                            runOnUiThread {
                                if (enabled) {
                                    window?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                                } else {
                                    window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                                }
                            }
                            result.success(null)
                        }
                        "getBrightness" -> result.success(readPlayerBrightness())
                        "setBrightness" -> {
                            val value = (call.argument<Number>("value")?.toDouble() ?: 0.5)
                                .coerceIn(0.01, 1.0)
                                .toFloat()
                            runOnUiThread {
                                window?.let { win ->
                                    val lp = win.attributes
                                    lp.screenBrightness = value
                                    win.attributes = lp
                                }
                            }
                            result.success(value.toDouble())
                        }
                        "resetBrightness" -> {
                            runOnUiThread {
                                window?.let { win ->
                                    val lp = win.attributes
                                    lp.screenBrightness =
                                        WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                                    win.attributes = lp
                                }
                            }
                            result.success(null)
                        }
                        "getVolume" -> result.success(readMediaVolume())
                        "setVolume" -> {
                            val value = (call.argument<Number>("value")?.toDouble() ?: 0.0)
                                .coerceIn(0.0, 1.0)
                            result.success(writeMediaVolume(value))
                        }
                        "supportsPip" -> result.success(supportsPip())
                        "enterPip" -> {
                            val width = call.argument<Number>("width")?.toInt() ?: 16
                            val height = call.argument<Number>("height")?.toInt() ?: 9
                            result.success(enterPipMode(width, height))
                        }
                        "setBackgroundAudio" -> {
                            val enabled = call.argument<Boolean>("enabled") ?: false
                            configureBackgroundAudio(enabled)
                            result.success(null)
                        }
                        "setGlVideoTexture" -> {
                            val enabled = call.argument<Boolean>("enabled") ?: false
                            FlutterRenderer.debugForceSurfaceProducerGlTextures =
                                enabled && needsGlTextureForVideo
                            result.success(null)
                        }
                        "captureFrame" -> {
                            val url = call.argument<String>("url").orEmpty()
                            val positionMs = call.argument<Number>("positionMs")?.toLong() ?: 0L
                            @Suppress("UNCHECKED_CAST")
                            val headers = call.argument<Map<String, String>>("headers").orEmpty()
                            Thread {
                                val bytes = extractVideoFramePng(url, positionMs, headers)
                                runOnUiThread { result.success(bytes) }
                            }.start()
                        }
                        else -> result.notImplemented()
                    }
                } catch (t: Throwable) {
                    result.error("player_failed", t.message, null)
                }
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "hobo/image_tiler")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "probeSize" -> {
                        val path = call.argument<String>("path").orEmpty()
                        result.success(probeImageSize(path))
                    }
                    "decodeRegion" -> {
                        val path = call.argument<String>("path").orEmpty()
                        val left = call.argument<Number>("left")?.toInt() ?: 0
                        val top = call.argument<Number>("top")?.toInt() ?: 0
                        val width = call.argument<Number>("width")?.toInt() ?: 0
                        val height = call.argument<Number>("height")?.toInt() ?: 0
                        val targetWidth = call.argument<Number>("targetWidth")?.toInt() ?: 1080
                        Thread {
                            val bytes = decodeImageRegionPng(path, left, top, width, height, targetWidth)
                            runOnUiThread { result.success(bytes) }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, updaterChannelName)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "getSupportedAbis" -> result.success(Build.SUPPORTED_ABIS.toList())
                        "canRequestPackageInstalls" -> result.success(canRequestPackageInstalls())
                        "openInstallPermissionSettings" ->
                            result.success(openInstallPermissionSettings())
                        "installApk" -> {
                            val path = call.argument<String>("path").orEmpty()
                            result.success(installDownloadedApk(path))
                        }
                        else -> result.notImplemented()
                    }
                } catch (t: Throwable) {
                    result.error("update_install_failed", t.message ?: "调起安装器失败", null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, networkChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isCellular" -> result.success(isCellularNetwork())
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, shareChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "shareText" -> {
                        val text = call.argument<String>("text").orEmpty()
                        val subject = call.argument<String>("subject")
                        result.success(shareText(text, subject))
                    }
                    "shareFile" -> {
                        val path = call.argument<String>("path").orEmpty()
                        val mime = call.argument<String>("mime") ?: "application/octet-stream"
                        val text = call.argument<String>("text")
                        result.success(shareSharedFile(path, mime, text))
                    }
                    else -> result.notImplemented()
                }
            }
        launchChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, launchChannelName).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialAction" -> {
                        val action = pendingLaunchAction
                        pendingLaunchAction = null
                        result.success(action)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        if (!initialIntentConsumed) {
            initialIntentConsumed = true
            pendingLaunchAction = extractLaunchAction(intent)
        }
        installPredictiveBackLayoutListener()
    }

    /**
     * 交由系统打开外部链接。
     *
     * 内置浏览器拦下来的地址都会走这里：`http(s)`（顶栏「用浏览器打开」）、
     * `intent://`（解析成真实 Intent）以及安全的第三方 App 自定义协议
     * （百度网盘 `bdnetdisk://`、`mailto:`、`tel:` 等）。
     *
     * 本地敏感协议（`file:` / `content:` / `chrome:` 等）直接拒绝，不让网页把用户
     * 导去读本地文件。部分国内 App 的自定义协议只声明了 DEFAULT 没声明 BROWSABLE，
     * 带 CATEGORY_BROWSABLE 找不到时降级再试一次。
     */
    private fun openInBrowser(url: String): Boolean {
        val trimmed = url.trim()
        if (trimmed.isBlank()) return false
        val parsed = try {
            Uri.parse(trimmed)
        } catch (e: Exception) {
            return false
        }
        val scheme = parsed.scheme?.lowercase() ?: return false
        if (scheme in setOf("file", "content", "javascript", "data", "blob", "about", "chrome")) {
            return false
        }
        return try {
            if (scheme == "intent") {
                val intent = Intent.parseUri(trimmed, Intent.URI_INTENT_SCHEME).apply {
                    addCategory(Intent.CATEGORY_BROWSABLE)
                    // 网页给的 component / selector 一律不认：只让它按 action+data 找应用。
                    component = null
                    selector = null
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                // 别把这条 scheme 又甩回自己。
                if (intent.`package` == packageName) return false
                startActivity(intent)
                return true
            }
            val intent = Intent(Intent.ACTION_VIEW, parsed).apply {
                addCategory(Intent.CATEGORY_BROWSABLE)
                // 从 Activity 起 Intent 本来不需要 NEW_TASK，但部分 ROM 的 chooser 会把
                // 目标放进新任务；显式加上更稳，也不会把当前 WebView 任务带过去。
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            try {
                startActivity(intent)
                true
            } catch (e: ActivityNotFoundException) {
                if (scheme == "http" || scheme == "https") {
                    false
                } else {
                    // 只声明了 DEFAULT 的应用：去掉 BROWSABLE 再来一次。
                    val fallbackIntent = Intent(Intent.ACTION_VIEW, parsed).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    startActivity(fallbackIntent)
                    true
                }
            }
        } catch (e: ActivityNotFoundException) {
            false
        } catch (e: Throwable) {
            false
        }
    }

    /**
     * 现在生效的形状。两个 alias 在没被改过时都是 COMPONENT_ENABLED_STATE_DEFAULT，
     * 这时按 AndroidManifest 里的默认值算（只有 `.IconRounded` 带 enabled="true"）。
     */
    private fun currentIconShape(): String {
        val pm = packageManager
        fun enabled(suffix: String, manifestDefault: Boolean): Boolean =
            when (pm.getComponentEnabledSetting(ComponentName(this, packageName + suffix))) {
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED -> true
                PackageManager.COMPONENT_ENABLED_STATE_DISABLED -> false
                else -> manifestDefault
            }

        val rounded = enabled(".IconRounded", manifestDefault = true)
        val circle = enabled(".IconCircle", manifestDefault = false)
        return if (circle && !rounded) "circle" else "rounded"
    }

    /**
     * 只留一个 alias 带 MAIN/LAUNCHER，桌面才会只有一枚图标。
     * DONT_KILL_APP：切图标不该把正在用的 App 杀掉（当前任务还挂着被关掉的那个 alias）。
     */
    private fun applyIconShape(shape: String): String {
        val target = if (shape == "circle") "circle" else "rounded"
        val pm = packageManager
        for ((key, suffix) in iconAliases) {
            val component = ComponentName(this, packageName + suffix)
            val wantEnabled = key == target
            val want = if (wantEnabled) {
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED
            } else {
                PackageManager.COMPONENT_ENABLED_STATE_DISABLED
            }
            val current = pm.getComponentEnabledSetting(component)
            if (current == want) continue
            // 首次安装时是 DEFAULT：默认启用的那个不用动，省得无谓地惊动桌面。
            if (current == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT &&
                wantEnabled == (key == "rounded")
            ) {
                continue
            }
            pm.setComponentEnabledSetting(component, want, PackageManager.DONT_KILL_APP)
        }
        return target
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        NotificationsBridge.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != storageRequestCode) return
        val granted = grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        val save = pendingSave
        val failure = pendingSaveFailure
        pendingSave = null
        pendingSaveFailure = null
        if (granted) save?.invoke() else failure?.invoke("没有存储权限，无法保存到相册")
    }

    /** 后台线程写相册，结果回到主线程再交给 Flutter。 */
    private fun saveToGallery(result: MethodChannel.Result, write: () -> String) {
        withStoragePermission(
            onGranted = {
                Thread {
                    try {
                        val uri = write()
                        runOnUiThread { result.success(uri) }
                    } catch (t: Throwable) {
                        runOnUiThread {
                            result.error("save_failed", t.message ?: "保存失败", null)
                        }
                    }
                }.start()
            },
            onDenied = { message -> result.error("save_failed", message, null) },
        )
    }

    private fun withStoragePermission(onGranted: () -> Unit, onDenied: (String) -> Unit) {
        val granted = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q ||
            checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) ==
            PackageManager.PERMISSION_GRANTED
        if (granted) {
            onGranted()
            return
        }
        pendingSave = onGranted
        pendingSaveFailure = onDenied
        requestPermissions(
            arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE),
            storageRequestCode,
        )
    }

    private fun insertImage(bytes: ByteArray, name: String): String {
        val resolver = contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, name)
            put(MediaStore.Images.Media.MIME_TYPE, mimeOf(name))
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(
                    MediaStore.Images.Media.RELATIVE_PATH,
                    Environment.DIRECTORY_PICTURES + "/Hobo",
                )
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
        }
        val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
            ?: error("无法创建相册文件")
        try {
            resolver.openOutputStream(uri)?.use { it.write(bytes) }
                ?: error("无法写入相册文件")
        } catch (t: Throwable) {
            resolver.delete(uri, null, null)
            throw t
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            values.clear()
            values.put(MediaStore.Images.Media.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
        }
        return uri.toString()
    }

    private fun insertLivePhoto(imageBytes: ByteArray, videoFile: File, name: String): String {
        if (!videoFile.isFile || videoFile.length() <= 0L) error("实况视频文件为空")
        val resolver = contentResolver
        val finalName = if (name.lowercase().endsWith(".jpg") || name.lowercase().endsWith(".jpeg")) {
            name
        } else {
            "$name.jpg"
        }
        val now = System.currentTimeMillis()
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, finalName)
            put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
            // 拍摄时间与修改时间一起写：相册按它们分组排序，缺了会掉到最前面或归到"其它"。
            put(MediaStore.Images.Media.DATE_TAKEN, now)
            put(MediaStore.Images.Media.DATE_MODIFIED, now / 1000)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(
                    MediaStore.Images.Media.RELATIVE_PATH,
                    Environment.DIRECTORY_PICTURES + "/Hobo",
                )
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
        }
        val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
            ?: error("无法创建相册文件")
        try {
            resolver.openOutputStream(uri)?.use { out ->
                MotionPhotoPacker.pack(imageBytes, videoFile, cacheDir, out)
            } ?: error("无法写入相册文件")
        } catch (t: Throwable) {
            resolver.delete(uri, null, null)
            throw t
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            values.clear()
            values.put(MediaStore.Images.Media.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
        }
        return uri.toString()
    }

    private fun insertVideo(source: File, name: String, mime: String): String {
        if (!source.isFile || source.length() <= 0L) error("视频文件为空")
        val (readyFile, shouldDelete) = if (name.lowercase().endsWith(".mov") ||
            mime.equals("video/quicktime", ignoreCase = true)
        ) {
            MotionPhotoPacker.ensureMp4(source, cacheDir)
        } else {
            source to false
        }
        val finalName = if (shouldDelete) {
            name.replace(Regex("\\.mov$", RegexOption.IGNORE_CASE), ".mp4")
        } else {
            name
        }
        val finalMime = if (shouldDelete) "video/mp4" else mime
        val resolver = contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Video.Media.DISPLAY_NAME, finalName)
            put(MediaStore.Video.Media.MIME_TYPE, finalMime)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(
                    MediaStore.Video.Media.RELATIVE_PATH,
                    Environment.DIRECTORY_MOVIES + "/Hobo",
                )
                put(MediaStore.Video.Media.IS_PENDING, 1)
            }
        }
        val uri = resolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values)
            ?: error("无法创建相册文件")
        try {
            resolver.openOutputStream(uri)?.use { out ->
                readyFile.inputStream().use { input ->
                    input.copyTo(out, bufferSize = 64 * 1024)
                }
            } ?: error("无法写入相册文件")
        } catch (t: Throwable) {
            resolver.delete(uri, null, null)
            throw t
        } finally {
            if (shouldDelete && readyFile.exists()) readyFile.delete()
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            values.clear()
            values.put(MediaStore.Video.Media.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
        }
        return uri.toString()
    }

    private fun defaultName(ext: String): String =
        "hobo_${System.currentTimeMillis()}.$ext"

    private fun mimeOf(name: String): String = when (name.substringAfterLast('.', "").lowercase()) {
        "png" -> "image/png"
        "gif" -> "image/gif"
        "webp" -> "image/webp"
        else -> "image/jpeg"
    }

    private fun parseHeader(header: String): List<String> =
        header.split(';').map { it.trim() }.filter { it.contains('=') }

    private fun readCookies(): Map<String, String> {
        val manager = CookieManager.getInstance()
        manager.setAcceptCookie(true)
        val out = LinkedHashMap<String, String>()
        for ((url, domain) in cookieUrls) {
            val lines = parseHeader(manager.getCookie(url).orEmpty())
            if (lines.isNotEmpty()) out[domain] = lines.joinToString("\n")
        }
        return out
    }

    private fun clearCookies(onComplete: () -> Unit) {
        val manager = CookieManager.getInstance()
        manager.removeAllCookies {
            manager.flush()
            runOnUiThread { onComplete() }
        }
    }

    private fun replaceCookies(cookies: Map<String, String>, onComplete: () -> Unit) {
        val manager = CookieManager.getInstance()
        manager.removeAllCookies {
            if (cookies.isNotEmpty()) {
                plant(cookies)
            } else {
                manager.flush()
            }
            runOnUiThread { onComplete() }
        }
    }

    private fun cookieTargetUrl(domain: String): String {
        val trimmed = domain.trim()
        if (trimmed.startsWith("http://") || trimmed.startsWith("https://")) {
            return trimmed
        }
        val host = trimmed.trimStart('.')
        return if (host.isEmpty()) "https://m.weibo.cn" else "https://$host"
    }

    private fun formatCookieLine(domain: String, line: String): String {
        val trimmed = line.trim()
        val lower = trimmed.lowercase()
        val sb = StringBuilder(trimmed)
        if (!lower.contains("; domain=") && !lower.contains(";domain=")) {
            val cleanDomain = domain.trim()
            if (cleanDomain.startsWith('.')) {
                sb.append("; Domain=").append(cleanDomain)
            }
        }
        if (!lower.contains("; path=") && !lower.contains(";path=")) {
            sb.append("; Path=/")
        }
        return sb.toString()
    }

    private fun plant(cookies: Map<String, String>) {
        if (cookies.isEmpty()) return
        val manager = CookieManager.getInstance()
        manager.setAcceptCookie(true)
        for ((domain, value) in cookies) {
            val url = cookieTargetUrl(domain)
            val lines = value.split('\n').filter { it.isNotBlank() }
            if (lines.isEmpty()) {
                if (value.isNotBlank()) {
                    manager.setCookie(url, formatCookieLine(domain, value))
                }
            } else {
                for (line in lines) {
                    manager.setCookie(url, formatCookieLine(domain, line))
                }
            }
        }
        manager.flush()
    }

    private fun isDomesticRom(): Boolean {
        val manufacturer = Build.MANUFACTURER.lowercase(Locale.US)
        val brand = Build.BRAND.lowercase(Locale.US)
        val display = Build.DISPLAY.lowercase(Locale.US)
        val tokens = listOf(
            "oppo", "oneplus", "realme", "coloros", "oxygenos",
            "xiaomi", "redmi", "poco", "hyperos", "miui",
            "vivo", "iqoo", "originos", "funtouch",
            "honor", "magicos", "huawei", "emui", "harmony",
            "meizu", "flyme", "nubia", "zte",
        )
        return tokens.any { token ->
            manufacturer.contains(token) || brand.contains(token) || display.contains(token)
        }
    }

    private fun installPredictiveBackLayoutListener() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        val decor = window?.decorView ?: return
        if (exclusionLayoutListener == null) {
            val listener = View.OnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
                updatePredictiveBackExclusion()
            }
            exclusionLayoutListener = listener
            decor.addOnLayoutChangeListener(listener)
        }
        decor.post { updatePredictiveBackExclusion() }
    }

    private fun updatePredictiveBackExclusion() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        val decor = window?.decorView ?: return
        // 只在「国产 ROM + 开关开 + 还能返回 + 仍武装兜底 + 原生尚未确认可用」
        // 时让出边缘；任何一项变化都立刻收回到空列表，把系统动画还给系统。
        if (!predictiveBackEdgeCompat ||
            !predictiveBackEnabled ||
            !predictiveBackCanPop ||
            !predictiveBackArmed ||
            predictiveBackNativeUsable
        ) {
            decor.systemGestureExclusionRects = emptyList()
            return
        }
        val width = decor.width
        val height = decor.height
        if (width <= 0 || height <= 0) return
        val density = resources.displayMetrics.density
        val stripWidth = (24f * density).toInt().coerceAtMost(width)
        val maxExcludeHeight = (200f * density).toInt()
        val rectHeight = maxExcludeHeight.coerceAtMost(height)
        val focusY = if (predictiveBackTouchY >= 0f) {
            predictiveBackTouchY
        } else {
            height * 0.62f
        }
        val top = (focusY - rectHeight / 2f).toInt()
            .coerceIn(0, (height - rectHeight).coerceAtLeast(0))
        // 左右两缘都留：左手模式、RTL 与右缘左滑返回同样能拿到跟手。
        val rects = arrayListOf(Rect(0, top, stripWidth, top + rectHeight))
        if (width > stripWidth * 2) {
            rects.add(Rect(width - stripWidth, top, width, top + rectHeight))
        }
        decor.systemGestureExclusionRects = rects
    }

    private fun readPlayerBrightness(): Double {
        val winBrightness = window?.attributes?.screenBrightness ?: -1f
        if (winBrightness >= 0f) {
            return winBrightness.coerceIn(0.01f, 1f).toDouble()
        }
        return try {
            val raw = Settings.System.getInt(
                contentResolver,
                Settings.System.SCREEN_BRIGHTNESS,
                -1,
            )
            if (raw < 0) 0.5 else (raw / 255f).coerceIn(0.01f, 1f).toDouble()
        } catch (_: Throwable) {
            0.5
        }
    }

    private fun readMediaVolume(): Double {
        val audio = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return 0.5
        val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        if (max <= 0) return 0.0
        val current = audio.getStreamVolume(AudioManager.STREAM_MUSIC)
        return (current.toDouble() / max.toDouble()).coerceIn(0.0, 1.0)
    }

    private fun writeMediaVolume(normalized: Double): Double {
        val audio = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return normalized
        val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        if (max <= 0) return 0.0
        val target = (normalized.coerceIn(0.0, 1.0) * max).roundToInt().coerceIn(0, max)
        audio.setStreamVolume(AudioManager.STREAM_MUSIC, target, 0)
        return (target.toDouble() / max.toDouble()).coerceIn(0.0, 1.0)
    }

    @Suppress("DEPRECATION")
    private fun isCellularNetwork(): Boolean {
        return try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                ?: return false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val active = cm.activeNetwork ?: return false
                val caps = cm.getNetworkCapabilities(active) ?: return false
                caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) &&
                    !caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) &&
                    !caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
            } else {
                val info = cm.activeNetworkInfo ?: return false
                info.isConnected && info.type == ConnectivityManager.TYPE_MOBILE
            }
        } catch (_: Throwable) {
            false
        }
    }

    private fun canRequestPackageInstalls(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            packageManager.canRequestPackageInstalls()
        } else {
            true
        }
    }

    private fun openInstallPermissionSettings(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return true
        return try {
            val intent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName"),
            ).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun installDownloadedApk(path: String): String {
        if (path.isBlank()) error("安装包路径为空")
        if (!canRequestPackageInstalls()) return "need_permission"
        val updatesDir = File(cacheDir, "updates").canonicalFile
        val apkFile = File(path).canonicalFile
        if (!apkFile.path.startsWith(updatesDir.path + File.separator)) {
            error("非法安装包路径")
        }
        if (!apkFile.isFile || apkFile.length() <= 0L) error("安装包不存在或为空")
        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", apkFile)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        startActivity(intent)
        return "launched"
    }

    private fun supportsPip(): Boolean {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
    }

    private fun enterPipMode(width: Int, height: Int): Boolean {
        if (!supportsPip() || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        return try {
            val safeW = if (width > 0) width else 16
            val safeH = if (height > 0) height else 9
            val rawRatio = (safeW.toDouble() / safeH.toDouble()).coerceIn(1.0 / 2.39, 2.39)
            val den = 1000
            val num = (rawRatio * den).roundToInt().coerceIn(419, 2390)
            val params = PictureInPictureParams.Builder()
                .setAspectRatio(Rational(num, den))
                .build()
            enterPictureInPictureMode(params)
        } catch (_: Throwable) {
            false
        }
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration,
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        playerChannel?.invokeMethod(
            "onPipChanged",
            mapOf("enabled" to isInPictureInPictureMode),
        )
    }

    private fun shareText(text: String, subject: String?): Boolean {
        if (text.isBlank()) return false
        return try {
            val intent = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_TEXT, text)
                if (!subject.isNullOrBlank()) {
                    putExtra(Intent.EXTRA_SUBJECT, subject)
                }
            }
            val chooser = Intent.createChooser(intent, "分享")
            startActivity(chooser)
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun shareSharedFile(path: String, mime: String, text: String?): Boolean {
        if (path.isBlank()) return false
        return try {
            val sharedDir = File(cacheDir, "shared").canonicalFile
            val file = File(path).canonicalFile
            if (!file.path.startsWith(sharedDir.path + File.separator)) return false
            if (!file.isFile || file.length() <= 0L) return false
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            val intent = Intent(Intent.ACTION_SEND).apply {
                type = mime.ifBlank { "application/octet-stream" }
                putExtra(Intent.EXTRA_STREAM, uri)
                if (!text.isNullOrBlank()) {
                    putExtra(Intent.EXTRA_TEXT, text)
                }
                clipData = ClipData.newRawUri("share", uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            val chooser = Intent.createChooser(intent, "分享")
            startActivity(chooser)
            true
        } catch (_: Throwable) {
            false
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        NotificationsBridge.onNewIntent(intent)
        val action = extractLaunchAction(intent) ?: return
        val channel = launchChannel
        if (channel != null) {
            channel.invokeMethod("onAction", action)
        } else {
            pendingLaunchAction = action
        }
    }

    private fun extractLaunchAction(intent: Intent?): Map<String, String>? {
        if (intent == null) return null
        val uri = intent.data ?: return null
        val scheme = uri.scheme?.lowercase(Locale.US) ?: return null
        if (scheme == "hobo" && uri.host?.lowercase(Locale.US) == "shortcut") {
            val id = uri.path?.trim('/') ?: return null
            return if (id in setOf("compose", "hot_search", "search")) {
                mapOf("type" to "shortcut", "id" to id)
            } else {
                null
            }
        }
        if (intent.action == Intent.ACTION_VIEW && (scheme == "http" || scheme == "https")) {
            val host = uri.host?.lowercase(Locale.US) ?: return null
            if (host in setOf("weibo.com", "www.weibo.com", "m.weibo.cn", "weibo.cn")) {
                return mapOf("type" to "link", "url" to uri.toString())
            }
        }
        return null
    }

    private fun configureBackgroundAudio(enabled: Boolean) {
        val audio = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        if (enabled && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val req = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
                        .build()
                )
                .build()
            audio.requestAudioFocus(req)
        }
    }

    private fun extractVideoFramePng(
        url: String,
        positionMs: Long,
        headers: Map<String, String>,
    ): ByteArray? {
        if (url.isBlank()) return null
        val retriever = MediaMetadataRetriever()
        return try {
            if (url.startsWith("http://") || url.startsWith("https://")) {
                retriever.setDataSource(url, headers)
            } else {
                retriever.setDataSource(url)
            }
            val bitmap = retriever.getFrameAtTime(
                positionMs.coerceAtLeast(0L) * 1000L,
                MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
            ) ?: return null
            val out = ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.PNG, 95, out)
            bitmap.recycle()
            out.toByteArray()
        } catch (_: Throwable) {
            null
        } finally {
            try {
                retriever.release()
            } catch (_: Throwable) {
            }
        }
    }

    private fun probeImageSize(path: String): Map<String, Int>? {
        val file = File(path)
        if (!file.isFile) return null
        val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, opts)
        if (opts.outWidth <= 0 || opts.outHeight <= 0) return null
        return mapOf("width" to opts.outWidth, "height" to opts.outHeight)
    }

    private fun decodeImageRegionPng(
        path: String,
        left: Int,
        top: Int,
        width: Int,
        height: Int,
        targetWidth: Int,
    ): ByteArray? {
        if (width <= 0 || height <= 0 || !File(path).isFile) return null
        var decoder: BitmapRegionDecoder? = null
        return try {
            decoder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                BitmapRegionDecoder.newInstance(path)
            } else {
                @Suppress("DEPRECATION")
                BitmapRegionDecoder.newInstance(path, false)
            }
            val sample = if (targetWidth > 0 && width > targetWidth) {
                var s = 1
                while (width / (s * 2) >= targetWidth) s *= 2
                s
            } else {
                1
            }
            val opts = BitmapFactory.Options().apply { inSampleSize = sample }
            val rect = Rect(left, top, left + width, top + height)
            val bitmap = decoder.decodeRegion(rect, opts) ?: return null
            val out = ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.PNG, 90, out)
            bitmap.recycle()
            out.toByteArray()
        } catch (_: Throwable) {
            null
        } finally {
            decoder?.recycle()
        }
    }

    override fun onResume() {
        super.onResume()
        // 前台期间 Dart 侧通知中心会实时提醒，后台补拉任务据此跳过。
        NotificationsBridge.setForeground(this, true)
    }

    override fun onPause() {
        NotificationsBridge.setForeground(this, false)
        super.onPause()
    }

    override fun onDestroy() {
        val listener = exclusionLayoutListener
        if (listener != null) {
            window?.decorView?.removeOnLayoutChangeListener(listener)
            exclusionLayoutListener = null
        }
        NotificationsBridge.detach()
        super.onDestroy()
    }
}
