package dev.fpv.pdfview

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.hardware.HardwareBuffer
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.annotation.RequiresApi
import java.util.concurrent.Executors
import kotlin.math.round

internal class PageRenderer(
    private val invalidate: () -> Unit,
    private val report: (PdfFailure) -> Unit,
    lowRam: Boolean,
) {
    private class Job(val tile: Tile) {
        @Volatile var cancelled = false
    }

    private val cache = TileCache<Bitmap>(lowRam)
    private val active = mutableMapOf<Tile, Job>()
    private val failed = mutableSetOf<Tile>()
    private val reported = mutableSetOf<Int>()
    private val paint = Paint(Paint.FILTER_BITMAP_FLAG)
    private var accelerated = false
    private var order = 0
    var dark = false
        set(value) {
            if (field != value) {
                field = value
                reset(document?.retain())
            }
        }
    private val wanted get() = cache.wanted
    val sharp get() = cache.sharp
    var document: Document? = null
        private set

    fun reset(next: Document?) {
        cancelJobs()
        cache.clear()
        order = 0
        reported.clear()
        document?.close()
        document = next
    }

    fun discardHistory() = cache.discardHistory()

    fun stop() {
        cancelJobs()
        cache.stop()
    }

    private fun cancelJobs() {
        active.values.forEach { it.cancelled = true }
        failed.clear()
    }

    fun update(view: Viewport, frames: List<Frame>, renderZoom: Double, accelerated: Boolean) {
        this.accelerated = accelerated
        cache.update(view, frames, renderZoom)
        active.values.filter { it.tile !in wanted }.forEach { it.cancelled = true }
        failed.retainAll(wanted)
        pump()
    }

    @RequiresApi(29)
    private fun hardwareTile(doc: Document, tile: Tile, sequence: Int, night: Boolean): Bitmap? {
        val usage = HardwareBuffer.USAGE_CPU_READ_OFTEN or HardwareBuffer.USAGE_CPU_WRITE_OFTEN or
            HardwareBuffer.USAGE_GPU_SAMPLED_IMAGE
        return try {
            HardwareBuffer.create(tile.width, tile.height, HardwareBuffer.RGBA_8888, 1, usage).use { buffer ->
                val result = checked(Engine.renderHardware(doc.handle, tile.page, tile.scale.toFloat(),
                    tile.x, tile.y, sequence, night, buffer))
                if (result == 0) Bitmap.wrapHardwareBuffer(buffer, null) else null
            }
        } catch (_: IllegalArgumentException) {
            null
        } catch (_: UnsupportedOperationException) {
            null
        } catch (_: OutOfMemoryError) {
            null
        }
    }

    private fun pump() {
        val doc = document ?: return
        for (tile in wanted) {
            if (active.size == 2) break
            if (tile in active || tile in cache || tile in failed) continue
            val job = Job(tile)
            active[tile] = job
            val sequence = ++order
            val night = dark
            val hardware = accelerated
            doc.retain()
            renderWorkers.execute {
                var bitmap: Bitmap? = null
                var failure: PdfFailure? = null
                try {
                    if (!job.cancelled) {
                        if (Build.VERSION.SDK_INT >= 29 && hardware) bitmap = hardwareTile(doc, tile, sequence, night)
                        if (bitmap == null) {
                            bitmap = Bitmap.createBitmap(tile.width, tile.height, Bitmap.Config.ARGB_8888)
                            checked(Engine.render(doc.handle, tile.page, tile.scale.toFloat(),
                                tile.x, tile.y, sequence, night, bitmap))
                        }
                    }
                } catch (error: PdfFailure) {
                    failure = error
                } catch (_: OutOfMemoryError) {
                    failure = PdfFailure("memory", "Could not allocate a PDF tile")
                } finally {
                    doc.close()
                    main.post { finish(job, bitmap, failure) }
                }
            }
        }
    }

    private fun finish(job: Job, image: Bitmap?, error: PdfFailure?) {
        val tile = job.tile
        active.remove(tile)
        if (!job.cancelled && error == null && image != null) {
            cache.put(tile, image)
            invalidate()
        } else {
            // Only unpublished bitmaps are safe to recycle on a hardware canvas.
            image?.recycle()
            if (!job.cancelled && error != null) {
                failed.add(tile)
                if (reported.add(tile.page)) report(error)
            }
        }
        pump()
    }

    fun draw(canvas: Canvas, frames: List<Frame>, moving: Boolean) {
        for (frame in frames) {
            val left = if (moving) frame.left else round(frame.left)
            val top = if (moving) frame.top else round(frame.top)
            val bounds = RectF(left.toFloat(), top.toFloat(),
                (left + frame.width).toFloat(), (top + frame.height).toFloat())
            canvas.save()
            canvas.clipRect(bounds)
            canvas.drawColor(if (dark) Color.BLACK else Color.WHITE)
            for (tile in cache.layers) {
                if (tile.page != frame.page) continue
                val bitmap = cache[tile] ?: continue
                val ratio = frame.scale / tile.scale
                val dest = if (tile.preview) bounds else RectF(
                    (left + tile.x * ratio).toFloat(), (top + tile.y * ratio).toFloat(),
                    (left + (tile.x + tile.width) * ratio).toFloat(),
                    (top + (tile.y + tile.height) * ratio).toFloat())
                drawBitmap(canvas, bitmap, dest)
            }
            canvas.restore()
        }
    }

    private fun drawBitmap(canvas: Canvas, bitmap: Bitmap, dest: RectF) {
        if (canvas.isHardwareAccelerated || Build.VERSION.SDK_INT < 29 || bitmap.config != Bitmap.Config.HARDWARE) {
            return canvas.drawBitmap(bitmap, null, dest, paint)
        }
        // A software snapshot can be requested even when the window is accelerated.
        val copy = bitmap.copy(Bitmap.Config.ARGB_8888, false) ?: return
        canvas.drawBitmap(copy, null, dest, paint)
        copy.recycle()
    }

    private companion object {
        // Publish completed tiles before the next draw even when a traversal barrier is pending.
        val main = if (Build.VERSION.SDK_INT >= 29) Handler.createAsync(Looper.getMainLooper())
            else Handler(Looper.getMainLooper())
        val renderWorkers = Executors.newFixedThreadPool(2)
    }
}
