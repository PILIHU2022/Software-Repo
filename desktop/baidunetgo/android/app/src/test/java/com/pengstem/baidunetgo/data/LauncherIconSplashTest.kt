package com.pengstem.baidunetgo.data

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.VectorDrawable
import androidx.core.content.ContextCompat
import androidx.test.core.app.ApplicationProvider
import com.pengstem.baidunetgo.R
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33])
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class LauncherIconSplashTest {

    private val context: Context
        get() = ApplicationProvider.getApplicationContext()

    @Test
    fun enumSplashThemeAndIconMappingsMatchLauncherChoices() {
        assertEquals(
            mapOf(
                LauncherIcon.Classic to (R.style.Theme_BaiduNetGo_Splash_Classic to R.drawable.ic_splash_classic),
                LauncherIcon.International to (R.style.Theme_BaiduNetGo_Splash_International to R.drawable.ic_splash_intl),
                LauncherIcon.Svip to (R.style.Theme_BaiduNetGo_Splash_Svip to R.drawable.ic_splash_svip),
                LauncherIcon.NewYear to (R.style.Theme_BaiduNetGo_Splash_NewYear to R.drawable.ic_splash_op),
                LauncherIcon.Original to (R.style.Theme_BaiduNetGo_Splash_Original to R.drawable.ic_splash_original),
            ),
            LauncherIcon.entries.associateWith { it.splashThemeRes to it.splashIconRes },
        )
        assertEquals(5, LauncherIcon.entries.map { it.splashThemeRes }.toSet().size)
        assertEquals(5, LauncherIcon.entries.map { it.splashIconRes }.toSet().size)
    }

    @Test
    fun splashDrawablesArePlainVectorsThatRenderWithoutCrashing() {
        for (icon in LauncherIcon.entries) {
            val drawable = ContextCompat.getDrawable(context, icon.splashIconRes)
            assertTrue("$icon splash icon must be a plain VectorDrawable", drawable is VectorDrawable)
            // AdaptiveForegroundDrawable in AOSP draws the vector into ~1.5x its
            // 160dp bounds; verify a 240x240 render produces non-empty art so we
            // never ship an invisible or corrupt vector on the splash screen.
            val bmp = Bitmap.createBitmap(240, 240, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bmp)
            drawable!!.setBounds(0, 0, 240, 240)
            drawable.draw(canvas)
            var nonZeroAlpha = 0
            for (y in 0 until 240 step 4) {
                for (x in 0 until 240 step 4) {
                    if ((bmp.getPixel(x, y) ushr 24) != 0) nonZeroAlpha++
                }
            }
            assertTrue("$icon splash vector drew non-empty pixels", nonZeroAlpha > 50)
        }
    }
}
