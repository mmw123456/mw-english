package com.mwenglish.app

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap

/**
 * 发音走系统自带 TTS，不引第三方插件。
 *
 * 通道：`com.mwenglish.app/tts`
 * - `speak(text)`：单词发音，`QUEUE_FLUSH` 立即返回 Boolean，不等说完。
 * - `speakSegment(text)`：朗读用，**等到这段说完才回** true。
 *   被打断（stop 或新的一段插进来）回 false —— Dart 侧的循环看到 false 就停。
 * - `stop()`：停掉当前朗读，并给所有还在等的 result 回 false。
 *
 * 为什么 speakSegment 要「等说完」：Android 的 TTS 没有 pause，只有 stop。
 * 「暂停朗读」只能实现成「记住读到第几句 → stop」，继续时从那一句重播。
 * 所以每段都必须有一个明确的结束信号，否则界面不知道该停在哪。
 *
 * 注意：UtteranceProgressListener 的回调不在主线程，`Result.success` 必须
 * 切回主线程调（`runOnUiThread`），否则偶发 "Reply already submitted" 或崩溃。
 */
class MainActivity : FlutterActivity() {
    private var tts: TextToSpeech? = null
    @Volatile private var ready = false
    @Volatile private var ttsStatusDetail = "initializing"
    private var seq = 0

    /** utteranceId → 还在等的 result。stop / onDone / onError 三处都会结算它（跨线程安全）。 */
    private val pending = ConcurrentHashMap<String, MethodChannel.Result>()

    @Volatile private var pendingSaveResult: MethodChannel.Result? = null
    @Volatile private var pendingSaveBytes: ByteArray? = null

    companion object {
        private const val REQ_CREATE_DOCUMENT = 7301
        private const val TAG = "MW_TTS"
    }

