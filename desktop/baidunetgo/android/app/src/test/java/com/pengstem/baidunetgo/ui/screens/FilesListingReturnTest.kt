package com.pengstem.baidunetgo.ui.screens

import android.app.Application
import android.content.Context
import android.graphics.Bitmap
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.hasScrollToIndexAction
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performScrollToIndex
import androidx.test.core.app.ApplicationProvider
import com.pengstem.baidunetgo.data.RemoteFile
import com.pengstem.baidunetgo.ui.AppUiState
import com.pengstem.baidunetgo.ui.AppViewModel
import com.pengstem.baidunetgo.ui.FilesUi
import com.pengstem.baidunetgo.ui.theme.BaiduNetGoTheme
import kotlin.math.abs
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * Regression test for returning from a subfolder to its parent: the restored
 * listing must lay the folder cards out once each, with the normal 6 dp gap
 * between them. A removed row that lingers as a disappearing layer would draw
 * its card/text under the parent's rows and show up inside those gaps.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [33], qualifiers = "w411dp-h891dp-xhdpi")
class FilesListingReturnTest {

    @get:Rule
    val compose = createComposeRule()

    private val context: Context = ApplicationProvider.getApplicationContext()

    /** Real ViewModel: the screen needs it for callbacks (never invoked here). */
    private val viewModel: AppViewModel by lazy {
        AppViewModel(ApplicationProvider.getApplicationContext<Application>())
    }

    private fun entry(name: String, dir: Boolean, size: Long, id: Long): RemoteFile =
        RemoteFile(
            name = name,
            isDir = dir,
            size = size,
            fsId = id,
            md5 = "",
            modified = 1_767_225_600L,
        )

    private fun rootEntries(): List<RemoteFile> = buildList {
        for (i in 1..5) add(entry("根文件夹 $i", dir = true, size = 0L, id = 1000L + i))
        // Extra rows keep the root list scrollable on this screen height so the
        // saved non-zero anchor exercises the restore path.
        for (i in 1..4) add(entry("归档目录 $i", dir = true, size = 0L, id = 1100L + i))
        add(entry("根清单.txt", dir = false, size = 1_300_000L, id = 1201L))
        add(entry("根记录.log", dir = false, size = 277_700L, id = 1202L))
        for (i in 1..3) {
            add(entry("归档文件 $i.bin", dir = false, size = 2_000_000L + i * 1024L, id = 1300L + i))
        }
    }

    private fun childEntries(): List<RemoteFile> = buildList {
        for (i in 1..8) add(entry("子目录文件夹 $i", dir = true, size = 0L, id = 2000L + i))
        add(entry("子目录独有 1.bin", dir = false, size = 1_300_000L, id = 2101L))
        add(entry("子目录独有 2.bin", dir = false, size = 277_700L, id = 2102L))
        add(entry("子目录独有 3.bin", dir = false, size = 2_000_000L, id = 2103L))
        add(entry("子目录独有 4.bin", dir = false, size = 1_500_000L, id = 2104L))
        add(entry("子目录独有 5.bin", dir = false, size = 1_600_000L, id = 2105L))
    }

    private fun rootState() = AppUiState(
        files = FilesUi(
            path = "/",
            stack = emptyList(),
            entries = rootEntries(),
            loaded = true,
        ),
    )

    private fun childState(loading: Boolean = false) = AppUiState(
        files = FilesUi(
            path = "/子目录",
            stack = listOf("/"),
            entries = if (loading) emptyList() else childEntries(),
            loading = loading,
            loaded = true,
        ),
    )

    private fun boundsOf(name: String): Rect =
        compose.onNodeWithText(name).fetchSemanticsNode().boundsInRoot

