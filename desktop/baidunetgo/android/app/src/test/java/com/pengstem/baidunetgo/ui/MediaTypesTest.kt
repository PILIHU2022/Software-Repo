package com.pengstem.baidunetgo.ui

import com.pengstem.baidunetgo.data.VideoQuality
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The pure file-name/quality helpers the 文件 browser opens files with. */
class MediaTypesTest {

    @Test
    fun videoNamesMatchTheBrowseList() {
        for (name in listOf(
            "clip.mp4", "clip.MKV", "clip.mov", "clip.webm", "clip.avi",
            "clip.flv", "clip.ts", "clip.m4v", "clip.wmv",
        )) {
            assertTrue(name, isVideoName(name))
        }
        assertFalse("Go preview does not classify .3gp as video", isVideoName("clip.3gp"))
        assertFalse(isVideoName("photo.jpg"))
        assertFalse(isVideoName("no-extension"))
        assertFalse(isVideoName("clip.mp4.part"))
    }

    @Test
    fun imageNamesMatchTheBrowseList() {
        for (name in listOf(
            "photo.jpg", "photo.JPEG", "photo.png", "photo.gif", "photo.webp",
            "photo.bmp", "photo.heic", "photo.heif", "photo.tif", "photo.tiff",
            "photo.avif", "photo.jpe", "photo.jfif", "photo.pjp", "photo.svg",
        )) {
            assertTrue(name, isImageName(name))
        }
        assertFalse(isImageName("clip.mp4"))
        assertFalse(isImageName("README"))
    }

    @Test
    fun previewableNamesMirrorGoPreviewExtensions() {
        for (name in listOf(
            "a.md", "a.txt", "a.jpg", "a.wmv", "a.mp3", "a.pdf", "a.svg",
            "a.MP4", "a.OPUS", "a.markdown",
        )) {
            assertTrue(name, isPreviewableName(name))
        }
        for (name in listOf("a.zip", "a.rar", "a.exe", "a.apk", "a.3gp", "README")) {
            assertFalse(name, isPreviewableName(name))
        }
        assertTrue(isAudioName("a.mp3"))
        assertTrue(isAudioName("a.opus"))
        assertFalse(isAudioName("a.wav.part"))
    }

    @Test
    fun defaultQualityPrefers720() {
        val qualities = listOf(
            VideoQuality("M3U8_AUTO_1080", "超清 1080P", 1080),
            VideoQuality("M3U8_AUTO_720", "高清 720P", 720),
            VideoQuality("M3U8_AUTO_480", "流畅 480P", 480),
            VideoQuality("M3U8_AUTO_360", "省流 360P", 360),
        )
        assertEquals(720, defaultVideoQuality(qualities)?.height)
    }

    @Test
    fun defaultQualityFallsBackToBestOffered() {
        val qualities = listOf(
            VideoQuality("M3U8_AUTO_480", "流畅 480P", 480),
            VideoQuality("M3U8_AUTO_360", "省流 360P", 360),
        )
        assertEquals(480, defaultVideoQuality(qualities)?.height)
    }

    @Test
    fun defaultQualityIsNullWithoutQualities() {
        assertNull(defaultVideoQuality(emptyList()))
    }

    @Test
    fun qualityHeightComesFromTheGoLabelOrType() {
        assertEquals(1080, videoQualityHeight("M3U8_AUTO_1080", "超清 1080P"))
        assertEquals(720, videoQualityHeight("M3U8_AUTO_720", "高清 720P"))
        assertEquals(480, videoQualityHeight("M3U8_AUTO_480", "流畅 480P"))
        assertEquals(360, videoQualityHeight("M3U8_AUTO_360", "省流 360P"))
        // 原画 carries no number; the Go session names it "original".
        assertEquals(0, videoQualityHeight("original", "原画"))
        assertEquals(0, videoQualityHeight("", ""))
    }

    @Test
    fun defaultQualitySkipsOriginalWhen720IsOffered() {
        val qualities = listOf(
            VideoQuality("original", "原画", videoQualityHeight("original", "原画")),
            VideoQuality("M3U8_AUTO_720", "高清 720P", videoQualityHeight("M3U8_AUTO_720", "高清 720P")),
            VideoQuality("M3U8_AUTO_360", "省流 360P", videoQualityHeight("M3U8_AUTO_360", "省流 360P")),
        )
        assertEquals("M3U8_AUTO_720", defaultVideoQuality(qualities)?.type)
    }

    @Test
    fun streamAddressesAreClassifiedByTheirPath() {
        assertTrue(isHlsStreamUrl("http://127.0.0.1:4567/hls/abc/M3U8_AUTO_720.m3u8"))
        assertTrue(isHlsStreamUrl("http://127.0.0.1:4567/hls/abc/M3U8_AUTO_720.m3u8?x=1"))
        assertFalse(isHlsStreamUrl("http://127.0.0.1:4567/token/clip.mp4"))
        assertTrue(isMp4StreamUrl("http://127.0.0.1:4567/token/clip.mp4"))
        assertTrue(isMp4StreamUrl("http://127.0.0.1:4567/token/clip.M4V?download=1"))
        assertFalse(isMp4StreamUrl("http://127.0.0.1:4567/token/clip.mkv"))
        assertFalse(isMp4StreamUrl("http://127.0.0.1:4567/hls/abc/M3U8_AUTO_720.m3u8"))
    }

    @Test
    fun mediaErrorsDoNotShowTheStreamAddress() {
        val raw = "网络请求失败：Failed to connect to pan.baidu.com/1.2.3.4:443 " +
            "for https://pan.baidu.com/api/streaming?type=M3U8_AUTO_720&token=secret"
        val safe = redactNetdiskAddresses(raw)
        assertFalse(safe.contains("pan.baidu.com"))
        assertFalse(safe.contains("https://"))
        assertFalse(safe.contains("secret"))
        assertTrue(safe.contains("网盘"))
    }
}
