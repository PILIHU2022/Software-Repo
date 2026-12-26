@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)

package com.pengstem.baidunetgo

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import android.os.Bundle
import android.webkit.CookieManager
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import com.pengstem.baidunetgo.ui.icons.MageIcons
import com.pengstem.baidunetgo.ui.theme.BaiduNetGoTheme

/**
 * 手机号登录：内嵌百度官方登录页，登录成功后把 WebView 的 Cookie 交回给
 * [MainActivity]/SignInScreen，由 Go 核心的 `/api/login/cookie` 完成登录。
 *
 * 短信验证码、密码登录、滑块和设备验证都由百度官方页面自己处理，这里只负责
 * 承载网页、接受第三方 Cookie（pan.baidu.com 的登录依赖 passport.baidu.com
 * 的 Cookie），以及在检测到 BDUSS+STOKEN 或用户点「已登录，读取 Cookie」时
 * 读取 Cookie 并返回。
 *
 * 结果通过 `setResult(RESULT_OK, Intent().putExtra(EXTRA_COOKIE, cookie))` 返回；
 * 用户按返回键离开是 `RESULT_CANCELED`，调用方不当作错误。
 */
class WebLoginActivity : ComponentActivity() {

    private var webView: WebView? = null

    /** Stored as Compose state so the bottom panel can show load progress / errors. */
    private var pageUrl by mutableStateOf("")
    private var loading by mutableStateOf(true)
    private var errorText by mutableStateOf<String?>(null)
    private var finished = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            BaiduNetGoTheme(darkTheme = isSystemInDarkTheme()) {
                WebLoginScreen(
                    loading = loading,
                    pageUrl = pageUrl,
                    errorText = errorText,
                    onBack = ::goBackOrFinish,
                    onRefresh = ::reloadPage,
                    onReadCookie = ::readCookieAndFinish,
                    webViewFactory = { context -> createWebView(context) },
                    onRelease = ::releaseWebView,
                )
            }
        }
    }

    override fun onDestroy() {
        // The composition normally releases the WebView through the
        // DisposableEffect below; this covers an activity torn down before the
        // view hierarchy is disposed.
        releaseWebView()
        super.onDestroy()
    }

    private fun goBackOrFinish() {
        val web = webView
        if (web != null && web.canGoBack()) web.goBack() else finish()
    }

    private fun reloadPage() {
        errorText = null
        val web = webView
        if (web == null) {
            // The AndroidView factory has not run yet; the initial load is
            // already on its way, so there is nothing to reload.
            return
        }
        web.reload()
    }

    /** Manual path: read whatever is in the cookie jar and require a BDUSS. */
    private fun readCookieAndFinish() {
        if (finished) return
        val cookie = readBaiduCookies()
        when {
            cookie.isBlank() -> errorText = getString(R.string.signin_web_no_cookie)
            !cookie.contains(BDUSS) -> errorText = getString(R.string.signin_web_no_bduss)
            else -> finishWithCookie(cookie)
        }
    }

    /**
     * Automatic path: once the netdisk page is reached with both BDUSS and
     * STOKEN in the jar, return the whole cookie header. Only called for
     * pan.baidu.com itself — passport.baidu.com login pages may carry the
     * netdisk URL in their query string, which would otherwise look like the
     * logged-in page.
     */
    private fun tryAutoFinish(url: String?) {
        if (finished || url.isNullOrBlank()) return
        val host = runCatching { Uri.parse(url).host }.getOrNull().orEmpty()
        if (host != PAN_HOST && !host.endsWith(".$PAN_HOST")) return
        val cookie = readBaiduCookies()
        if (cookie.contains(BDUSS) && cookie.contains(STOKEN)) {
            finishWithCookie(cookie)
        }
    }

    /**
     * Merges the cookies of the netdisk host and the shared `.baidu.com`
     * domain. Cookies are deduplicated by name so a host cookie wins over a
     * domain cookie with the same name.
     */
    private fun readBaiduCookies(): String {
        val manager = CookieManager.getInstance()
        val byName = LinkedHashMap<String, String>()
        for (url in COOKIE_URLS) {
            val raw = runCatching { manager.getCookie(url) }.getOrNull().orEmpty()
            for (part in raw.split(';')) {
                val item = part.trim()
                if (item.isEmpty()) continue
                val name = item.substringBefore('=', "")
                if (name.isEmpty() || byName.containsKey(name)) continue
                byName[name] = item
            }
        }
        return byName.values.joinToString("; ")
    }

    private fun finishWithCookie(cookie: String) {
        if (finished) return
        finished = true
        errorText = null
        // The login cookies are worth keeping for the next WebView login.
        runCatching { CookieManager.getInstance().flush() }
        setResult(RESULT_OK, Intent().putExtra(EXTRA_COOKIE, cookie))
        finish()
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun createWebView(context: Context): WebView {
        val web = WebView(context)
        webView = web
        val settings = web.settings
        settings.javaScriptEnabled = true
        settings.domStorageEnabled = true
        settings.databaseEnabled = true
        settings.mediaPlaybackRequiresUserGesture = false
        settings.loadWithOverviewMode = true
        settings.useWideViewPort = true
        // Same desktop-class mobile UA the Flutter client used, so Baidu's
        // login page serves the same flow as before.
        settings.userAgentString = USER_AGENT
        CookieManager.getInstance().apply {
            setAcceptCookie(true)
            setAcceptThirdPartyCookies(web, true)
        }
        web.webViewClient = object : WebViewClient() {
            override fun onPageStarted(view: WebView?, url: String?, favicon: Bitmap?) {
                super.onPageStarted(view, url, favicon)
                loading = true
                errorText = null
                if (!url.isNullOrBlank()) pageUrl = url
            }

            override fun onPageFinished(view: WebView?, url: String?) {
                super.onPageFinished(view, url)
                loading = false
                if (!url.isNullOrBlank()) pageUrl = url
                tryAutoFinish(url)
            }

            override fun onReceivedError(
                view: WebView?,
                request: WebResourceRequest?,
                error: WebResourceError?,
            ) {
                super.onReceivedError(view, request, error)
                if (request?.isForMainFrame != true) return
                loading = false
                errorText = getString(
                    R.string.signin_web_error,
                    error?.description?.toString()?.takeIf { it.isNotBlank() }
                        ?: getString(R.string.error_offline),
                )
            }

            override fun onReceivedHttpError(
                view: WebView?,
                request: WebResourceRequest?,
                errorResponse: WebResourceResponse?,
            ) {
                super.onReceivedHttpError(view, request, errorResponse)
                if (request?.isForMainFrame != true) return
                loading = false
                errorText = getString(
                    R.string.signin_web_error,
                    "HTTP ${errorResponse?.statusCode ?: 0}",
                )
            }
        }
        web.loadUrl(START_URL)
        return web
    }

    /** Stops the page and destroys the WebView exactly once. */
    private fun releaseWebView() {
        val web = webView ?: return
        webView = null
        runCatching { web.stopLoading() }
        // Detach the client first so a pending callback cannot touch the
        // activity after the WebView has been destroyed.
        web.webViewClient = WebViewClient()
        web.removeAllViews()
        web.destroy()
    }

    companion object {
        /** Result extra carrying the full `Cookie` header from the WebView. */
        const val EXTRA_COOKIE = "cookie"

        private const val START_URL = "https://pan.baidu.com/"
        private const val PAN_HOST = "pan.baidu.com"
        private const val BDUSS = "BDUSS="
        private const val STOKEN = "STOKEN="
        private const val USER_AGENT =
            "Mozilla/5.0 (Linux; Android 14; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) " +
                "Chrome/130.0.0.0 Mobile Safari/537.36"

        /** Netdisk host first (host cookies win), then the shared `.baidu.com` cookies. */
        private val COOKIE_URLS = listOf(
            "https://pan.baidu.com",
            "https://baidu.com",
            "https://www.baidu.com",
        )
    }
}