    @Test
    fun returningFromSubfolderKeepsFolderRowsSeparatedWithoutGhosts() {
        val state = mutableStateOf(rootState())
        var backgroundArgb = 0
        val density = context.resources.displayMetrics.density
        val expectedRowPitch = 68f * density // 62 dp row + 6 dp spacing
        val gapTolerance = 3f * density
        val sampleX = (49f * density).toInt() // centre of the 42 dp icon column

        fun assertGapIsBackground(
            bitmap: Bitmap,
            message: String,
            topName: String,
            bottomName: String,
        ) {
            val top = boundsOf(topName)
            val bottom = boundsOf(bottomName)
            val gapY = ((top.center.y + bottom.center.y) / 2f).toInt()
            val actual = bitmap.getPixel(sampleX, gapY)
            val dr = abs(((backgroundArgb shr 16) and 0xFF) - ((actual shr 16) and 0xFF))
            val dg = abs(((backgroundArgb shr 8) and 0xFF) - ((actual shr 8) and 0xFF))
            val db = abs((backgroundArgb and 0xFF) - (actual and 0xFF))
            val da = abs(((backgroundArgb ushr 24) and 0xFF) - ((actual ushr 24) and 0xFF))
            assertTrue(
                "$message: expected background #${"%08x".format(backgroundArgb)}, " +
                    "got #${"%08x".format(actual)} at ($sampleX, $gapY)",
                dr <= 2 && dg <= 2 && db <= 2 && da <= 2,
            )
        }

        compose.setContent {
            BaiduNetGoTheme(darkTheme = true, dynamicColor = false) {
                val background = MaterialTheme.colorScheme.surfaceContainer
                SideEffect { backgroundArgb = background.toArgb() }
                Surface(color = background, modifier = Modifier.fillMaxSize()) {
                    FilesScreen(state = state.value, vm = viewModel)
                }
            }
        }
        compose.waitForIdle()

        // Scroll the root away from the top; its anchor is recorded by the screen.
        compose.onNode(hasScrollToIndexAction()).performScrollToIndex(3)
        compose.mainClock.advanceTimeBy(100)
        compose.waitForIdle()

        // Open the subfolder through the loading placeholder, then scroll it too.
        state.value = childState(loading = true)
        compose.waitForIdle()
        state.value = childState(loading = false)
        compose.waitForIdle()
        compose.onNode(hasScrollToIndexAction()).performScrollToIndex(2)
        compose.mainClock.advanceTimeBy(100)
        compose.waitForIdle()

        // Go back to the root while the animation clock is still paused: this is
        // where the old item animations used to freeze under the restored list.
        compose.mainClock.autoAdvance = false
        state.value = rootState()
        repeat(4) { compose.mainClock.advanceTimeByFrame() }
        compose.mainClock.advanceTimeBy(2_000)
        compose.mainClock.autoAdvance = true
        compose.waitForIdle()

        // The root is restored to the saved anchor (index 3), so folders 3-5
        // are on screen.
        compose.onNodeWithText("根文件夹 3").assertExists()
        compose.onNodeWithText("根文件夹 4").assertExists()
        compose.onNodeWithText("根文件夹 5").assertExists()

        val restoredBitmap = compose.onRoot().captureToImage().asAndroidBitmap()
        assertGapIsBackground(restoredBitmap, "restored gap 3-4", "根文件夹 3", "根文件夹 4")
        assertGapIsBackground(restoredBitmap, "restored gap 4-5", "根文件夹 4", "根文件夹 5")

        // Child-only rows must not be part of the root listing.
        compose.onNodeWithText("子目录独有 1.bin").assertDoesNotExist()
        compose.onNodeWithText("子目录文件夹 1").assertDoesNotExist()

        // Scroll to the top and check every folder row's geometry and gaps.
        compose.onNode(hasScrollToIndexAction()).performScrollToIndex(0)
        compose.waitForIdle()

        val names = (1..5).map { "根文件夹 $it" }
        val bounds = names.map(::boundsOf)
        for (i in 0 until bounds.lastIndex) {
            val current = bounds[i]
            val next = bounds[i + 1]
            assertTrue(
                "${names[i]} and ${names[i + 1]} overlap vertically: $current vs $next",
                current.bottom <= next.top,
            )
            val pitch = next.center.y - current.center.y
            assertTrue(
                "${names[i]} -> ${names[i + 1]} pitch $pitch px, expected ~$expectedRowPitch px",
                abs(pitch - expectedRowPitch) <= gapTolerance,
            )
        }

        val topBitmap = compose.onRoot().captureToImage().asAndroidBitmap()
        for (i in 0 until names.lastIndex) {
            assertGapIsBackground(
                topBitmap,
                "top gap ${names[i]}-${names[i + 1]}",
                names[i],
                names[i + 1],
            )
        }

        val firstRowMidY = bounds[0].center.y.toInt()
        val cardPixel = topBitmap.getPixel(sampleX, firstRowMidY)
        assertTrue(
            "icon column sample should be inside the card, not the page background",
            cardPixel != backgroundArgb,
        )
    }
}
