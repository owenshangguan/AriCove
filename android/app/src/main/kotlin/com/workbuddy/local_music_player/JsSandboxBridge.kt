package com.workbuddy.local_music_player

import android.annotation.SuppressLint
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.util.Log
import android.webkit.ConsoleMessage
import android.webkit.JavascriptInterface
import android.webkit.WebView
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebViewClient
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.BufferedReader
import java.io.ByteArrayOutputStream
import java.io.InputStreamReader
import java.net.HttpURLConnection
import java.util.zip.GZIPInputStream
import java.net.URL
import java.net.URLEncoder

/**
 * JS 音源沙箱。
 *
 * v0.17：新增 LX（洛雪）自定义源接口层。
 *   · 此前沙箱只提供 AriCove 自有契约（module.exports.search），
 *     LX 格式脚本执行时拿不到 globalThis.lx，直接在脚本里抛错，
 *     用户看到的就是脚本自己的「播放器未提供 LX 音源接口」。
 *   · 现在按 LX 官方自定义源说明补齐 lx 对象：EVENT_NAMES / on / send /
 *     request（GET、POST、form、headers、timeout、二进制）/ utils.buffer /
 *     utils.crypto.md5 / randomBytes / env / version / currentScriptInfo。
 *   · 同时补「两步取播放地址」：插件只给元数据时，用 getMediaSource /
 *     getMusicUrl 再取一次直链，真正的源才能播。
 *   · LX 自定义源按协议只提供 musicUrl / lyric / pic，不含搜索；
 *     这类源没有 search 时返回明确原因，不再报「脚本执行失败」。
 *
 * 安全边界不变：独立 WebView、不注入文件/设备 API、require 返回空对象、
 * 网络只能走原生代发的 AriCove.http()、单次执行超时、异常只影响该源。
 */
object JsSandboxBridge {

    private const val CHANNEL = "aricove/js"
    private const val TIMEOUT_MS = 30_000L

    private val main = Handler(Looper.getMainLooper())

    @Volatile
    private var webView: WebView? = null

    @Volatile
    private var pageReady = false

    /** 当前等待结果的 MethodChannel.Result（同一时刻只跑一个脚本，串行执行）。 */
    private var pending: MethodChannel.Result? = null
    private var pendingStartedAt = 0L

