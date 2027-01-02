package com.pengstem.baidunetgo.ui

import android.app.Application
import androidx.compose.material3.SnackbarHostState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeUp
import androidx.test.core.app.ApplicationProvider
import com.pengstem.baidunetgo.data.RemoteFile
import com.pengstem.baidunetgo.ui.theme.BaiduNetGoTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * Regression tests for the 文件 page position when going back up a directory.
 *
 * The scroll-memory feature records each directory's scroll anchor and restores
 * it on return. The bug these tests pin down: when the child folder never got
 * to bind its listing (still loading, empty, or failed), the parent's anchor
 * was overwritten with the loading placeholder's clamped (0, 0), so 返回上一级
 * jumped to the top instead of the position the user left. The same state also
 * has to survive the bottom-bar 文件 tab being tapped (it is a no-op for the
 * current tab), tab switches, refreshes, and item keys reused across folders.
 *
 * The shell is the real [BaiduNetGoApp] with the real files state: entering a
 * folder, going back and refreshing are exactly the state transitions
 * AppViewModel performs; only the network is skipped by driving the state.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [33], qualifiers = "w411dp-h891dp-xhdpi")
class FilesScrollRestoreTest {

    @get:Rule
    val compose = createComposeRule()

    private val viewModel: AppViewModel by lazy {
        AppViewModel(ApplicationProvider.getApplicationContext<Application>())
    }

    private val rootEntries: List<RemoteFile> = buildList {
        (1..20).forEach { i ->
            add(dir("Dir " + i.toString().padStart(2, '0'), 1000L + i))
        }
        (1..5).forEach { i ->
            add(file("File " + i.toString().padStart(2, '0'), 1100L + i))
        }
    }

    private val childEntries: List<RemoteFile> = buildList {
        (1..5).forEach { i ->
            add(dir("Kid " + i.toString().padStart(2, '0'), 2000L + i))
        }
        (1..2).forEach { i ->
            add(file("KFile " + i.toString().padStart(2, '0'), 2100L + i))
        }
    }

    private val longChildEntries: List<RemoteFile> =
        (1..20).map { i -> dir("Kid " + i.toString().padStart(2, '0'), 3000L + i) }

    private var state by mutableStateOf(rootState())

    private fun dir(name: String, fsId: Long) = RemoteFile(
        name = name,
        isDir = true,
        size = 0L,
        fsId = fsId,
        md5 = "",
        modified = 0L,
    )

    private fun file(name: String, fsId: Long) = RemoteFile(
        name = name,
        isDir = false,
        size = 1_024L,
        fsId = fsId,
        md5 = "",
        modified = 0L,
    )

    private fun rootState() = stateAt("/", emptyList(), rootEntries)

    private fun stateAt(
        path: String,
        stack: List<String>,
        entries: List<RemoteFile>,
        loading: Boolean = false,
        error: String? = null,
    ) = AppUiState(
        booting = false,
        files = FilesUi(
            path = path,
            stack = stack,
            entries = entries,
            loading = loading,
            loaded = true,
            error = error,
        ),
    )

    private fun mount() {
        compose.setContent {
            BaiduNetGoTheme(darkTheme = false, dynamicColor = false) {
                BaiduNetGoApp(
                    state = state,
                    vm = viewModel,
                    snackbarHostState = SnackbarHostState(),
                )
            }
        }
        compose.waitForIdle()
    }

    private fun settle() {
        compose.mainClock.advanceTimeBy(1_500)
        compose.waitForIdle()
    }

    /** The rows of the 文件 listing that are actually laid out, top first. */
    private fun visibleRows(): List<Pair<String, Float>> {
        val out = mutableListOf<Pair<String, Float>>()
        fun walk(node: SemanticsNode) {
            val texts = node.config.getOrNull(SemanticsProperties.Text)?.map { it.text }.orEmpty()
            val bounds = node.boundsInRoot
            if (bounds.width > 0f && bounds.height > 0f) {
                texts.filter { ROW_NAME.matches(it) }.forEach { out += it to bounds.top }
            }
            node.children.forEach(::walk)
        }
        walk(compose.onRoot(useUnmergedTree = true).fetchSemanticsNode())
        return out.sortedBy { it.second }
    }

    private fun topRow(): String? = visibleRows().firstOrNull()?.first

    private fun scrollListUp() {
        compose.onRoot().performTouchInput {
            swipeUp(startY = centerY + 450f, endY = centerY - 450f, durationMillis = 400)
        }
        settle()
    }

    private fun tapBottomTab(label: String) {
        compose.onNode(hasText(label).and(hasClickAction())).performClick()
        settle()
    }

    /** Scrolls root once and returns the top row the user is looking at. */
    private fun scrollRootToAnchor(): String {
        mount()
        scrollListUp()
        val anchor = topRow()
        assertNotNull("the root listing must show rows after scrolling", anchor)
        assertNotEquals("the swipe must actually move the list", "Dir 01", anchor)
        return anchor!!
    }

