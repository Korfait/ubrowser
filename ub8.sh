#!/data/data/com.termux/files/usr/bin/bash
set -e
command -v termux-wake-lock >/dev/null 2>&1 && termux-wake-lock || true

cd ~/ubrowser
mkdir -p app/src/main/java/com/example/ubrowser .github/workflows
rm -rf app/src/main/assets/ubo

cat > settings.gradle.kts <<'EOF'
pluginManagement { repositories { google(); mavenCentral(); gradlePluginPortal() } }
dependencyResolutionManagement {
    repositories { google(); mavenCentral() }
}
rootProject.name = "UBrowser"
include(":app")
EOF

cat > build.gradle.kts <<'EOF'
plugins {
    id("com.android.application") version "8.13.0" apply false
    id("org.jetbrains.kotlin.android") version "2.0.21" apply false
}
EOF

cat > gradle.properties <<'EOF'
org.gradle.jvmargs=-Xmx3g
android.useAndroidX=true
EOF

cat > app/build.gradle.kts <<'EOF'
plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}
android {
    namespace = "com.example.ubrowser"
    compileSdk = 36
    defaultConfig {
        applicationId = "com.example.ubrowser"
        minSdk = 24
        targetSdk = 34
        versionCode = 8
        versionName = "2.6"
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
}
EOF

cat > app/src/main/AndroidManifest.xml <<'EOF'
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <uses-permission android:name="android.permission.INTERNET"/>
    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>
    <uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE" android:maxSdkVersion="28"/>
    <application
        android:label="UBrowser"
        android:usesCleartextTraffic="true"
        android:hardwareAccelerated="true"
        android:theme="@android:style/Theme.Material.Light.NoActionBar">
        <activity
            android:name=".MainActivity"
            android:exported="true"
            android:configChanges="orientation|screenSize|keyboardHidden">
            <intent-filter>
                <action android:name="android.intent.action.MAIN"/>
                <category android:name="android.intent.category.LAUNCHER"/>
            </intent-filter>
        </activity>
    </application>
</manifest>
EOF

cat > app/src/main/java/com/example/ubrowser/MainActivity.kt <<'EOF'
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
EOF

cat > filtros.py <<'EOF'
import re, urllib.request

U = "https://raw.githubusercontent.com/uBlockOrigin/uAssets/master/filters/"
urls = [U + n + ".txt" for n in ("filters", "privacy", "badware", "quick-fixes", "unbreak")]
urls += ["https://easylist.to/easylist/easylist.txt",
         "https://easylist.to/easylist/easyprivacy.txt",
         "https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts"]

block, allow, hide, unhide = set(), set(), set(), set()
net = re.compile(r"^(@@)?\|\|([a-z0-9.-]+)\^(\$(third-party|3p))?$")
for url in urls:
    try:
        text = urllib.request.urlopen(url, timeout=60).read().decode("utf-8", "ignore")
    except Exception as e:
        print("No se pudo bajar", url, e)
        continue
    for line in text.splitlines():
        line = line.strip()
        m = net.match(line)
        if line.startswith("0.0.0.0 "):
            h = line.split()[1]
            if h != "0.0.0.0":
                block.add(h)
        elif m:
            (allow if m.group(1) else block).add(m.group(2))
        elif not line.startswith("!") and ("##" in line or "#@#" in line):
            sep = "#@#" if "#@#" in line else "##"
            doms, sel = line.split(sep, 1)
            if sel.startswith(("+js", "^")) or any(x in sel for x in ("{", "}", ":has-text", ":style", ":xpath", ":upward", ":remove", ":matches-", ":-abp", ":contains", ":watch-attr", ":min-text", ":others")):
                continue
            if sep == "#@#":
                unhide.add(sel)
                continue
            for d in doms.split(","):
                if not d.startswith("~") and "*" not in d:
                    hide.add((d, sel))

assert block, "lista vacia"
with open("app/src/main/assets/blocklist.txt", "w") as f:
    f.write("\n".join(sorted(block - allow)))
with open("app/src/main/assets/cosmetic.txt", "w") as f:
    f.write("\n".join(d + "\t" + s for d, s in sorted(hide) if s not in unhide))
print(len(block - allow), "dominios,", len(hide), "reglas de ocultar")
EOF

cat > .github/workflows/build.yml <<'EOF'
name: build
on:
  push:
  workflow_dispatch:
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-java@v4
        with:
          distribution: temurin
          java-version: 17
      - uses: gradle/actions/setup-gradle@v4
        with:
          gradle-version: "8.13"
      - name: Generar lista de bloqueo con filtros de uBlock
        run: |
          mkdir -p app/src/main/assets
          python3 filtros.py
      - name: Compilar
        run: gradle assembleDebug --no-daemon
      - uses: actions/upload-artifact@v4
        with:
          name: ubrowser-apk
          path: app/build/outputs/apk/debug/app-debug.apk
EOF

printf "build/\n.gradle/\nbl/\napp/src/main/assets/blocklist.txt\napp/src/main/assets/cosmetic.txt\n" > .gitignore

git add -A
git commit -qm "UBrowser WebView con bloqueador" || true
git push -q

SHA=$(git rev-parse HEAD)
echo "Esperando que GitHub arranque la compilación..."
RUN=""
until [ -n "$RUN" ]; do
  RUN=$(gh run list --commit "$SHA" --json databaseId -q '.[0].databaseId' 2>/dev/null || true)
  [ -n "$RUN" ] || sleep 5
done
echo "Run: $RUN"

until [ "$(gh run view $RUN --json status -q .status 2>/dev/null)" = completed ]; do
  echo "compilando..."; sleep 15
done

C=$(gh run view $RUN --json conclusion -q .conclusion)
echo "Resultado: $C"
if [ "$C" != "success" ]; then
  echo "Fallo. Pasame esto:"
  echo "gh run view $RUN --log-failed | tail -25 | cut -c 40-300"
  exit 1
fi

rm -rf ~/apk
for i in 1 2 3 4 5; do
  timeout 120 gh run download "$RUN" -n ubrowser-apk -D ~/apk && break
  echo "reintento $i..."; sleep 3
done
cp ~/apk/app-debug.apk ~/storage/downloads/ubrowser.apk
echo "LISTO: Descargas/ubrowser.apk"