@Composable
private fun WebLoginScreen(
    loading: Boolean,
    pageUrl: String,
    errorText: String?,
    onBack: () -> Unit,
    onRefresh: () -> Unit,
    onReadCookie: () -> Unit,
    webViewFactory: (Context) -> WebView,
    onRelease: () -> Unit,
) {
    BackHandler(onBack = onBack)
    DisposableEffect(Unit) {
        onDispose { onRelease() }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = {
                    Text(
                        text = stringResource(R.string.signin_web_title),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(
                            painter = painterResource(MageIcons.ArrowLeft),
                            contentDescription = stringResource(R.string.signin_web_back),
                        )
                    }
                },
                actions = {
                    IconButton(onClick = onRefresh) {
                        Icon(
                            painter = painterResource(MageIcons.Refresh),
                            contentDescription = stringResource(R.string.signin_web_refresh),
                        )
                    }
                },
                colors = TopAppBarDefaults.topAppBarColors(
                    containerColor = MaterialTheme.colorScheme.surfaceContainer,
                ),
            )
        },
    ) { innerPadding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(innerPadding)
                .imePadding(),
        ) {
            Box(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth(),
            ) {
                AndroidView(
                    modifier = Modifier.fillMaxSize(),
                    factory = { context -> webViewFactory(context) },
                )
            }
            Surface(
                color = MaterialTheme.colorScheme.surfaceContainer,
                tonalElevation = 3.dp,
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 12.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    if (loading) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            LoadingIndicator(modifier = Modifier.size(16.dp))
                            Text(
                                text = stringResource(R.string.signin_web_loading),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                    errorText?.let { message ->
                        Text(
                            text = message,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.error,
                        )
                    }
                    if (pageUrl.isNotBlank()) {
                        Text(
                            text = pageUrl,
                            style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    Text(
                        text = stringResource(R.string.signin_web_hint),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    FilledTonalButton(
                        onClick = onReadCookie,
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Text(stringResource(R.string.signin_web_read_cookie))
                    }
                }
            }
        }
    }
}
