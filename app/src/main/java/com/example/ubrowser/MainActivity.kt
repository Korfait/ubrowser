package com.example.ubrowser

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.graphics.Bitmap
import android.os.Bundle
import android.text.InputType
import android.view.inputmethod.EditorInfo
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView
import java.io.ByteArrayInputStream
import java.util.concurrent.atomic.AtomicInteger

class MainActivity : Activity() {

    @Volatile private var blocked: HashSet<String> = HashSet()
    private val count = AtomicInteger(0)
    @Volatile private var cosmetic: Map<String, List<String>> = emptyMap()
    @Volatile private var pageHost = ""
    private lateinit var web: WebView
    private lateinit var urlBar: EditText
    private lateinit var counter: TextView

    private val fakeGeo =
        "(function(){if(window.__geo||!navigator.geolocation)return;window.__geo=1;" +
        "function p(){return{coords:{latitude:-48.8767,longitude:-123.3933,accuracy:20,altitude:null,altitudeAccuracy:null,heading:null,speed:null},timestamp:Date.now()}}" +
        "var g=Geolocation.prototype;" +
        "g.getCurrentPosition=function(ok){setTimeout(function(){ok(p())},100)};" +
        "g.watchPosition=function(ok){setTimeout(function(){ok(p())},100);return 1};" +
        "g.clearWatch=function(){}})()"

    private val hideAdsCss =
        "ins.adsbygoogle,.adsbygoogle,[id^='google_ads'],iframe[src*='doubleclick'],iframe[src*='googlesyndication']{display:none!important}"

    private fun site(host: String) = host.split(".").takeLast(2).joinToString(".")

    private fun cssFor(host: String): String {
        val rules = ArrayList<String>(cosmetic[""] ?: emptyList())
        var h = host
        while (h.contains(".")) {
            cosmetic[h]?.let { rules.addAll(it) }
            h = h.substringAfter(".")
        }
        return rules.joinToString("") { "$it{display:none!important}" }
    }

    private fun isBlocked(host: String?): Boolean {
        var h = host ?: return false
        val set = blocked
        while (true) {
            if (set.contains(h)) return true
            val i = h.indexOf('.')
            if (i < 0 || h.indexOf('.', i + 1) < 0) return false
            h = h.substring(i + 1)
        }
    }

    private val appHosts = mapOf(
        "youtube.com" to "com.google.android.youtube",
        "youtu.be" to "com.google.android.youtube",
        "facebook.com" to "com.facebook.katana",
        "fb.watch" to "com.facebook.katana",
        "instagram.com" to "com.instagram.android",
        "tiktok.com" to "com.zhiliaoapp.musically",
        "wa.me" to "com.whatsapp",
        "twitter.com" to "com.twitter.android",
        "x.com" to "com.twitter.android"
    )

    private fun launch(intent: Intent): Boolean =
        try {
            startActivity(intent)
            true
        } catch (e: Exception) {
            false
        }

    private fun openInApp(url: String): Boolean {
        val uri = Uri.parse(url)
        val scheme = uri.scheme ?: return false
        if (scheme == "http" || scheme == "https") {
            val host = uri.host ?: return false
            val pkg = appHosts.entries.firstOrNull {
                host == it.key || host.endsWith("." + it.key)
            }?.value ?: return false
            return launch(Intent(Intent.ACTION_VIEW, uri).setPackage(pkg))
        }
        if (scheme == "intent") {
            val i = try {
                Intent.parseUri(url, Intent.URI_INTENT_SCHEME)
            } catch (e: Exception) {
                return true
            }
            i.addCategory(Intent.CATEGORY_BROWSABLE)
            i.component = null
            i.selector = null
            if (!launch(i)) {
                val back = i.getStringExtra("browser_fallback_url")
                if (back != null && (back.startsWith("https://") || back.startsWith("http://"))) web.loadUrl(back)
            }
            return true
        }
        if (scheme in listOf("about", "data", "blob", "javascript", "file", "content")) return false
        launch(Intent(Intent.ACTION_VIEW, uri))
        return true
    }

    private fun toast(msg: String) =
        android.widget.Toast.makeText(this, msg, android.widget.Toast.LENGTH_LONG).show()

