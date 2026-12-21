package com.example.ubrowser

import android.app.Activity
import android.os.Bundle
import android.text.InputType
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.LinearLayout
import org.mozilla.geckoview.GeckoRuntime
import org.mozilla.geckoview.GeckoSession
import org.mozilla.geckoview.GeckoView

class MainActivity : Activity() {
    companion object { var runtime: GeckoRuntime? = null }
    private lateinit var session: GeckoSession
    private var canGoBack = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val geckoView = GeckoView(this)
        val urlBar = EditText(this).apply {
            hint = "Buscar o escribir URL"
            setSingleLine()
            imeOptions = EditorInfo.IME_ACTION_GO
            inputType = InputType.TYPE_TEXT_VARIATION_URI
        }
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            addView(urlBar, LinearLayout.LayoutParams(-1, -2))
            addView(geckoView, LinearLayout.LayoutParams(-1, 0, 1f))
        }
        setContentView(root)

        if (runtime == null) {
            runtime = GeckoRuntime.create(applicationContext)
            runtime!!.webExtensionController.ensureBuiltIn(
                "resource://android/assets/ubo/", "uBlock0@raymondhill.net"
            )
        }

        session = GeckoSession()
        session.navigationDelegate = object : GeckoSession.NavigationDelegate {
            override fun onCanGoBack(session: GeckoSession, canGoBack: Boolean) {
                this@MainActivity.canGoBack = canGoBack
            }
        }
        session.open(runtime!!)
        geckoView.setSession(session)
        session.loadUri("https://duckduckgo.com")

        urlBar.setOnEditorActionListener { v, _, _ ->
            val t = v.text.toString().trim()
            val url = when {
                t.startsWith("http://") || t.startsWith("https://") -> t
                t.contains(".") && !t.contains(" ") -> "https://$t"
                else -> "https://duckduckgo.com/?q=" + java.net.URLEncoder.encode(t, "UTF-8")
            }
            session.loadUri(url)
            true
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        if (canGoBack) session.goBack() else super.onBackPressed()
    }
}
