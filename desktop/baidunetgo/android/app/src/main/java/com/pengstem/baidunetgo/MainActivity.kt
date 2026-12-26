@file:OptIn(ExperimentalMaterial3ExpressiveApi::class)

package com.pengstem.baidunetgo

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.pengstem.baidunetgo.data.ThemeMode
import com.pengstem.baidunetgo.ui.AppUiState
import com.pengstem.baidunetgo.ui.AppViewModel
import com.pengstem.baidunetgo.ui.BaiduNetGoApp
import com.pengstem.baidunetgo.ui.SessionState
import com.pengstem.baidunetgo.ui.SnackbarMessages
import com.pengstem.baidunetgo.ui.components.ExpressiveSnackBarHost
import com.pengstem.baidunetgo.ui.screens.SignInScreen
import com.pengstem.baidunetgo.ui.theme.BaiduNetGoTheme

/**
 * Single-activity host. Everything is Compose; the activity owns the theme
 * (derived from the persisted settings) and runtime permission prompts.
 */
class MainActivity : ComponentActivity() {

    /**
     * Owned by the activity rather than by the composition, so the
     * onResume/onPause forwarding below reaches the same instance the UI uses.
     */
    private val appViewModel: AppViewModel by viewModels()

    override fun onResume() {
        super.onResume()
        // A backup run may only pop the 备份冲突 dialog (and the automatic
        // launch backup may only start) while the app is on screen.
        appViewModel.setUiVisible(true)
    }

    override fun onPause() {
        appViewModel.setUiVisible(false)
        super.onPause()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            val vm: AppViewModel = appViewModel
            val state by vm.uiState.collectAsStateWithLifecycle()

            val systemDark = isSystemInDarkTheme()
            val darkTheme = when (state.settings.theme) {
                ThemeMode.System -> systemDark
                ThemeMode.Light -> false
                ThemeMode.Dark -> true
            }

            BaiduNetGoTheme(
                darkTheme = darkTheme,
                accentColor = state.settings.accentColor,
            ) {
                val snackbarHostState = remember { SnackbarHostState() }
                SnackbarMessages(vm = vm, hostState = snackbarHostState)
                NotificationPermissionEffect(state = state, vm = vm)

                when {
                    state.booting -> BootScreen()
                    state.session is SessionState.SignedOut -> SignInRoute(
                        state = state,
                        vm = vm,
                        snackbarHostState = snackbarHostState,
                    )

                    else -> BaiduNetGoApp(
                        state = state,
                        vm = vm,
                        snackbarHostState = snackbarHostState,
                    )
                }
            }
        }
    }
}

@Composable
private fun SignInRoute(
    state: AppUiState,
    vm: AppViewModel,
    snackbarHostState: SnackbarHostState,
) {
    Scaffold(
        containerColor = MaterialTheme.colorScheme.surfaceContainer,
        snackbarHost = { ExpressiveSnackBarHost(hostState = snackbarHostState) },
    ) { innerPadding ->
        SignInScreen(
            state = state.signIn,
            onScreenVisible = vm::startQrLogin,
            onScreenHidden = vm::stopQrLogin,
            onRefreshQr = vm::startQrLogin,
            onCookieLogin = vm::loginWithCookies,
            onCookieStringLogin = vm::loginWithCookie,
            modifier = Modifier.padding(innerPadding),
        )
    }
}

@Composable
private fun BootScreen() {
    Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            LoadingIndicator()
            Text(
                text = stringResource(R.string.app_name),
                style = MaterialTheme.typography.titleMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

/**
 * Asks for POST_NOTIFICATIONS once, after the first successful sign-in, so the
 * backup progress notification can be shown. Nothing blocks on the answer.
 */
@Composable
private fun NotificationPermissionEffect(state: AppUiState, vm: AppViewModel) {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
    val context = LocalContext.current
    val launcher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { vm.markNotificationAsked() }

    LaunchedEffect(state.session, state.settings.notificationAsked) {
        if (state.session !is SessionState.SignedIn) return@LaunchedEffect
        if (state.settings.notificationAsked) return@LaunchedEffect
        val granted = ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.POST_NOTIFICATIONS,
        ) == PackageManager.PERMISSION_GRANTED
        if (granted) {
            vm.markNotificationAsked()
        } else {
            launcher.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
    }
}
