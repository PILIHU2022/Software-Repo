@file:OptIn(ExperimentalMaterial3ExpressiveApi::class)

package com.pengstem.baidunetgo.ui.screens

import android.app.Activity
import android.content.Intent
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.toShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.WebLoginActivity
import com.pengstem.baidunetgo.ui.QrPhase
import com.pengstem.baidunetgo.ui.components.ExpressiveDialog
import com.pengstem.baidunetgo.ui.components.TonalCard
import com.pengstem.baidunetgo.ui.SignInUi
import com.pengstem.baidunetgo.ui.icons.MageIcons

/**
 * 登录 screen: QR code from the Go core with a two-second poll while the
 * screen is visible, the in-app WebView 手机号登录 ([WebLoginActivity]) and the
 * BDUSS/STOKEN cookie fallback.
 *
 * The WebView returns the whole cookie header as an activity result; it is
 * passed to [onCookieStringLogin] unchanged (the Go core accepts a full cookie
 * header, including the extra cookies a browser login sets). The manual cookie
 * dialog still calls [onCookieLogin] with the BDUSS/STOKEN pair.
 *
 * Polling lives in the ViewModel; this screen only says when it is visible via
 * [onScreenVisible] / [onScreenHidden], so leaving the composable stops the
 * network polling immediately.
 */
@Composable
fun SignInScreen(
    state: SignInUi,
    onScreenVisible: () -> Unit,
    onScreenHidden: () -> Unit,
    onRefreshQr: () -> Unit,
    onCookieLogin: (String, String) -> Unit,
    onCookieStringLogin: (String) -> Unit = {},
    modifier: Modifier = Modifier,
) {
    var showCookieDialog by rememberSaveable { mutableStateOf(false) }
    var webLoginError by rememberSaveable { mutableStateOf<String?>(null) }
    val context = LocalContext.current
    val resources = LocalResources.current
    val webLoginLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.StartActivityForResult(),
    ) { result ->
        if (result.resultCode == Activity.RESULT_OK) {
            // The WebView returns the full Cookie header; the Go core parses
            // BDUSS/STOKEN and keeps the remaining cookies too.
            val cookie = result.data?.getStringExtra(WebLoginActivity.EXTRA_COOKIE).orEmpty()
            when {
                cookie.isBlank() -> {
                    webLoginError = resources.getString(R.string.signin_web_no_cookie)
                }

                !cookie.contains("BDUSS=") -> {
                    webLoginError = resources.getString(R.string.signin_web_no_bduss)
                }

                else -> {
                    webLoginError = null
                    onCookieStringLogin(cookie)
                }
            }
        }
        // RESULT_CANCELED (user backed out of the login page) is not an error.
    }

    LaunchedEffect(Unit) { onScreenVisible() }
    DisposableEffect(Unit) {
        onDispose { onScreenHidden() }
    }

    Box(
        modifier = modifier
            .fillMaxSize()
            .background(MaterialTheme.colorScheme.surfaceContainer)
            .windowInsetsPadding(WindowInsets.safeDrawing),
        contentAlignment = Alignment.Center,
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 24.dp, vertical = 32.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Spacer(Modifier.height(8.dp))
            Surface(
                // Expressive Material shape token for the brand mark, converted
                // with the official `toShape()` helper.
                shape = MaterialShapes.Cookie12Sided.toShape(),
                color = MaterialTheme.colorScheme.primaryContainer,
                modifier = Modifier.size(72.dp),
            ) {
                Box(contentAlignment = Alignment.Center) {
                    Icon(
                        painter = painterResource(MageIcons.Box),
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.primary,
                        modifier = Modifier.size(36.dp),
                    )
                }
            }
            Text(
                text = stringResource(R.string.signin_title),
                style = MaterialTheme.typography.headlineSmall,
                fontWeight = FontWeight.SemiBold,
            )
            Text(
                text = stringResource(R.string.signin_subtitle),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.Center,
            )

            TonalCard(modifier = Modifier.fillMaxWidth()) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(20.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(14.dp),
                ) {
                    QrCodeArea(state = state, onRefreshQr = onRefreshQr)
                    SignInStatus(state = state)
                    state.error?.let { error ->
                        Text(
                            text = error,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.error,
                            textAlign = TextAlign.Center,
                        )
                    }
                }
            }

            if (state.phase == QrPhase.Expired) {
                Button(onClick = onRefreshQr) { Text(stringResource(R.string.signin_refresh)) }
            }

            Button(
                onClick = {
                    webLoginError = null
                    webLoginLauncher.launch(Intent(context, WebLoginActivity::class.java))
                },
            ) {
                Icon(
                    painter = painterResource(MageIcons.Phone),
                    contentDescription = null,
                    modifier = Modifier.size(18.dp),
                )
                Spacer(Modifier.width(8.dp))
                Text(stringResource(R.string.signin_phone_login))
            }

            OutlinedButton(onClick = { showCookieDialog = true }) {
                Text(stringResource(R.string.signin_cookie))
            }

            webLoginError?.let { message ->
                Text(
                    text = message,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.error,
                    textAlign = TextAlign.Center,
                )
            }

            Text(
                text = stringResource(R.string.signin_security_note),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.Center,
                modifier = Modifier.padding(horizontal = 8.dp),
            )
        }
    }

    if (showCookieDialog) {
        CookieLoginDialog(
            loading = state.loading,
            error = state.error,
            onDismiss = { showCookieDialog = false },
            onSubmit = { bduss, stoken ->
                onCookieLogin(bduss, stoken)
            },
        )
    }
}

