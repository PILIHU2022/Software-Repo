package com.pengstem.baidunetgo.ui.screens

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertHasNoClickAction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import com.pengstem.baidunetgo.data.RemoteFile
import com.pengstem.baidunetgo.goapi.LocalDir
import com.pengstem.baidunetgo.goapi.LocalListing
import com.pengstem.baidunetgo.ui.theme.BaiduNetGoTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * 大窗口目录选择器（file picker）：右上角「使用此文件夹」、文件只读上下文、
 * 进入子目录确认当前路径与本机目录浏览。
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [33], qualifiers = "w1080dp-h1920dp")
class NetdiskDirPickerTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    fun normaliseNetdiskDirCollapsesSlashesAndRoots() {
        assertEquals("/", normaliseNetdiskDir(""))
        assertEquals("/", normaliseNetdiskDir("   "))
        assertEquals("/", normaliseNetdiskDir("///"))
        assertEquals("/a/b", normaliseNetdiskDir("a/b"))
        assertEquals("/a/b", normaliseNetdiskDir("/a//b/"))
        assertEquals("/我的网盘/备份", normaliseNetdiskDir("/我的网盘/备份"))
    }

    @Test
    fun parentNetdiskDirStopsAtRoot() {
        assertEquals("/", parentNetdiskDir("/"))
        assertEquals("/", parentNetdiskDir("/a"))
        assertEquals("/a", parentNetdiskDir("/a/b"))
        assertEquals("/a", parentNetdiskDir("/a/b/"))
    }

    @Test
    fun largeWindowShowsFilesAndTopRightConfirmUsesCurrentFolder() {
        val root = listOf(
            RemoteFile(
                name = "Docs",
                isDir = true,
                size = 0L,
                fsId = 1L,
                md5 = "",
                modified = 1L,
                path = "/Docs",
            ),
            RemoteFile(
                name = "readme.txt",
                isDir = false,
                size = 2048L,
                fsId = 2L,
                md5 = "",
                modified = 1L,
                path = "/readme.txt",
            ),
        )
        val docs = listOf(
            RemoteFile(
                name = "Sub",
                isDir = true,
                size = 0L,
                fsId = 3L,
                md5 = "",
                modified = 1L,
                path = "/Docs/Sub",
            ),
        )
        val listEntries: suspend (String) -> List<RemoteFile> = { dir ->
            when (normaliseNetdiskDir(dir)) {
                "/" -> root
                "/Docs" -> docs
                else -> emptyList()
            }
        }
        var confirmed: String? = null
        var dismissed = false
        var show by mutableStateOf(true)

        compose.setContent {
            BaiduNetGoTheme(darkTheme = true, dynamicColor = false) {
                if (show) {
                    NetdiskDirPickerDialog(
                        title = "移动到",
                        initialPath = "/",
                        listFolders = listEntries,
                        onConfirm = {
                            confirmed = it
                            show = false
                        },
                        onDismiss = {
                            dismissed = true
                            show = false
                        },
                        listEntries = listEntries,
                    )
                }
            }
        }
        compose.waitForIdle()
        compose.mainClock.advanceTimeBy(500L)
        compose.waitForIdle()

        val confirm = compose.onNodeWithText("使用此文件夹")
        confirm.assertIsDisplayed()
        compose.onAllNodesWithText("使用此文件夹").assertCountEquals(1)
        compose.onNodeWithText("Docs").assertIsDisplayed()
        compose.onNodeWithText("readme.txt").assertIsDisplayed()
        // 普通文件只作上下文：不可点击进入。
        compose.onNodeWithText("readme.txt").assertHasNoClickAction()

        // 「使用此文件夹」固定在窗口右上角（在列表内容上方、窗口右半侧）。
        val confirmBounds = confirm.fetchSemanticsNode().boundsInRoot
        val fileBounds = compose.onNodeWithText("readme.txt").fetchSemanticsNode().boundsInRoot
        val rootWidth = androidx.test.core.app.ApplicationProvider.getApplicationContext<android.app.Application>().resources.displayMetrics.widthPixels.toFloat()
        assertTrue("确认按钮应在窗口顶部区域", confirmBounds.top < fileBounds.top)
        assertTrue("确认按钮应在窗口右半侧", confirmBounds.center.x > rootWidth / 2f)

        compose.onNodeWithText("Docs").performClick()
        compose.waitForIdle()
        compose.mainClock.advanceTimeBy(500L)
        compose.waitForIdle()
        compose.onNodeWithText("Sub").assertIsDisplayed()

        confirm.performClick()
        compose.waitForIdle()
        assertEquals("/Docs", confirmed)
        assertFalse(dismissed)
        assertFalse(show)
        compose.onNodeWithText("使用此文件夹").assertDoesNotExist()
    }

    @Test
    fun localPickerListsFoldersAndFilesAndConfirmsCurrentPath() {
        val listLocal: suspend (String, Boolean) -> LocalListing = { path, _ ->
            when (path) {
                "" -> LocalListing(
                    path = "/home/u",
                    parent = "/home",
                    dirs = listOf(LocalDir(name = "projects", path = "/home/u/projects")),
                    files = listOf(LocalDir(name = "hello.txt", path = "/home/u/hello.txt")),
                    places = emptyList(),
                )

                "/home" -> LocalListing(
                    path = "/home",
                    parent = "/",
                    dirs = listOf(LocalDir(name = "u", path = "/home/u")),
                    files = emptyList(),
                    places = emptyList(),
                )

                "/home/u/projects" -> LocalListing(
                    path = "/home/u/projects",
                    parent = "/home/u",
                    dirs = emptyList(),
                    files = emptyList(),
                    places = emptyList(),
                )

                else -> error("unexpected path: $path")
            }
        }
        var confirmed: String? = null
        var show by mutableStateOf(true)

        compose.setContent {
            BaiduNetGoTheme(darkTheme = true, dynamicColor = false) {
                if (show) {
                    LocalDirPickerDialog(
                        title = "选择本机文件夹",
                        initialPath = "",
                        listLocal = listLocal,
                        onConfirm = {
                            confirmed = it
                            show = false
                        },
                        onDismiss = { show = false },
                    )
                }
            }
        }
        compose.waitForIdle()
        compose.mainClock.advanceTimeBy(500L)
        compose.waitForIdle()

        compose.onNodeWithText("使用此文件夹").assertIsDisplayed()
        compose.onNodeWithText("projects").assertIsDisplayed()
        compose.onNodeWithText("hello.txt").assertIsDisplayed()

        compose.onNodeWithText("projects").performClick()
        compose.waitForIdle()
        compose.mainClock.advanceTimeBy(500L)
        compose.waitForIdle()
        compose.onNodeWithText("/home/u/projects").assertIsDisplayed()

        compose.onNodeWithText("使用此文件夹").performClick()
        compose.waitForIdle()
        assertEquals("/home/u/projects", confirmed)
        assertFalse(show)
    }
}
