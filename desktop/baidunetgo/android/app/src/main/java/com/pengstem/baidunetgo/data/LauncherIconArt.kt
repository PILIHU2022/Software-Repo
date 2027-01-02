package com.pengstem.baidunetgo.data

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import androidx.core.content.ContextCompat
import com.pengstem.baidunetgo.R
import java.util.concurrent.ConcurrentHashMap

/**
 * Renders a [LauncherIcon] as a rounded-square bitmap for Compose UI spots that
 * cannot take the adaptive-icon XML directly:
 *
 *  - Compose's `painterResource` only understands vector XML and raster
 *    images, not `<adaptive-icon>`, so it throws on `R.mipmap.ic_launcher_*`.
 *    Used for the 启动图标 picker thumbnails and MainActivity's BootScreen.
 *
 * The adaptive layers are drawn at the bounds of the tile: an
 * `AdaptiveIconDrawable` itself lays its 108 dp layers out at 1.5x its bounds
 * (the bounds are the 72 dp viewport a launcher mask shows) and masks them with
 * the device's icon shape, so the boot screen and the 启动图标 picker show the
 * same art the home screen shows. The result
 * is also clipped to a rounded tile for the cases where the mask is a plain
 * square. The 原版云朵 vector is drawn on its blue tile the same way, scaled
 * 1.3x so its cloud matches the other icons' size without the launcher's 3 dp
 * top crop.
 */
object LauncherIconArt {

    /** Covers the 44 dp picker thumbnails and the 88 dp boot screen at 4x. */
    const val DEFAULT_SIZE = 384

    private const val TILE_CORNER_RATIO = 0.22f

    /** Half of the 30 % expansion applied to the original 108 dp vector art. */
    private const val ORIGINAL_SCALE_INSET = 0.15f

    private val cache = ConcurrentHashMap<Long, Bitmap>()

    /**
     * A rounded-square bitmap of [icon], or null when it cannot be drawn; the
     * caller simply skips the image instead of crashing the screen.
     */
    fun bitmap(context: Context, icon: LauncherIcon, sizePx: Int = DEFAULT_SIZE): Bitmap? {
        if (sizePx <= 0) return null
        val key = (icon.ordinal.toLong() shl 32) or sizePx.toLong()
        cache[key]?.let { return it }
        val app = context.applicationContext
        return runCatching { render(app, icon, sizePx) }
            .getOrNull()
            ?.also { cache.putIfAbsent(key, it) }
    }

    private fun render(context: Context, icon: LauncherIcon, size: Int): Bitmap {
        val out = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        val corner = size * TILE_CORNER_RATIO
        val clip = Path().apply {
            addRoundRect(
                RectF(0f, 0f, size.toFloat(), size.toFloat()),
                corner,
                corner,
                Path.Direction.CW,
            )
        }
        canvas.save()
        canvas.clipPath(clip)
        if (icon == LauncherIcon.Original) {
            // The original vector foreground keeps its cloud at the very top
            // of the 108 dp layer (a launcher's 72 dp viewport crops 3 dp off
            // it) and its arrow is the same blue as the tile. Paint the tile
            // and draw the vector 1.3x so the cloud matches the other choices'
            // width without the crop and the arrow stays hidden in the blue.
            val paint = Paint(Paint.ANTI_ALIAS_FLAG)
            paint.color = ContextCompat.getColor(context, R.color.ic_launcher_background)
            canvas.drawRect(0f, 0f, size.toFloat(), size.toFloat(), paint)
            val art = ContextCompat.getDrawable(context, R.drawable.ic_launcher_foreground)
                ?: error("no original foreground")
            val inset = (size * ORIGINAL_SCALE_INSET).toInt()
            art.setBounds(-inset, -inset, size + inset, size + inset)
            art.draw(canvas)
        } else {
            // AdaptiveIconDrawable's bounds are the visible 72 dp viewport;
            // it lays the 108 dp layers out at 1.5x around the bounds' centre.
            val drawable = ContextCompat.getDrawable(context, icon.largeIconRes)
                ?: error("no launcher icon for $icon")
            drawable.setBounds(0, 0, size, size)
            drawable.draw(canvas)
        }
        canvas.restore()
        return out
    }
}