    fun register(context: Context, engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                val script = call.argument<String>("script") ?: ""
                when (call.method) {
                    "search" -> runScript(
                        context, script = script, result = result,
                        action = "search",
                        keyword = call.argument<String>("keyword") ?: "",
                        limit = (call.argument<Number>("limit") ?: 30).toInt(),
                        quality = call.argument<String>("quality") ?: "standard",
                        extra = null
                    )
                    "probe" -> runScript(
                        context, script = script, result = result,
                        action = "probe",
                        keyword = call.argument<String>("keyword") ?: "test",
                        limit = 5,
                        quality = "standard",
                        extra = null
                    )
                    "musicUrl" -> runScript(
                        context, script = script, result = result,
                        action = "musicUrl",
                        keyword = "",
                        limit = 1,
                        quality = call.argument<String>("quality") ?: "standard",
                        extra = call.argument<String>("info")
                    )
                    // v0.18.5：歌词插件的两个动作。
                    //   lyric      = 真的去取一首歌的歌词（复用同一套超时/错误回传）
                    //   lyricProbe = 只执行脚本、看它注册了哪种歌词接口（不联网）
                    "lyric" -> runScript(
                        context, script = script, result = result,
                        action = "lyric",
                        keyword = call.argument<String>("keyword") ?: "",
                        limit = 1,
                        quality = call.argument<String>("quality") ?: "standard",
                        extra = call.argument<String>("info")
                    )
                    "lyricProbe" -> runScript(
                        context, script = script, result = result,
                        action = "lyricProbe",
                        keyword = call.argument<String>("keyword") ?: "",
                        limit = 1,
                        quality = "standard",
                        extra = call.argument<String>("info")
                    )
                    else -> result.notImplemented()
                }
            }
    }

    private fun runScript(
        context: Context,
        script: String,
        result: MethodChannel.Result,
        action: String,
        keyword: String,
        limit: Int,
        quality: String,
        extra: String?
    ) {
        if (script.trim().isEmpty()) {
            result.success(errorJson("脚本正文是空的"))
            return
        }
        if (pending != null) {
            result.success(errorJson("沙箱正忙（上一个脚本还没跑完），稍后再试"))
            return
        }
        pending = result
        pendingStartedAt = System.currentTimeMillis()

        main.post {
            try {
                val view = ensureWebView(context)
                if (!pageReady) {
                    waitReadyAndRun(view, script, action, keyword, limit, quality, extra, 0)
                } else {
                    evaluate(view, script, action, keyword, limit, quality, extra)
                }
            } catch (e: Throwable) {
                finish(errorJson("沙箱启动失败：" + (e.message ?: "")))
            }
        }

        main.postDelayed({
            if (pending != null && System.currentTimeMillis() - pendingStartedAt >= TIMEOUT_MS) {
                finish(errorJson("脚本执行超时（30 秒），已中止"))
                try {
                    webView?.stopLoading()
                } catch (_: Throwable) {
                }
            }
        }, TIMEOUT_MS + 500)
    }

    private fun waitReadyAndRun(
        view: WebView,
        script: String,
        action: String,
        keyword: String,
        limit: Int,
        quality: String,
        extra: String?,
        attempt: Int
    ) {
        if (pageReady) {
            evaluate(view, script, action, keyword, limit, quality, extra)
            return
        }
        if (attempt > 60) {
            finish(errorJson("沙箱页面加载超时"))
            return
        }
        main.postDelayed({
            if (pageReady) evaluate(view, script, action, keyword, limit, quality, extra)
            else waitReadyAndRun(view, script, action, keyword, limit, quality, extra, attempt + 1)
        }, 50)
    }

    @SuppressLint("SetJavaScriptEnabled", "AddJavascriptInterface")
    private fun ensureWebView(context: Context): WebView {
        webView?.let { return it }
        val view = WebView(context.applicationContext)
        view.settings.javaScriptEnabled = true
        view.settings.domStorageEnabled = false
        view.settings.allowFileAccess = false
        view.settings.allowContentAccess = false
        view.settings.blockNetworkImage = true
        view.settings.javaScriptCanOpenWindowsAutomatically = false
        view.webViewClient = object : WebViewClient() {
            override fun onPageFinished(v: WebView?, url: String?) {
                pageReady = true
                v?.evaluateJavascript(
                    "[typeof window.__aricoveRun,typeof window.cheerio,typeof window.CryptoJS,typeof window.dayjs,typeof window._,typeof window.Qs,typeof window.he,typeof window.env,typeof window.getLocalFilePath].join(',')"
                ) { r -> Log.d("AriCoveJS", "probe " + r) }
            }

            // 内置库不走内联（大文件内联容易被 </script> 截断），改成从 assets 供
            override fun shouldInterceptRequest(
                v: WebView?,
                request: WebResourceRequest?
            ): WebResourceResponse? {
                val path = request?.url?.path ?: return null
                if (!path.startsWith("/libs/")) return null
                val name = path.removePrefix("/libs/")
                if (name.contains("..") || name.contains("/")) return null
                return try {
                    val stream = context.assets.open("flutter_assets/assets/sandbox/" + name)
                    Log.d("AriCoveJS", "lib ok " + name)
                    WebResourceResponse("application/javascript", "UTF-8", stream)
                } catch (e: Throwable) {
                    Log.d("AriCoveJS", "lib miss " + name + " " + e.message)
                    null
                }
            }
        }
        view.addJavascriptInterface(Bridge(), "AriCoveNative")
        view.webChromeClient = object : WebChromeClient() {
            override fun onConsoleMessage(m: ConsoleMessage?): Boolean {
                Log.d("AriCoveJS", "console " + (m?.message() ?: ""))
                return true
            }
        }
        view.loadDataWithBaseURL(
            "https://aricove.local/",
            withLibs(context),
            "text/html",
            "utf-8",
            null
        )
        webView = view
        return view
    }

    private fun evaluate(
        view: WebView,
        script: String,
        action: String,
        keyword: String,
        limit: Int,
        quality: String,
        extra: String?
    ) {
        val payload = JSONObject().apply {
            put("script", script)
            put("action", action)
            put("keyword", keyword)
            put("limit", limit)
            put("quality", quality)
            put("scriptInfo", JSONObject().apply {
                put("name", headerOf(script, "name"))
                put("description", headerOf(script, "description"))
                put("version", headerOf(script, "version"))
                put("author", headerOf(script, "author"))
                put("homepage", headerOf(script, "homepage"))
            })
            if (extra != null) put("info", JSONObject(extra))
        }
        val js = "window.__aricoveRun(" + JSONObject.quote(payload.toString()) + ");"
        view.evaluateJavascript(js, null)
    }

    /** 从脚本头部注释里读 @name / @version 等（LX 的 currentScriptInfo 要用）。 */
    private fun headerOf(script: String, key: String): String {
        val head = if (script.length > 4000) script.substring(0, 4000) else script
        val m = Regex("@" + key + "[ \\t]+([^\\r\\n*]+)", RegexOption.IGNORE_CASE).find(head)
        return m?.groupValues?.get(1)?.trim() ?: ""
    }

    private fun finish(json: String) {
        val target = pending ?: return
        pending = null
        main.post {
            try {
                target.success(json)
            } catch (_: Throwable) {
            }
        }
    }

    private fun errorJson(message: String): String =
        JSONObject().put("error", message).toString()

    /** 给 JS 用的原生桥：结果回传 + 代发 HTTP。 */
    class Bridge {
        @JavascriptInterface
        fun done(payload: String) {
            finish(payload)
        }

        @JavascriptInterface
        fun http(id: String, url: String, optionsJson: String, wantBuffer: Boolean) {
            if (!url.startsWith("http://") && !url.startsWith("https://")) {
                postHttpResult(id, false, "", "只允许 http/https", false)
                return
            }
            Thread {
                var connection: HttpURLConnection? = null
                try {
                    val options = try {
                        JSONObject(optionsJson)
                    } catch (_: Throwable) {
                        JSONObject()
                    }
                    val method = options.optString("method", "GET").uppercase()
                    val timeout = options.optInt("timeout", 12000)
                    val conn = (URL(url).openConnection() as HttpURLConnection).apply {
                        requestMethod = if (method == "POST" || method == "PUT") method else "GET"
                        connectTimeout = timeout
                        readTimeout = maxOf(timeout, 12000)
                        instanceFollowRedirects = true
                        setRequestProperty("User-Agent", "AriCove/0.17 (js sandbox)")
                        setRequestProperty("Accept", "*/*")
                    }
                    connection = conn
                    val headers = options.optJSONObject("headers")
                    if (headers != null) {
                        val keys = headers.keys()
                        while (keys.hasNext()) {
                            val k = keys.next()
                            val v = headers.optString(k)
                            // accept-encoding 交给 HttpURLConnection 自己协商：调用方手写 gzip/br
                            // 时底层不会自动解压，拿到的就是二进制垃圾（猫耳FM 的 pagination 就是这个）。
                            if (v.isNotEmpty() && !k.equals("accept-encoding", true)) conn.setRequestProperty(k, v)
                        }
                    }
                    val bodyText = options.optString("body", "")
                    val form = options.optJSONObject("form")
                    val payload: ByteArray? = when {
                        form != null -> {
                            val sb = StringBuilder()
                            val keys = form.keys()
                            while (keys.hasNext()) {
                                val k = keys.next()
                                if (sb.isNotEmpty()) sb.append('&')
                                sb.append(URLEncoder.encode(k, "UTF-8"))
                                sb.append('=')
                                sb.append(URLEncoder.encode(form.optString(k), "UTF-8"))
                            }
                            sb.toString().toByteArray(Charsets.UTF_8)
                        }
                        bodyText.isNotEmpty() -> bodyText.toByteArray(Charsets.UTF_8)
                        else -> null
                    }
                    if (payload != null) {
                        conn.doOutput = true
                        if (form != null) {
                            conn.setRequestProperty("Content-Type", "application/x-www-form-urlencoded")
                        }
                        conn.outputStream.use { it.write(payload) }
                    }
                    val code = conn.responseCode
                    val rawStream = if (code in 200..299) conn.inputStream else conn.errorStream
                    val encoding = conn.contentEncoding ?: ""
                    val stream = if (rawStream != null && encoding.contains("gzip", true)) GZIPInputStream(rawStream) else rawStream
                    if (code !in 200..299) {
                        postHttpResult(id, false, "", "HTTP " + code, false)
                        return@Thread
                    }
                    if (stream == null) {
                        postHttpResult(id, true, "", null, false)
                        return@Thread
                    }
                    if (wantBuffer) {
                        val buffer = ByteArrayOutputStream()
                        val chunk = ByteArray(8192)
                        while (true) {
                            val read = stream.read(chunk)
                            if (read <= 0) break
                            buffer.write(chunk, 0, read)
                        }
                        val b64 = Base64.encodeToString(buffer.toByteArray(), Base64.NO_WRAP)
                        postHttpResult(id, true, b64, null, true)
                    } else {
                        val text = BufferedReader(InputStreamReader(stream, Charsets.UTF_8))
                            .use { it.readText() }
                        postHttpResult(id, true, text, null, false)
                    }
                } catch (e: Throwable) {
                    postHttpResult(id, false, "", e.message ?: "网络错误", false)
                } finally {
                    try {
                        connection?.disconnect()
                    } catch (_: Throwable) {
                    }
                }
            }.start()
        }

        private fun postHttpResult(
            id: String,
            ok: Boolean,
            body: String,
            error: String?,
            isBase64: Boolean
        ) {
            val view = webView ?: return
            val js = StringBuilder("window.__aricoveHttpResult(")
                .append(JSONObject.quote(id)).append(',')
                .append(ok).append(',')
                .append(JSONObject.quote(body)).append(',')
                .append(JSONObject.quote(error ?: "")).append(',')
                .append(isBase64).append(");")
            main.post {
                try {
                    view.evaluateJavascript(js.toString(), null)
                } catch (_: Throwable) {
                }
            }
        }
    }

    /**
     * 沙箱页面：LX（洛雪）自定义源接口层 + CommonJS 最小垫片 + 两步取播放地址。
     *
     * 支持两种脚本：
     *   1. LX 自定义源：globalThis.lx 的 on/send/request/utils；
     *   2. 插件式源：module.exports.search，可再带 getMediaSource / getMusicUrl。
     */
    /** 内置第三方库（MIT / BSD 许可），由 shouldInterceptRequest 从 assets 供。 */
    private val libsTags = """
<script src="/libs/lodash.min.js"></script>
<script src="/libs/dayjs.min.js"></script>
<script src="/libs/crypto-js.min.js"></script>
<script src="/libs/qs.js"></script>
<script src="/libs/he.js"></script>
<script src="/libs/cheerio.min.js"></script>
    """.trimIndent()

    private fun withLibs(context: Context): String =
        SANDBOX_HTML.replace("<!--ARICOVE_LIBS-->", libsTags)
    private val SANDBOX_HTML = """
<!DOCTYPE html><html><head><meta charset="utf-8"></head><body><!--ARICOVE_LIBS-->
<script>
(function () {
  var pendingHttp = {};
  var seq = 0;
  var lxHandlers = {};
  var lxInited = null;
  var lxAlert = null;

  function msgOf(e) { return (e && e.message) ? e.message : String(e); }

  function bytesFromBase64(b64) {
    var bin = atob(b64 || '');
    var out = new Uint8Array(bin.length);
    for (var i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
    return out;
  }

  function bytesToBase64(bytes) {
    var s = '';
    for (var i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i]);
    return btoa(s);
  }

  function mkBuffer(bytes) {
    return {
      __isBuffer: true,
      bytes: bytes,
      length: bytes.length,
      toString: function (fmt) {
        fmt = fmt || 'utf8';
        if (fmt === 'base64') return bytesToBase64(bytes);
        if (fmt === 'hex') {
          var s = '';
          for (var i = 0; i < bytes.length; i++) s += ('0' + bytes[i].toString(16)).slice(-2);
          return s;
        }
        return new TextDecoder().decode(bytes);
      }
    };
  }

  function toBuffer(data, format) {
    if (data && data.__isBuffer) return data;
    if (data === null || data === undefined) return mkBuffer(new Uint8Array(0));
    if (typeof data === 'string') {
      if (format === 'base64') return mkBuffer(bytesFromBase64(data));
      if (format === 'hex') {
        var out = new Uint8Array(Math.floor(data.length / 2));
        for (var i = 0; i < out.length; i++) out[i] = parseInt(data.substr(i * 2, 2), 16);
        return mkBuffer(out);
      }
      return mkBuffer(new TextEncoder().encode(data));
    }
    if (data instanceof ArrayBuffer) return mkBuffer(new Uint8Array(data));
    if (data && data.buffer instanceof ArrayBuffer) return mkBuffer(new Uint8Array(data.buffer));
    return mkBuffer(new Uint8Array(0));
  }

  function md5(str) {
    var bytes = new TextEncoder().encode(String(str));
    var n = bytes.length;
    var total = (((n + 9) + 63) >> 6) << 6;
    var buf = new Uint8Array(total);
    buf.set(bytes, 0);
    buf[n] = 0x80;
    var bits = n * 8;
    for (var i = 0; i < 4; i++) buf[total - 8 + i] = (bits >>> (8 * i)) & 0xFF;
    var S = [7,12,17,22,7,12,17,22,7,12,17,22,7,12,17,22,
             5,9,14,20,5,9,14,20,5,9,14,20,5,9,14,20,
             4,11,16,23,4,11,16,23,4,11,16,23,4,11,16,23,
             6,10,15,21,6,10,15,21,6,10,15,21,6,10,15,21];
    var K = [];
    for (var k = 0; k < 64; k++) K[k] = Math.floor(Math.abs(Math.sin(k + 1)) * 4294967296);
    var a0 = 0x67452301, b0 = 0xefcdab89, c0 = 0x98badcfe, d0 = 0x10325476;
    for (var off = 0; off < total; off += 64) {
      var M = [];
      for (var j = 0; j < 16; j++) {
        var p = off + j * 4;
        M[j] = (buf[p] | (buf[p + 1] << 8) | (buf[p + 2] << 16) | (buf[p + 3] << 24)) | 0;
      }
      var A = a0, B = b0, C = c0, D = d0;
      for (var r = 0; r < 64; r++) {
        var F, g;
        if (r < 16) { F = (B & C) | ((~B) & D); g = r; }
        else if (r < 32) { F = (D & B) | ((~D) & C); g = (5 * r + 1) % 16; }
        else if (r < 48) { F = B ^ C ^ D; g = (3 * r + 5) % 16; }
        else { F = C ^ (B | (~D)); g = (7 * r) % 16; }
        var tmp = D; D = C; C = B;
        var sum = (A + F + K[r] + M[g]) | 0;
        B = (B + ((sum << S[r]) | (sum >>> (32 - S[r])))) | 0;
        A = tmp;
      }
      a0 = (a0 + A) | 0; b0 = (b0 + B) | 0; c0 = (c0 + C) | 0; d0 = (d0 + D) | 0;
    }
    function hex(x) {
      var s = '';
      for (var i = 0; i < 4; i++) s += ('0' + ((x >>> (i * 8)) & 0xFF).toString(16)).slice(-2);
      return s;
    }
    return hex(a0) + hex(b0) + hex(c0) + hex(d0);
  }

  function randomBytes(size) {
    var chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
    var out = '';
    var bytes = new Uint8Array(size || 16);
    if (window.crypto && window.crypto.getRandomValues) window.crypto.getRandomValues(bytes);
    else for (var i = 0; i < bytes.length; i++) bytes[i] = Math.floor(Math.random() * 256);
    for (var j = 0; j < bytes.length; j++) out += chars.charAt(bytes[j] % chars.length);
    return out;
  }

  function httpRequest(url, options, callback) {
    options = options || {};
    var id = 'req' + (++seq);
    var wantBuffer = options.responseType === 'arraybuffer' || options.buffer === true;
    var promise = new Promise(function (resolve, reject) {
      pendingHttp[id] = { resolve: resolve, reject: reject };
      var opts = {
        method: options.method || 'GET',
        headers: options.headers || {},
        body: typeof options.body === 'string' ? options.body : '',
        form: options.form || null,
        timeout: options.timeout || 12000
      };
      try {
        AriCoveNative.http(id, String(url), JSON.stringify(opts), wantBuffer);
      } catch (e) {
        delete pendingHttp[id];
        reject(e);
      }
    });
    if (typeof callback === 'function') {
      promise.then(function (resp) { callback(null, resp); }, function (err) { callback(err); });
      return function () { delete pendingHttp[id]; };
    }
    return promise;
  }

  window.__aricoveHttpResult = function (id, ok, body, error, isBase64) {
    var item = pendingHttp[id];
    if (!item) return;
    delete pendingHttp[id];
    if (ok) {
      if (isBase64) {
        item.resolve({ statusCode: 200, headers: {}, body: mkBuffer(bytesFromBase64(body)) });
        return;
      }
      var parsed = body;
      try { parsed = JSON.parse(body); } catch (e) { parsed = body; }
      item.resolve({ statusCode: 200, headers: {}, body: body, json: parsed });
    } else {
      item.reject(new Error(error || 'network error'));
    }
  };

  window.AriCove = {
    http: function (url, options) { return httpRequest(url, options, null); },
    get: function (url, options) { return httpRequest(url, options, null); }
  };

  var lx = {
    version: '2.0.0',
    env: 'mobile',
    currentScriptInfo: {},
    EVENT_NAMES: { request: 'request', inited: 'inited', updateAlert: 'updateAlert' },
    on: function (name, handler) {
      if (typeof handler !== 'function') return;
      (lxHandlers[name] || (lxHandlers[name] = [])).push(handler);
    },
    send: function (name, data) {
      if (name === 'inited') lxInited = data || {};
      else if (name === 'updateAlert') lxAlert = data || {};
    },
    request: httpRequest,
    utils: {
      buffer: { from: toBuffer, bufToString: function (buf, fmt) { return toBuffer(buf).toString(fmt); } },
      crypto: {
        md5: md5,
        randomBytes: randomBytes,
        aesEncrypt: function () { throw new Error('AriCove 暂未提供 aesEncrypt（LX 移动版部分实现）'); },
        rsaEncrypt: function () { throw new Error('AriCove 暂未提供 rsaEncrypt（LX 移动版部分实现）'); }
      },
      zlib: {
        inflate: function () { return Promise.reject(new Error('AriCove 暂未提供 zlib.inflate（LX 移动版亦未实现）')); },
        deflate: function () { return Promise.reject(new Error('AriCove 暂未提供 zlib.deflate（LX 移动版亦未实现）')); }
      }
    }
  };

  window.lx = lx;

  function done(payload) {
    try { AriCoveNative.done(JSON.stringify(payload)); } catch (e) {}
  }

  function lxSnapshot() {
    var sources = null;
    if (lxInited && lxInited.sources) sources = lxInited.sources;
    return { sources: sources, updateAlert: lxAlert };
  }

  function normalizeList(res) {
    if (Array.isArray(res)) return res;
    if (res && typeof res === 'object') {
      var keys = ['songs', 'data', 'list', 'result', 'results', 'items', 'tracks', 'musics'];
      for (var i = 0; i < keys.length; i++) {
        var v = res[keys[i]];
        if (Array.isArray(v)) return v;
        if (v && typeof v === 'object') {
          var inner = normalizeList(v);
          if (inner) return inner;
        }
      }
    }
    return null;
  }

  function urlOf(obj) {
    if (!obj || typeof obj !== 'object') return null;
    var keys = ['url', 'playUrl', 'play_url', 'src', 'streamUrl', 'location'];
    for (var i = 0; i < keys.length; i++) {
      var v = obj[keys[i]];
      if (typeof v === 'string' && /^https?:/i.test(v)) return v;
    }
    return null;
  }

  function ariHeaderGet(headers, name) {
    var low = String(name).toLowerCase();
    for (var hk in headers) { if (String(hk).toLowerCase() === low) return headers[hk]; }
    return null;
  }
  function ariQs(params) {
    if (!params) return '';
    var parts = [];
    for (var qk in params) {
      if (!Object.prototype.hasOwnProperty.call(params, qk)) continue;
      var qv = params[qk];
      if (qv === undefined || qv === null) continue;
      var qs1 = (typeof qv === 'object') ? JSON.stringify(qv) : String(qv);
      parts.push(encodeURIComponent(qk) + '=' + encodeURIComponent(qs1));
    }
    return parts.join('&');
  }
  function ariBody(data, headers) {
    if (data === undefined || data === null) return '';
    if (typeof data === 'string') return data;
    if (typeof data !== 'object') return String(data);
    var ct = String(ariHeaderGet(headers, 'Content-Type') || '').toLowerCase();
    if (ct.indexOf('application/json') >= 0) return JSON.stringify(data);
    return ariQs(data);
  }
  function ariMerge(base, extra) {
    var out = {};
    if (base) for (var b1 in base) out[b1] = base[b1];
    if (extra) for (var e1 in extra) out[e1] = extra[e1];
    return out;
  }
  function ariAxiosRun(config) {
    config = config || {};
    var method = String(config.method || 'get').toUpperCase();
    var url = String(config.url || '');
    var q = ariQs(config.params);
    if (q) url += (url.indexOf('?') >= 0 ? '&' : '?') + q;
    var headers = ariMerge(config.headers);
    var body = (method === 'GET' || method === 'HEAD') ? '' : ariBody(config.data, headers);
    if (body && !ariHeaderGet(headers, 'Content-Type')) headers['Content-Type'] = 'application/x-www-form-urlencoded';
    var opts = { method: method, headers: headers, body: body, timeout: config.timeout || 15000, responseType: config.responseType };
    return httpRequest(url, opts, null).then(function (res) {
      var data = (config.responseType === 'arraybuffer') ? res.body : (res.json !== undefined ? res.json : res.body);
      return { data: data, status: res.statusCode || 200, statusText: 'OK', headers: res.headers || {}, config: config };
    });
  }
  function ariAxiosCreate(defaults) {
    defaults = defaults || {};
    var inst = function (config) {
      var merged = ariMerge(defaults, config || {});
      merged.headers = ariMerge(defaults.headers, (config && config.headers) || {});
      if (defaults.baseURL && merged.url && String(merged.url).indexOf('http') !== 0) {
        merged.url = String(defaults.baseURL).replace(/\/+$/, '') + '/' + String(merged.url).replace(/^\/+/, '');
      }
      return ariAxiosRun(merged);
    };
    inst.request = inst;
    inst.get = function (u, cfg) { return inst(ariMerge(cfg || {}, { url: u, method: 'get' })); };
    inst.delete = function (u, cfg) { return inst(ariMerge(cfg || {}, { url: u, method: 'delete' })); };
    inst.head = function (u, cfg) { return inst(ariMerge(cfg || {}, { url: u, method: 'head' })); };
    inst.post = function (u, d, cfg) { return inst(ariMerge(cfg || {}, { url: u, method: 'post', data: d })); };
    inst.put = function (u, d, cfg) { return inst(ariMerge(cfg || {}, { url: u, method: 'put', data: d })); };
    inst.defaults = defaults;
    inst.interceptors = { request: { use: function () {} }, response: { use: function () {} } };
    inst.__esModule = true;
    inst.default = inst;
    return inst;
  }
  window.__aricoveAxios = ariAxiosCreate({});

  window.__aricoveRun = function (rawJson) {
    var payload;
    try { payload = JSON.parse(rawJson); } catch (e) { done({ error: '沙箱参数解析失败' }); return; }

    lxHandlers = {};
    lxInited = null;
    lxAlert = null;
    lx.currentScriptInfo = payload.scriptInfo || {};
    window.module = { exports: {} };
    window.exports = window.module.exports;
    window.env = {
      appVersion: '0.16.9',
      version: '0.16.9',
      os: 'android',
      platform: 'android',
      lang: 'zh-CN',
      deviceId: '',
      isDebug: false
    };
    window.getLocalFilePath = function (url) {
      return (typeof url === 'string' && /^https?:\/\//i.test(url)) ? url : '';
    };
    window.require = function (name) {
      var rn = String(name || '').toLowerCase();
      if (rn === 'axios') return window.__aricoveAxios;
      if (rn.indexOf('dayjs/plugin/') === 0) return function () {};
      if (rn === 'qs') return window.Qs || { stringify: ariQs, parse: function () { return {}; } };
      if (rn === 'lodash' || rn === 'lodash/fp') return window._;
      if (rn === 'dayjs') return window.dayjs;
      if (rn === 'crypto-js' || rn.indexOf('crypto-js/') === 0) return window.CryptoJS;
      if (rn === 'he' || rn.indexOf('he/') === 0) return window.he;
      if (rn === 'cheerio' || rn.indexOf('cheerio/') === 0) return window.cheerio;
      throw new Error('沙箱未内置模块 ' + rn + '：已内置 axios / cheerio / dayjs / crypto-js / qs / lodash / he');
    };
    window.console = { log: function () {}, warn: function () {}, error: function () {} };

    var mod = { exports: {} };
    try {
      var fn = new Function('module', 'exports', 'require', 'console', 'lx', 'AriCove', payload.script);
      fn(mod, mod.exports, window.require, window.console, lx, window.AriCove);
    } catch (e) {
      done({ error: '脚本执行失败：' + msgOf(e), lx: lxSnapshot() });
      return;
    }

    var exp = mod.exports || {};
    var searchFn = (typeof exp.search === 'function') ? exp.search : null;
    if (!searchFn && exp.platform && typeof exp.platform.search === 'function') {
      searchFn = exp.platform.search.bind(exp.platform);
    }
    var urlFn = null;
    var names = ['getMediaSource', 'getMusicUrl', 'getUrl', 'getMediaUrl'];
    for (var i = 0; i < names.length && !urlFn; i++) {
      if (typeof exp[names[i]] === 'function') urlFn = exp[names[i]];
    }
    if (!urlFn && exp.platform) {
      for (var j = 0; j < names.length && !urlFn; j++) {
        if (typeof exp.platform[names[j]] === 'function') urlFn = exp.platform[names[j]].bind(exp.platform);
      }
    }

    // ── v0.18.5：歌词动作（洛雪式 lyric 请求 + 插件式 getLyric） ──
    // 返回结构统一归一化成 {lyric, tlyric, lxlyric, kind}，
    // 具体怎么落进歌词结构由 Dart 侧纯函数处理（这里只搬数据）。
    function ariLyricOf(res) {
      if (res === null || res === undefined) return null;
      if (typeof res === 'string') return res.trim() ? { lyric: res } : null;
      if (Array.isArray(res)) {
        for (var i = 0; i < res.length; i++) {
          var one = ariLyricOf(res[i]);
          if (one) return one;
        }
        return null;
      }
      if (typeof res !== 'object') return null;
      var out = {};
      var lyricKeys = ['lyric', 'rawLrc', 'rawLrcTxt', 'lrc', 'lyricText', 'lyrics', 'text', 'content'];
      for (var a = 0; a < lyricKeys.length; a++) {
        var lv = res[lyricKeys[a]];
        if (typeof lv === 'string' && lv.trim()) { out.lyric = lv; break; }
      }
      var transKeys = ['tlyric', 'translation', 'translatedLyric', 'tlyricText'];
      for (var b = 0; b < transKeys.length; b++) {
        var tv = res[transKeys[b]];
        if (typeof tv === 'string' && tv.trim()) { out.tlyric = tv; break; }
      }
      var richKeys = ['lxlyric', 'enhancedLyric', 'richLyric'];
      for (var c = 0; c < richKeys.length; c++) {
        var rv = res[richKeys[c]];
        if (typeof rv === 'string' && rv.trim()) { out.lxlyric = rv; break; }
      }
      if (out.lyric || out.lxlyric || out.tlyric) return out;
      var nestedKeys = ['data', 'result', 'lyricInfo', 'res', 'song'];
      for (var d = 0; d < nestedKeys.length; d++) {
        var inner = ariLyricOf(res[nestedKeys[d]]);
        if (inner) return inner;
      }
      return null;
    }

    function ariMusicInfo() {
      var src = payload.info || {};
      var ti = src.title || payload.keyword || '';
      var ar = src.artist || '';
      var al = src.album || '';
      var seq = src.duration || 0;
      var total = Math.round(seq / 1000);
      var mm = (total / 60) | 0;
      var ss = total % 60;
      var interval = (mm < 10 ? '0' : '') + mm + ':' + (ss < 10 ? '0' : '') + ss;
      return {
        name: ti, title: ti, singer: ar, artist: ar,
        albumName: al, album: al,
        interval: interval, duration: seq, durationMs: seq,
        songmid: '', hash: '', copyrightId: '', songId: src.songId || '',
        id: src.songId || (ti + '-' + ar), source: 'local', meta: {}
      };
    }

    if (payload.action === 'lyricProbe' || payload.action === 'lyric') {
      var snapL = lxSnapshot();
      var lxSources = (snapL && snapL.sources) ? snapL.sources : {};
      var lxKeys = Object.keys(lxSources);
      var lxLyricHandlers = lxHandlers[lx.EVENT_NAMES.request] || [];
      var lyricFn = null;
      var fnNames = ['getLyric', 'getLyrics', 'getLyricText', 'getLrc', 'lyric'];
      for (var f1 = 0; f1 < fnNames.length && !lyricFn; f1++) {
        if (typeof exp[fnNames[f1]] === 'function') lyricFn = exp[fnNames[f1]];
      }
      if (!lyricFn && exp.platform) {
        for (var f2 = 0; f2 < fnNames.length && !lyricFn; f2++) {
          if (typeof exp.platform[fnNames[f2]] === 'function') {
            lyricFn = exp.platform[fnNames[f2]].bind(exp.platform);
          }
        }
      }
      if (payload.action === 'lyricProbe') {
        done({ result: { plugin: !!lyricFn, lx: lxLyricHandlers.length > 0, sources: lxKeys }, lx: snapL });
        return;
      }
      if (!lyricFn && !lxLyricHandlers.length) {
        done({ error: '这个脚本没有歌词接口：既没有导出 getLyric，也没有注册 LX 的 lyric 请求', lx: snapL });
        return;
      }
      var lyricWork;
      if (lyricFn) {
        // 插件式：有 search 就先搜一条当 musicItem（很多插件要靠自家伙的 id），
        // 搜不到就直接把歌名/歌手塞进去再调 getLyric。
        var itemPromise = Promise.resolve(ariMusicInfo());
        if (searchFn && payload.keyword) {
          itemPromise = Promise.resolve()
            .then(function () { return searchFn(payload.keyword, 1, 'music'); })
            .then(function (r) {
              var list = normalizeList(r);
              return (list && list.length) ? list[0] : ariMusicInfo();
            })
            .catch(function () { return ariMusicInfo(); });
        }
        lyricWork = itemPromise.then(function (item) { return lyricFn(item); });
      } else {
        // 洛雪式：优先用 local 源（本地歌曲在 LX 协议里就走 local），
        // 其次用声明了 lyric 的源，最后退回第一个源。
        var chosen = '';
        var orderKeys = [];
        if (lxSources['local']) orderKeys.push('local');
        for (var oi = 0; oi < lxKeys.length; oi++) {
          if (lxKeys[oi] !== 'local') orderKeys.push(lxKeys[oi]);
        }
        for (var ci = 0; ci < orderKeys.length; ci++) {
          var meta = lxSources[orderKeys[ci]] || {};
          var acts = meta.actions || [];
          if (acts && acts.indexOf && acts.indexOf('lyric') >= 0) { chosen = orderKeys[ci]; break; }
        }
        if (!chosen) {
          for (var cj = 0; cj < orderKeys.length; cj++) {
            var meta2 = lxSources[orderKeys[cj]] || {};
            var acts2 = meta2.actions || [];
            if (!acts2 || !acts2.length) { chosen = orderKeys[cj]; break; }
          }
        }
        if (!chosen) chosen = orderKeys.length ? orderKeys[0] : 'local';
        var lyricSource = chosen;
        lyricWork = Promise.resolve().then(function () {
          return lxLyricHandlers[0]({
            source: lyricSource,
            action: 'lyric',
            info: { musicInfo: ariMusicInfo() }
          });
        });
      }
      Promise.resolve(lyricWork).then(function (res) {
        var norm = ariLyricOf(res);
        if (!norm) {
          done({ error: '插件没有返回歌词（可能没收录这首歌）', lx: lxSnapshot() });
          return;
        }
        done({
          result: {
            lyric: norm.lyric || '',
            tlyric: norm.tlyric || '',
            lxlyric: norm.lxlyric || '',
            kind: lyricFn ? 'plugin' : 'lx'
          },
          lx: lxSnapshot()
        });
      }).catch(function (e) {
        done({ error: '取歌词失败：' + msgOf(e), lx: lxSnapshot() });
      });
      return;
    }

    if (payload.action === 'musicUrl') {
      var handlers = lxHandlers[lx.EVENT_NAMES.request] || [];
      if (!handlers.length) {
        done({ error: '脚本没有注册 LX 的请求处理函数', lx: lxSnapshot() });
        return;
      }
      var info = payload.info || {};
      Promise.resolve()
        .then(function () { return handlers[0]({ source: info.source, action: 'musicUrl', info: info.info || {} }); })
        .then(function (url) { done({ result: url, lx: lxSnapshot() }); })
        .catch(function (e) { done({ error: '取播放地址失败：' + msgOf(e), lx: lxSnapshot() }); });
      return;
    }

    if (!searchFn) {
      var snap = lxSnapshot();
      if (snap.sources && Object.keys(snap.sources).length) {
        done({
          error: '该源是 LX 洛雪自定义源：按 LX 协议只提供播放地址解析（musicUrl），不含搜索接口。',
          lx: snap
        });
      } else {
        done({
          error: '脚本既没有导出 search 函数，也没有发送 LX 的 inited 事件（不是可用的音源脚本）',
          lx: snap
        });
      }
      return;
    }

    var out;
    try {
      out = searchFn(payload.keyword, 1, 'music');
    } catch (e) {
      done({ error: 'search 抛错：' + msgOf(e), lx: lxSnapshot() });
      return;
    }

    Promise.resolve(out).then(function (res) {
      var list = normalizeList(res);
      if (list === null) {
        done({ error: '脚本返回结构无法识别（不是歌曲列表）', lx: lxSnapshot() });
        return;
      }
      var limited = list.slice(0, payload.limit || 30);
      var jobs = limited.map(function (item) {
        if (!item || typeof item !== 'object') return null;
        if (urlOf(item) || !urlFn) return null;
        return Promise.resolve()
          .then(function () { return urlFn(item, payload.quality || 'standard', ''); })
          .then(function (r) {
            var u = typeof r === 'string' ? r : urlOf(r);
            if (u && /^https?:/i.test(u)) {
              item.url = u;
              if (r && typeof r === 'object' && r.headers && typeof r.headers === 'object') item.headers = r.headers;
            }
          })
          .catch(function () {});
      }).filter(function (x) { return !!x; });
      return Promise.all(jobs).then(function () {
        done({ result: limited, lx: lxSnapshot() });
      });
    }).catch(function (e) {
      done({ error: 'search 失败：' + msgOf(e), lx: lxSnapshot() });
    });
  };
})();
</script>
</body></html>
""".trimIndent()
}