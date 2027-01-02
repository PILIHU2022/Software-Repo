package com.pengstem.baidunetgo.ui.screens

import androidx.compose.runtime.saveable.Saver

/**
 * 文件列表在一个目录里离开时的滚动位置：[index] 是 LazyColumn 的第一个可见
 * item 下标，[offset] 是它顶端越过视口顶部的像素数（即 LazyListState 的
 * firstVisibleItemIndex / firstVisibleItemScrollOffset）。
 */
data class ScrollAnchor(val index: Int, val offset: Int)

/**
 * 文件列表的“目录路径 → 滚动位置”内存表：从子目录返回父目录（逐级返回、
 * 点面包屑或上一级回来也一样）时，列表回到用户离开该目录前看到的位置，
 * 而不是回到顶部。
 *
 * 键是 [com.pengstem.baidunetgo.ui.FilesUi.path]。调用方只在普通目录列表
 * 真正展示出条目时写入（搜索态、加载中、加载失败、空目录都不写），所以一次
 * 失败的加载或一次搜索不会覆盖掉目录原来的位置。
 *
 * [saver] 供 rememberSaveable 使用：底部 Tab 切走再切回（以及配置变更）后
 * 表里的记录仍在。
 */
class FilesScrollMemory(initial: Map<String, ScrollAnchor> = emptyMap()) {
    private val anchors = LinkedHashMap<String, ScrollAnchor>().apply { putAll(initial) }

    /** [path] 上次停留/离开时的位置；没有记录（首次进入）返回 null。 */
    fun anchorOf(path: String): ScrollAnchor? = anchors[path]

    /** 记下 [path] 当前的位置；滚动过程中反复调用，只保留最新值。 */
    fun record(path: String, index: Int, offset: Int) {
        if (index < 0 || offset < 0) return
        anchors[path] = ScrollAnchor(index, offset)
    }

    /** 平铺成 [路径, 下标, 偏移] 的三元组序列，交给 rememberSaveable 存 Bundle。 */
    fun toList(): ArrayList<String> {
        val out = ArrayList<String>(anchors.size * 3)
        anchors.forEach { (path, anchor) ->
            out.add(path)
            out.add(anchor.index.toString())
            out.add(anchor.offset.toString())
        }
        return out
    }

    companion object {
        /** rememberSaveable 用的 Saver。 */
        val saver: Saver<FilesScrollMemory, ArrayList<String>> = Saver(
            save = { it.toList() },
            restore = { flat ->
                val map = LinkedHashMap<String, ScrollAnchor>()
                var i = 0
                while (i + 2 < flat.size) {
                    val index = flat[i + 1].toIntOrNull()
                    val offset = flat[i + 2].toIntOrNull()
                    if (index != null && offset != null) map[flat[i]] = ScrollAnchor(index, offset)
                    i += 3
                }
                FilesScrollMemory(map)
            },
        )
    }
}

/**
 * 普通目录列表的 LazyColumn item 总数，与 FilesListing 的 item 结构一一对应：
 * 文件夹段前有一个标题行、文件段前有一个标题行，空段不占行。
 */
internal fun filesListingItemCount(dirCount: Int, fileCount: Int): Int =
    (if (dirCount > 0) dirCount + 1 else 0) + (if (fileCount > 0) fileCount + 1 else 0)

/**
 * 把记录的位置夹到当前列表的有效范围内：条目变少（刷新、删除、换了目录内容）
 * 后下标不越界；下标被夹过时偏移归零，不把旧偏移套到别的行上。
 */
internal fun clampScrollAnchor(anchor: ScrollAnchor, itemCount: Int): ScrollAnchor {
    val lastIndex = (itemCount - 1).coerceAtLeast(0)
    val index = anchor.index.coerceIn(0, lastIndex)
    val offset = if (index == anchor.index) anchor.offset.coerceAtLeast(0) else 0
    return ScrollAnchor(index, offset)
}
