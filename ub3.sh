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
        versionCode = 3
        versionName = "2.1"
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
    private lateinit var web: WebView
    private lateinit var urlBar: EditText
    private lateinit var counter: TextView

    private val hideAdsCss =
        "ins.adsbygoogle,.adsbygoogle,[id^='google_ads'],iframe[src*='doubleclick'],iframe[src*='googlesyndication']{display:none!important}"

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
                if (!request.isForMainFrame && isBlocked(request.url.host)) {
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
                counter.text = "\uD83D\uDEE1 0"
                if (url != null) urlBar.setText(url)
            }

            override fun onPageFinished(view: WebView, url: String?) {
                view.evaluateJavascript(
                    "(function(){var s=document.createElement('style');s.textContent=\"" +
                        hideAdsCss + "\";document.head.appendChild(s)})()", null
                )
            }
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
          mkdir -p app/src/main/assets bl
          curl -fsSL --retry 3 https://easylist.to/easylist/easylist.txt -o bl/easylist.txt || true
          curl -fsSL --retry 3 https://easylist.to/easylist/easyprivacy.txt -o bl/easyprivacy.txt || true
          curl -fsSL --retry 3 https://raw.githubusercontent.com/uBlockOrigin/uAssets/master/filters/filters.txt -o bl/ubo.txt || true
          curl -fsSL --retry 3 https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts -o bl/hosts || true
          {
            cat bl/easylist.txt bl/easyprivacy.txt bl/ubo.txt 2>/dev/null | grep -oP '^\|\|\K[a-z0-9.-]+(?=\^$)' || true
            grep -E '^0\.0\.0\.0 ' bl/hosts 2>/dev/null | awk '{print $2}' | grep -v '^0\.0\.0\.0$' || true
          } | sort -u > app/src/main/assets/blocklist.txt
          wc -l app/src/main/assets/blocklist.txt
          test -s app/src/main/assets/blocklist.txt
      - name: Compilar
        run: gradle assembleDebug --no-daemon
      - uses: actions/upload-artifact@v4
        with:
          name: ubrowser-apk
          path: app/build/outputs/apk/debug/app-debug.apk
EOF

printf "build/\n.gradle/\nbl/\napp/src/main/assets/blocklist.txt\n" > .gitignore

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