    @Test
    fun returningFromLoadedChild_restoresParentPosition() {
        val anchor = scrollRootToAnchor()

        state = stateAt("/Kid", listOf("/"), childEntries)
        settle()
        assertEquals("Kid 01", topRow())

        // Tapping the already-selected 文件 tab is a no-op and must not reset
        // the listing or the remembered parent anchor.
        repeat(5) { tapBottomTab("文件") }
        assertEquals("Kid 01", topRow())

        state = rootState()
        settle()
        assertEquals(anchor, topRow())
    }

    @Test
    fun returningWhileChildIsStillLoading_restoresParentPosition() {
        val anchor = scrollRootToAnchor()

        // AppViewModel keeps the old entries in state while the new folder
        // loads and only flags loading; the page shows the loading placeholder.
        state = stateAt("/Kid", listOf("/"), rootEntries, loading = true)
        settle()
        assertTrue("the loading placeholder must hide the rows", visibleRows().isEmpty())

        state = rootState()
        settle()
        assertEquals(anchor, topRow())
    }

    @Test
    fun returningFromEmptyChild_restoresParentPosition() {
        val anchor = scrollRootToAnchor()

        state = stateAt("/Empty", listOf("/"), emptyList())
        settle()
        assertTrue("an empty folder shows no rows", visibleRows().isEmpty())

        state = rootState()
        settle()
        assertEquals(anchor, topRow())
    }

    @Test
    fun returningFromFailedChild_restoresParentPosition() {
        val anchor = scrollRootToAnchor()

        state = stateAt("/Broken", listOf("/"), rootEntries, error = "网络错误")
        settle()
        assertTrue("a failed folder shows no rows", visibleRows().isEmpty())

        state = rootState()
        settle()
        assertEquals(anchor, topRow())
    }

    @Test
    fun childLoadingThenLoadedThenBack_restoresParentPosition() {
        val anchor = scrollRootToAnchor()

        state = stateAt("/Kid", listOf("/"), rootEntries, loading = true)
        settle()
        state = stateAt("/Kid", listOf("/"), childEntries)
        settle()
        assertEquals("Kid 01", topRow())

        state = rootState()
        settle()
        assertEquals(anchor, topRow())
    }

    @Test
    fun scrollingChild_doesNotOverwriteParentAnchor_andReenterRestoresChild() {
        val anchor = scrollRootToAnchor()

        state = stateAt("/Kid", listOf("/"), longChildEntries, loading = true)
        settle()
        state = stateAt("/Kid", listOf("/"), longChildEntries)
        settle()
        scrollListUp()
        val childAnchor = topRow()
        assertNotNull(childAnchor)
        assertNotEquals("the child listing must scroll too", "Kid 01", childAnchor)

        state = rootState()
        settle()
        assertEquals(anchor, topRow())

        state = stateAt("/Kid", listOf("/"), longChildEntries)
        settle()
        assertEquals(childAnchor, topRow())
    }

    @Test
    fun tabSwitchWhileInChild_keepsChildAndParentPositions() {
        val anchor = scrollRootToAnchor()

        state = stateAt("/Kid", listOf("/"), childEntries)
        settle()
        tapBottomTab("工具箱")
        tapBottomTab("文件")
        assertEquals("Kid 01", topRow())

        state = rootState()
        settle()
        assertEquals(anchor, topRow())
    }

    @Test
    fun refreshAfterReturn_preservesRestoredPosition() {
        val anchor = scrollRootToAnchor()

        state = stateAt("/Kid", listOf("/"), rootEntries, loading = true)
        settle()
        state = rootState()
        settle()
        assertEquals(anchor, topRow())

        // A refresh reloads the same directory: loading stays false while
        // refreshing is true, then the listing arrives again. The position the
        // parent was restored to must not move.
        state = state.copy(files = state.files.copy(refreshing = true))
        settle()
        state = state.copy(
            files = state.files.copy(refreshing = false, entries = rootEntries.toList()),
        )
        settle()
        assertEquals(anchor, topRow())
    }

    @Test
    fun childWithTheSameItemKeys_doesNotShiftParentOrChildPosition() {
        val anchor = scrollRootToAnchor()

        // The child listing reuses the exact entries (same keys) of the parent:
        // LazyList would normally carry the first visible item's position over
        // by key when the dataset swaps. The page must still open the child at
        // its top and return the parent to the position it left.
        state = stateAt("/Clone", listOf("/"), rootEntries)
        settle()
        assertEquals("Dir 01", topRow())

        state = rootState()
        settle()
        assertEquals(anchor, topRow())

        state = stateAt("/Clone", listOf("/"), rootEntries)
        settle()
        assertEquals("Dir 01", topRow())
    }

    private companion object {
        /** Names in these fixtures: "Dir 07", "File 03", "Kid 12", ... */
        val ROW_NAME = Regex("^(Dir|File|Kid|KFile) \\d{2}$")
    }
}
