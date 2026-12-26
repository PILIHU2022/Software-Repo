package com.pengstem.baidunetgo.ui

import com.pengstem.baidunetgo.ui.components.BreadcrumbCrumb
import com.pengstem.baidunetgo.ui.components.netdiskAncestorStack
import com.pengstem.baidunetgo.ui.components.netdiskBreadcrumbs
import com.pengstem.baidunetgo.ui.components.normaliseNetdiskPath
import org.junit.Assert.assertEquals
import org.junit.Test

/** The pure path helpers behind the clickable netdisk breadcrumb. */
class NetdiskBreadcrumbTest {

    @Test
    fun blankAndRootNormaliseToRoot() {
        assertEquals("/", normaliseNetdiskPath(""))
        assertEquals("/", normaliseNetdiskPath("  "))
        assertEquals("/", normaliseNetdiskPath("/"))
        assertEquals("/Archives/Fonts", normaliseNetdiskPath("Archives//Fonts/"))
        assertEquals("/Archives", normaliseNetdiskPath(" /Archives/ "))
    }

    @Test
    fun rootIsOneNonNavigableStop() {
        assertEquals(
            listOf(BreadcrumbCrumb("我的网盘", "/")),
            netdiskBreadcrumbs("/", "我的网盘"),
        )
        assertEquals(
            listOf(BreadcrumbCrumb("我的网盘", "/")),
            netdiskBreadcrumbs("", "我的网盘"),
        )
    }

    @Test
    fun eachFolderBecomesAStopWithItsFullPath() {
        assertEquals(
            listOf(
                BreadcrumbCrumb("我的网盘", "/"),
                BreadcrumbCrumb("Archives", "/Archives"),
                BreadcrumbCrumb("Fonts", "/Archives/Fonts"),
            ),
            netdiskBreadcrumbs("/Archives/Fonts", "我的网盘"),
        )
        // Names with spaces and non-ASCII text stay whole; the separator is only "/".
        assertEquals(
            listOf(
                BreadcrumbCrumb("我的网盘", "/"),
                BreadcrumbCrumb("2026~2027数学建模论文", "/2026~2027数学建模论文"),
                BreadcrumbCrumb("a b", "/2026~2027数学建模论文/a b"),
            ),
            netdiskBreadcrumbs("2026~2027数学建模论文//a b/", "我的网盘"),
        )
    }

    @Test
    fun jumpingToAnAncestorRebuildsTheBackStackFromThePath() {
        assertEquals(emptyList<String>(), netdiskAncestorStack("/"))
        assertEquals(listOf("/"), netdiskAncestorStack("/Archives"))
        assertEquals(listOf("/", "/Archives"), netdiskAncestorStack("/Archives/Fonts"))
        assertEquals(
            listOf("/", "/Archives", "/Archives/Fonts"),
            netdiskAncestorStack("/Archives/Fonts/Sub/"),
        )
    }
}
