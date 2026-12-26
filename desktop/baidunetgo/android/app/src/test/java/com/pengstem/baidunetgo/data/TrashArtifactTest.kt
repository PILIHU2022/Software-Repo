package com.pengstem.baidunetgo.data

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The MediaStore/SAF trash-name rule. Pure Kotlin, so this runs as a plain JVM
 * unit test; the query selection that also uses it needs `Build.VERSION` and is
 * therefore covered only by the `android/` build, not here.
 */
class TrashArtifactTest {

    @Test
    fun recognizesAndroidTrashArtifacts() {
        for (name in listOf(
            ".trash",
            ".Trash",
            ".trashes",
            ".Trashes",
            ".mediaTrash",
            ".mediatrash-1",
            ".trash-1700000000000",
            ".trashed-1700000000000-photo.jpg",
            ".trashed-999-folder",
        )) {
            assertTrue("$name must be a trash artifact", isTrashArtifact(name))
        }
    }

    @Test
    fun keepsOrdinaryNames() {
        for (name in listOf("keep.jpg", ".trashcan", "my.trashed-file", "trash", ".trashed")) {
            assertFalse("$name must not be a trash artifact", isTrashArtifact(name))
        }
    }

    @Test
    fun rejectsPathsWithATrashSegment() {
        assertTrue(isTrashPath("/storage/emulated/0/.mediaTrash/photo.jpg"))
        assertTrue(isTrashPath("/storage/emulated/0/DCIM/.trashed-1700000000000-photo.jpg"))
        assertTrue(isTrashPath("/storage/emulated/0/DCIM/.trash/album"))
        assertFalse(isTrashPath("/storage/emulated/0/DCIM/Camera/photo.jpg"))
        assertFalse(isTrashPath(""))
    }
}