@Composable
private fun QrCodeArea(state: SignInUi, onRefreshQr: () -> Unit) {
    Box(
        modifier = Modifier
            .size(248.dp)
            .clip(RoundedCornerShape(20.dp))
            .background(Color.White),
        contentAlignment = Alignment.Center,
    ) {
        when {
            state.qr != null -> Image(
                bitmap = state.qr,
                contentDescription = stringResource(R.string.signin_qr_desc),
                contentScale = ContentScale.Fit,
                modifier = Modifier
                    .fillMaxSize()
                    .padding(10.dp),
            )

            state.loading -> LoadingIndicator(
                modifier = Modifier.size(48.dp),
                color = MaterialTheme.colorScheme.primary,
            )
            else -> Icon(
                painter = painterResource(MageIcons.QrCode),
                contentDescription = null,
                tint = Color(0xFF8F9099),
                modifier = Modifier.size(64.dp),
            )
        }
        AnimatedVisibility(
            visible = state.phase == QrPhase.Expired,
            enter = fadeIn(tween(durationMillis = 160)),
            exit = fadeOut(tween(durationMillis = 120)),
        ) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(Color.Black.copy(alpha = 0.55f))
                    .clickable(onClick = onRefreshQr),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = stringResource(R.string.signin_refresh),
                    style = MaterialTheme.typography.titleMedium,
                    color = Color.White,
                )
            }
        }
    }
}

@Composable
private fun SignInStatus(state: SignInUi) {
    val (icon, text, tint) = when (state.phase) {
        QrPhase.Waiting -> Triple(
            MageIcons.QrCode,
            stringResource(R.string.signin_state_waiting),
            MaterialTheme.colorScheme.onSurfaceVariant,
        )

        QrPhase.Scanned -> Triple(
            MageIcons.CheckCircle,
            stringResource(R.string.signin_state_scanned),
            MaterialTheme.colorScheme.primary,
        )

        QrPhase.Confirmed -> Triple(
            MageIcons.CheckCircle,
            stringResource(R.string.signin_state_confirmed),
            MaterialTheme.colorScheme.primary,
        )

        QrPhase.Expired -> Triple(
            MageIcons.ExclamationCircle,
            stringResource(R.string.signin_state_expired),
            MaterialTheme.colorScheme.error,
        )

        QrPhase.Error -> Triple(
            MageIcons.ExclamationCircle,
            state.error ?: stringResource(R.string.error_offline),
            MaterialTheme.colorScheme.error,
        )

        QrPhase.Idle -> Triple(
            MageIcons.QrCode,
            stringResource(R.string.signin_loading),
            MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Icon(painter = painterResource(icon), contentDescription = null, tint = tint, modifier = Modifier.size(18.dp))
        Text(text = text, style = MaterialTheme.typography.bodyMedium, color = tint)
    }
}

@Composable
private fun CookieLoginDialog(
    loading: Boolean,
    error: String?,
    onDismiss: () -> Unit,
    onSubmit: (String, String) -> Unit,
) {
    var bduss by rememberSaveable { mutableStateOf("") }
    var stoken by rememberSaveable { mutableStateOf("") }
    val valid = bduss.isNotBlank() && stoken.isNotBlank()
    ExpressiveDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.signin_cookie_title)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(
                    text = stringResource(R.string.signin_cookie_desc),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                OutlinedTextField(
                    value = bduss,
                    onValueChange = { bduss = it },
                    singleLine = true,
                    label = { Text(stringResource(R.string.signin_bduss)) },
                    visualTransformation = PasswordVisualTransformation(),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
                )
                OutlinedTextField(
                    value = stoken,
                    onValueChange = { stoken = it },
                    singleLine = true,
                    label = { Text(stringResource(R.string.signin_stoken)) },
                    visualTransformation = PasswordVisualTransformation(),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
                )
                if (loading) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        LoadingIndicator(modifier = Modifier.size(16.dp))
                        Text(stringResource(R.string.signin_logging_in), style = MaterialTheme.typography.bodySmall)
                    }
                }
                if (error != null) {
                    Text(
                        text = error,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error,
                    )
                }
            }
        },
        confirmButton = {
            TextButton(
                enabled = valid && !loading,
                onClick = {
                    onSubmit(bduss.trim(), stoken.trim())
                    onDismiss()
                },
            ) {
                Text(stringResource(R.string.signin_cookie))
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_cancel)) }
        },
    )
}