    private fun pickEnglishLocale(engine: TextToSpeech): Boolean {
        val candidates = listOf(Locale.US, Locale.UK, Locale.ENGLISH)
        for (loc in candidates) {
            val r = engine.setLanguage(loc)
            Log.i(TAG, "try locale=$loc result=$r")
            if (r >= TextToSpeech.LANG_AVAILABLE) {
                ttsStatusDetail = "ok:${loc.toLanguageTag()}"
                return true
            }
        }
        val langs = try {
            engine.availableLanguages?.joinToString(",") { it.toLanguageTag() }.orEmpty()
        } catch (e: Throwable) {
            "err:${e.message}"
        }
        ttsStatusDetail = "no_english:$langs"
        Log.w(TAG, "no English voice available; availableLanguages=$langs defaultEngine=${engine.defaultEngine}")
        return false
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        tts = TextToSpeech(this) { status ->
            Log.i(TAG, "onInit status=$status")
            if (status == TextToSpeech.SUCCESS) {
                val engine = tts
                if (engine != null) {
                    val engines = try {
                        engine.engines.joinToString(",") { it.name }
                    } catch (_: Throwable) {
                        ""
                    }
                    Log.i(TAG, "engines=[$engines] defaultEngine=${engine.defaultEngine}")
                    ready = pickEnglishLocale(engine)
                    if (ready) installListener()
                }
            } else {
                ready = false
                ttsStatusDetail = "init_failed:$status"
                Log.w(TAG, "TTS init failed status=$status")
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.mwenglish.app/tts")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "ttsStatus" -> {
                        result.success(
                            mapOf(
                                "ready" to ready,
                                "detail" to ttsStatusDetail,
                                "defaultEngine" to (tts?.defaultEngine ?: ""),
                            )
                        )
                    }

                    "openTtsSettings" -> {
                        try {
                            val intent = Intent("com.android.settings.TTS_SETTINGS")
                            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Throwable) {
                            Log.w(TAG, "openTtsSettings failed: ${e.message}")
                            result.success(false)
                        }
                    }

                    "setAccent" -> {
                        val tag = (call.arguments as? String)?.trim().orEmpty()
                        val engine = tts
                        if (engine == null || tag.isEmpty()) {
                            result.success(false)
                        } else {
                            val isGb = tag.equals("en-GB", ignoreCase = true)
                            val locale = if (isGb) Locale.UK else Locale.US
                            val r = engine.setLanguage(locale)
                            Log.i(TAG, "setAccent tag=$tag result=$r")
                            // 英音需严格命中国家变体，避免泛型 LANG_AVAILABLE 误报已装英音包。
                            val ok = if (isGb) {
                                r >= TextToSpeech.LANG_COUNTRY_AVAILABLE
                            } else {
                                r >= TextToSpeech.LANG_AVAILABLE
                            }
                            if (ok) {
                                ttsStatusDetail = "ok:${locale.toLanguageTag()}"
                                if (!ready) {
                                    ready = true
                                    installListener()
                                }
                            } else if (isGb) {
                                ttsStatusDetail = "missing_gb:$r"
                            }
                            result.success(ok)
                        }
                    }

                    "speak" -> {
                        val text = (call.arguments as? String)?.trim().orEmpty()
                        val engine = tts
                        if (!ready && engine != null) {
                            ready = pickEnglishLocale(engine)
                            if (ready) installListener()
                        }
                        if (!ready || engine == null || text.isEmpty()) {
                            result.success(false)
                        } else {
                            val code = engine.speak(text, TextToSpeech.QUEUE_FLUSH, Bundle(), "mw-$text")
                            result.success(code == TextToSpeech.SUCCESS)
                        }
                    }

                    "speakSegment" -> {
                        val text = (call.arguments as? String)?.trim().orEmpty()
                        val engine = tts
                        if (!ready && engine != null) {
                            ready = pickEnglishLocale(engine)
                            if (ready) installListener()
                        }
                        if (!ready || engine == null || text.isEmpty()) {
                            result.success(false)
                        } else {
                            // 同一时刻只允许一段在等：先把上一段的 result 结算成 false，
                            // 再挂新的。Dart 侧是串行 await，正常不会撞上；这条是
                            // 「stop 之后立刻又点播放」的兜底。
                            flushPending(false)
                            val id = "mw-seg-${seq++}"
                            pending[id] = result
                            val code = engine.speak(text, TextToSpeech.QUEUE_FLUSH, Bundle(), id)
                            if (code != TextToSpeech.SUCCESS) {
                                pending.remove(id)
                                result.success(false)
                            }
                        }
                    }

                    "stop" -> {
                        tts?.stop()
                        flushPending(false)
                        result.success(true)
                    }

                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.mwenglish.app/files")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveDocument" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val fileName = call.argument<String>("fileName") ?: "mw-english-backup.json"
                        val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                        if (bytes == null) {
                            result.error("INVALID_ARGS", "bytes is null", null)
                            return@setMethodCallHandler
                        }
                        if (pendingSaveResult != null) {
                            result.error("BUSY", "另一个保存操作正在进行中", null)
                            return@setMethodCallHandler
                        }
                        pendingSaveBytes = bytes
                        pendingSaveResult = result
                        try {
                            val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = mimeType
                                putExtra(Intent.EXTRA_TITLE, fileName)
                            }
                            @Suppress("DEPRECATION")
                            startActivityForResult(intent, REQ_CREATE_DOCUMENT)
                        } catch (e: Throwable) {
                            pendingSaveBytes = null
                            pendingSaveResult = null
                            result.error("LAUNCH_FAILED", e.message, null)
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQ_CREATE_DOCUMENT) {
            val cb = pendingSaveResult
            val bytes = pendingSaveBytes
            pendingSaveResult = null
            pendingSaveBytes = null
            if (cb == null) return
            if (resultCode != Activity.RESULT_OK || data?.data == null || bytes == null) {
                cb.success(false)
                return
            }
            val uri = data.data!!
            Thread {
                try {
                    val stream = try {
                        contentResolver.openOutputStream(uri, "wt")
                    } catch (_: Throwable) {
                        contentResolver.openOutputStream(uri, "w")
                    } ?: throw IllegalStateException("openOutputStream returned null")
                    stream.use { out ->
                        out.write(bytes)
                        out.flush()
                    }
                    runOnUiThread { cb.success(true) }
                } catch (e: Throwable) {
                    Log.e(TAG, "saveDocument failed: ${e.message}", e)
                    runOnUiThread { cb.error("WRITE_FAILED", e.message, null) }
                }
            }.start()
            return
        }
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun installListener() {
        tts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(utteranceId: String?) = Unit

            override fun onDone(utteranceId: String?) {
                settle(utteranceId, true)
            }

            @Deprecated("Deprecated in Java")
            override fun onError(utteranceId: String?) {
                settle(utteranceId, false)
            }

            override fun onError(utteranceId: String?, errorCode: Int) {
                settle(utteranceId, false)
            }

            override fun onStop(utteranceId: String?, interrupted: Boolean) {
                settle(utteranceId, false)
            }
        })
    }

    /** 结算一个 result。remove 返回 null 说明已经被别处结算过，不能回第二次。 */
    private fun settle(utteranceId: String?, value: Boolean) {
        val r = pending.remove(utteranceId) ?: return
        runOnUiThread { r.success(value) }
    }

    private fun flushPending(value: Boolean) {
        val ids = pending.keys.toList()
        for (id in ids) {
            val r = pending.remove(id) ?: continue
            runOnUiThread { r.success(value) }
        }
    }

    override fun onDestroy() {
        val cb = pendingSaveResult
        pendingSaveResult = null
        pendingSaveBytes = null
        if (cb != null) {
            try {
                cb.success(false)
            } catch (_: Throwable) {}
        }
        flushPending(false)
        tts?.stop()
        tts?.shutdown()
        tts = null
        super.onDestroy()
    }
}
