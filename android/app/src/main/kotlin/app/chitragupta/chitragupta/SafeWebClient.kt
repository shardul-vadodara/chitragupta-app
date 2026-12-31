package app.chitragupta.chitragupta

import android.graphics.Bitmap
import android.net.http.SslError
import android.os.Build
import android.webkit.HttpAuthHandler
import android.webkit.RenderProcessGoneDetail
import android.webkit.SslErrorHandler
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.annotation.RequiresApi

/**
 * Android closes the whole app when a web page runs out of memory or crashes,
 * unless its client says otherwise. The plugin's client does not, so this one
 * goes around it, and passes on what the plugin listens for.
 */
@RequiresApi(Build.VERSION_CODES.O)
class SafeWebClient private constructor(private val inner: WebViewClient, private var onGone: (() -> Unit)?) : WebViewClient() {
    companion object {
        fun guard(view: WebView, onGone: () -> Unit) {
            view.webViewClient = SafeWebClient(view.webViewClient, onGone)
        }
    }

    override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
        onGone?.invoke()
        onGone = null
        return true
    }

    override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) = inner.onPageStarted(view, url, favicon)
    override fun onPageFinished(view: WebView, url: String) = inner.onPageFinished(view, url)
    override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = inner.shouldOverrideUrlLoading(view, request)
    override fun doUpdateVisitedHistory(view: WebView, url: String, isReload: Boolean) = inner.doUpdateVisitedHistory(view, url, isReload)
    override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) = inner.onReceivedError(view, request, error)
    override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, response: WebResourceResponse) = inner.onReceivedHttpError(view, request, response)
    override fun onReceivedHttpAuthRequest(view: WebView, handler: HttpAuthHandler, host: String, realm: String) = inner.onReceivedHttpAuthRequest(view, handler, host, realm)
    override fun onReceivedSslError(view: WebView, handler: SslErrorHandler, error: SslError) = inner.onReceivedSslError(view, handler, error)
}