    private fun download(url: String, userAgent: String, disposition: String?, mime: String?) {
        if (!url.startsWith("http://") && !url.startsWith("https://")) {
            toast("Este tipo de descarga (blob/data) no se puede")
            return
        }
        if (android.os.Build.VERSION.SDK_INT < 29 &&
            checkSelfPermission("android.permission.WRITE_EXTERNAL_STORAGE") != android.content.pm.PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf("android.permission.WRITE_EXTERNAL_STORAGE"), 1)
            toast("Da el permiso y vuelve a tocar descargar")
            return
        }
        try {
            val name = android.webkit.URLUtil.guessFileName(url, disposition, mime)
            val req = android.app.DownloadManager.Request(Uri.parse(url))
                .setTitle(name)
                .setMimeType(mime)
                .addRequestHeader("User-Agent", userAgent)
                .setNotificationVisibility(android.app.DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED)
                .setDestinationInExternalPublicDir(android.os.Environment.DIRECTORY_DOWNLOADS, name)
            android.webkit.CookieManager.getInstance().getCookie(url)?.let { req.addRequestHeader("Cookie", it) }
            (getSystemService(DOWNLOAD_SERVICE) as android.app.DownloadManager).enqueue(req)
            toast("Descargando $name")
        } catch (e: Exception) {
            toast("No se pudo descargar")
        }
    }

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        Thread {
            try {
                val s = HashSet<String>(200000)
                assets.open("blocklist.txt").bufferedReader().useLines { lines ->
                    lines.forEach { l ->
                        val t = l.trim()
                        if (t.isNotEmpty()) s.add(t)
                    }
                }
                blocked = s
                cosmetic = assets.open("cosmetic.txt").bufferedReader().useLines { lines ->
                    lines.map { it.split("\t", limit = 2) }
                        .filter { it.size == 2 }
                        .groupBy({ it[0] }, { it[1] })
                }
            } catch (e: Exception) {
            }
        }.start()

        urlBar = EditText(this).apply {
            hint = "Buscar o escribir URL"
            setSingleLine()
            imeOptions = EditorInfo.IME_ACTION_GO
            inputType = InputType.TYPE_TEXT_VARIATION_URI
        }
        counter = TextView(this).apply {
            text = "\uD83D\uDEE1 0"
            setPadding(16, 0, 16, 0)
        }
        val bar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = android.view.Gravity.CENTER_VERTICAL
            addView(urlBar, LinearLayout.LayoutParams(0, -2, 1f))
            addView(counter, LinearLayout.LayoutParams(-2, -2))
        }

        web = WebView(this)
        web.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            builtInZoomControls = true
            displayZoomControls = false
        }
        web.webViewClient = object : WebViewClient() {
            override fun shouldInterceptRequest(
                view: WebView,
                request: WebResourceRequest
            ): WebResourceResponse? {
                if (!request.isForMainFrame && isBlocked(request.url.host) && site(request.url.host ?: "") != site(pageHost)) {
                    val n = count.incrementAndGet()
                    runOnUiThread { counter.text = "\uD83D\uDEE1 $n" }
                    return WebResourceResponse("text/plain", "utf-8", ByteArrayInputStream(ByteArray(0)))
                }
                return super.shouldInterceptRequest(view, request)
            }

            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean =
                request.isForMainFrame && openInApp(request.url.toString())

            override fun onPageStarted(view: WebView, url: String?, favicon: Bitmap?) {
                count.set(0)
                pageHost = Uri.parse(url ?: "").host ?: ""
                counter.text = "\uD83D\uDEE1 0"
                if (url != null) urlBar.setText(url)
                view.evaluateJavascript(fakeGeo, null)
            }

            override fun onPageFinished(view: WebView, url: String?) {
                view.evaluateJavascript(fakeGeo, null)
                val css = org.json.JSONObject.quote(hideAdsCss + cssFor(pageHost))
                view.evaluateJavascript(
                    "(function(){var s=document.createElement('style');s.textContent=" + css + ";document.head.appendChild(s)})()", null
                )
            }
        }

        web.setDownloadListener { url, userAgent, disposition, mime, _ ->
            download(url, userAgent, disposition, mime)
        }

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            addView(bar, LinearLayout.LayoutParams(-1, -2))
            addView(web, LinearLayout.LayoutParams(-1, 0, 1f))
        }
        setContentView(root)

        urlBar.setOnEditorActionListener { v, _, _ ->
            val t = v.text.toString().trim()
            val url = when {
                t.startsWith("http://") || t.startsWith("https://") -> t
                t.contains(".") && !t.contains(" ") -> "https://$t"
                else -> "https://duckduckgo.com/?q=" + java.net.URLEncoder.encode(t, "UTF-8")
            }
            if (!openInApp(url)) web.loadUrl(url)
            true
        }

        web.loadUrl("https://duckduckgo.com")
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        if (web.canGoBack()) web.goBack() else super.onBackPressed()
    }
}
