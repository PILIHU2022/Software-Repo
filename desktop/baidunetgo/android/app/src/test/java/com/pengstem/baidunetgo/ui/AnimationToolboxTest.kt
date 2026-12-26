package com.pengstem.baidunetgo.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.test.assertHasClickAction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.pengstem.baidunetgo.ui.components.FloatingNavigationBar
import com.pengstem.baidunetgo.ui.components.NavigationIndicatorTestTag
import com.pengstem.baidunetgo.ui.components.bottomBarDestinations
import com.pengstem.baidunetgo.ui.components.bottomBarSlot
import com.pengstem.baidunetgo.ui.components.navIndicatorOffset
import com.pengstem.baidunetgo.ui.navigation.BaiduNetGoDestination
import com.pengstem.baidunetgo.ui.screens.ToolboxScreen
import com.pengstem.baidunetgo.ui.theme.BaiduNetGoTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * Covers the two small motion additions: the floating bar's shared selected
 * pill (which now slides instead of only cross-fading) and the toolbox's
 * animated card wrapper, which must keep the cards clickable and in place.
 *
 * The pill is laid out as a real node so its bounds can be compared with the
 * selected item's bounds; the press scale and entrance fade use a
 * `graphicsLayer`, which keeps layout hit-testing and bounds untouched, so
 * these tests verify the stable geometry and interactions around them.
 *
 * Robolectric does not drive Compose's animation clock by itself; each
 * animation is settled with [settle] before bounds are read.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [33], qualifiers = "w411dp-h891dp-xhdpi")
class AnimationToolboxTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    fun bottomBarKeepsOnlyTopLevelDestinationsAndMapsSecondaryOnesToToolbox() {
        assertEquals(
            listOf(
                BaiduNetGoDestination.Files,
                BaiduNetGoDestination.Transfer,
                BaiduNetGoDestination.Toolbox,
                BaiduNetGoDestination.Settings,
            ),
            bottomBarDestinations,
        )
        assertEquals(2, bottomBarSlot(BaiduNetGoDestination.Backup, bottomBarDestinations))
        assertEquals(2, bottomBarSlot(BaiduNetGoDestination.Dedup, bottomBarDestinations))
        assertEquals(3, bottomBarSlot(BaiduNetGoDestination.Settings, bottomBarDestinations))
    }

    @Test
    fun pillOffsetIsTheSlotTimesOneItemPlusOneGap() {
        assertEquals(0f, navIndicatorOffset(0f, 80.dp, 4.dp).value, 0.001f)
        assertEquals(84f, navIndicatorOffset(1f, 80.dp, 4.dp).value, 0.001f)
        assertEquals(42f, navIndicatorOffset(0.5f, 80.dp, 4.dp).value, 0.001f)
        // RTL mirroring belongs to Modifier.offset (it places the pill
        // relative to the start), so the geometry stays a positive distance;
        // pillFollowsTheReversedItemOrderInRtl checks the rendered result.
    }

    @Test
    fun pillSlidesToTheClickedTabAndStaysInTheLabelArea() {
        var selected by mutableStateOf(BaiduNetGoDestination.Files)
        compose.setContent {
            BaiduNetGoTheme(darkTheme = false, dynamicColor = false) {
                FloatingNavigationBar(
                    selected = selected,
                    onSelected = { selected = it },
                )
            }
        }
        settle()

        val files = itemBounds("文件")
        val before = pillBounds()
        assertSameBounds(files, before)
        compose.onNodeWithText("文件").assertIsSelected()

        compose.onNodeWithText("传输").assertHasClickAction().performClick()
        settle()

        val transfer = itemBounds("传输")
        val after = pillBounds()
        assertSameBounds(transfer, after)
        assertTrue(
            "the pill should travel to the next slot, not just recolor",
            after.left > before.left,
        )
        // The items themselves do not resize or move while the pill slides:
        // only the pill's horizontal position changed.
        assertEquals(files.top, transfer.top, 1f)
        assertEquals(files.height, transfer.height, 1f)
        compose.onNodeWithText("传输").assertIsSelected()
        compose.onNodeWithText("文件").assertIsNotSelected()
    }

    @Test
    fun backupAndDedupHighlightToolboxInTheBar() {
        var selected by mutableStateOf(BaiduNetGoDestination.Backup)
        compose.setContent {
            BaiduNetGoTheme(darkTheme = false, dynamicColor = false) {
                FloatingNavigationBar(
                    selected = selected,
                    onSelected = { selected = it },
                )
            }
        }
        settle()

        assertSameBounds(itemBounds("工具箱"), pillBounds())
        compose.onNodeWithText("工具箱").assertIsSelected()
        compose.onNodeWithText("文件").assertIsNotSelected()
        // The secondary destinations are reached through 工具箱, not the bar.
        compose.onNodeWithText("备份").assertDoesNotExist()
        compose.onNodeWithText("查重").assertDoesNotExist()

        compose.runOnIdle { selected = BaiduNetGoDestination.Dedup }
        settle()
        assertSameBounds(itemBounds("工具箱"), pillBounds())
        compose.onNodeWithText("工具箱").assertIsSelected()
    }

    @Test
    fun pillMatchesItemsOnANarrowPhone() {
        assertPillMatchesItemsOnWidth(360)
    }

    @Test
    @Config(sdk = [33], qualifiers = "w480dp-h891dp-xhdpi")
    fun pillMatchesItemsOnAWidePhone() {
        assertPillMatchesItemsOnWidth(430)
    }

    @Test
    fun pillStillMatchesTheSelectedItemWhenFontScaleIsLarger() {
        var selected by mutableStateOf(BaiduNetGoDestination.Files)
        compose.setContent {
            val density = LocalDensity.current
            CompositionLocalProvider(
                LocalDensity provides Density(density = density.density, fontScale = 1.3f),
            ) {
                BaiduNetGoTheme(darkTheme = false, dynamicColor = false) {
                    FloatingNavigationBar(
                        selected = selected,
                        onSelected = { selected = it },
                    )
                }
            }
        }
        settle()

        compose.onNodeWithText("传输").performClick()
        settle()
        // The row grows with the larger label text; the pill, measured from
        // the row's bounds, must grow with it rather than clip or float.
        assertSameBounds(itemBounds("传输"), pillBounds())
    }

    @Test
    fun pillFollowsTheReversedItemOrderInRtl() {
        var selected by mutableStateOf(BaiduNetGoDestination.Files)
        compose.setContent {
            CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
                BaiduNetGoTheme(darkTheme = false, dynamicColor = false) {
                    FloatingNavigationBar(
                        selected = selected,
                        onSelected = { selected = it },
                    )
                }
            }
        }
        settle()

        val files = itemBounds("文件")
        val transfer = itemBounds("传输")
        assertTrue("the first bar item should be at the right in RTL", files.left > transfer.left)
        val before = pillBounds()
        assertSameBounds(files, before)

        compose.onNodeWithText("传输").performClick()
        settle()
        val after = pillBounds()
        assertSameBounds(transfer, after)
        // A manual sign flip on top of Modifier.offset's own RTL mirroring
        // would send the pill to the right; it must follow the item left.
        assertTrue("the pill should move left with the item in RTL", after.left < before.left)
    }

    @Test
    fun pillRetargetsFromItsCurrentPositionWhenTabsChangeQuickly() {
        var selected by mutableStateOf(BaiduNetGoDestination.Files)
        compose.mainClock.autoAdvance = false
        compose.setContent {
            BaiduNetGoTheme(darkTheme = false, dynamicColor = false) {
                FloatingNavigationBar(
                    selected = selected,
                    onSelected = { selected = it },
                )
            }
        }
        compose.mainClock.advanceTimeBy(1_000)

        // Jump around mid-flight; the spring must retarget from wherever the
        // pill currently is instead of finishing the old slide first.
        compose.runOnIdle { selected = BaiduNetGoDestination.Transfer }
        compose.mainClock.advanceTimeBy(48)
        compose.runOnIdle { selected = BaiduNetGoDestination.Settings }
        compose.mainClock.advanceTimeBy(48)
        compose.runOnIdle { selected = BaiduNetGoDestination.Toolbox }
        compose.mainClock.advanceTimeBy(1_000)
        compose.mainClock.autoAdvance = true
        compose.waitForIdle()

        assertSameBounds(itemBounds("工具箱"), pillBounds())
    }

    @Test
    fun toolboxCardsAndRowsStayClickableThroughTheAnimatedWrapper() {
        var opened: BaiduNetGoDestination? = null
        var listLayout by mutableStateOf(false)
        compose.setContent {
            BaiduNetGoTheme(darkTheme = false, dynamicColor = false) {
                ToolboxScreen(
                    state = AppUiState(),
                    listLayout = listLayout,
                    query = "",
                    onQueryChange = {},
                    onOpen = { opened = it },
                )
            }
        }
        settle()

        // The grid card is a clickable Card now rather than a TonalCard, so
        // its text node must still merge into a button that opens 查重.
        compose.onNodeWithText("查重").assertIsDisplayed().performClick()
        compose.waitForIdle()
        compose.runOnIdle { assertEquals(BaiduNetGoDestination.Dedup, opened) }

        opened = null
        compose.runOnIdle { listLayout = true }
        settle()
        compose.onNodeWithText("备份").assertIsDisplayed().performClick()
        compose.waitForIdle()
        compose.runOnIdle { assertEquals(BaiduNetGoDestination.Backup, opened) }
    }

    @Test
    fun toolboxOpensTheNewGoCoreTools() {
        var opened: BaiduNetGoDestination? = null
        compose.setContent {
            BaiduNetGoTheme(darkTheme = false, dynamicColor = false) {
                ToolboxScreen(
                    state = AppUiState(),
                    listLayout = false,
                    query = "",
                    onQueryChange = {},
                    onOpen = { opened = it },
                )
            }
        }
        settle()

        compose.onNodeWithText("回收站").assertIsDisplayed().performClick()
        compose.waitForIdle()
        compose.runOnIdle { assertEquals(BaiduNetGoDestination.Recycle, opened) }

        opened = null
        compose.onNodeWithText("打开分享链接").assertIsDisplayed().performClick()
        compose.waitForIdle()
        compose.runOnIdle { assertEquals(BaiduNetGoDestination.ShareOpen, opened) }
    }

    // ---------------------------------------------------------------- helpers

    /** Sets the bar to [width] dp, selects 设置 and checks the pill follows. */
    private fun assertPillMatchesItemsOnWidth(width: Int) {
        var selected by mutableStateOf(BaiduNetGoDestination.Files)
        compose.setContent {
            BaiduNetGoTheme(darkTheme = false, dynamicColor = false) {
                Box(Modifier.width(width.dp)) {
                    FloatingNavigationBar(
                        selected = selected,
                        onSelected = { selected = it },
                    )
                }
            }
        }
        settle()
        assertSameBounds(itemBounds("文件"), pillBounds())

        compose.onNodeWithText("传输").performClick()
        settle()
        assertSameBounds(itemBounds("传输"), pillBounds())

        compose.onNodeWithText("设置").performClick()
        settle()
        assertSameBounds(itemBounds("设置"), pillBounds())
    }

    private fun settle() {
        compose.waitForIdle()
        compose.mainClock.advanceTimeBy(1_000)
        compose.waitForIdle()
    }

    /** Bounds of a bar item's merged clickable node (its full slot). */
    private fun itemBounds(label: String): Rect =
        compose.onNodeWithText(label)
            .assertHasClickAction()
            .fetchSemanticsNode()
            .boundsInRoot

    private fun pillBounds(): Rect =
        compose.onNodeWithTag(NavigationIndicatorTestTag)
            .fetchSemanticsNode()
            .boundsInRoot

    private fun assertSameBounds(expected: Rect, actual: Rect) {
        // Weight-width rounding may differ from the Dp maths by a pixel at
        // some widths/densities; 2 px at xhdpi is 1 dp and invisible.
        assertEquals("left", expected.left, actual.left, 2f)
        assertEquals("top", expected.top, actual.top, 2f)
        assertEquals("right", expected.right, actual.right, 2f)
        assertEquals("bottom", expected.bottom, actual.bottom, 2f)
    }
}
