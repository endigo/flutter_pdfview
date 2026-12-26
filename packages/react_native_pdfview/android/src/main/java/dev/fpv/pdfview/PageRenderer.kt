package dev.fpv.pdfview

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.os.Handler
import android.os.Looper
import java.util.concurrent.Executors
import kotlin.math.round

internal class PageRenderer(
    private val invalidate: () -> Unit,
    private val report: (PdfFailure) -> Unit,
) {
    private class Job(val tile: Tile) {
        @Volatile var cancelled = false
    }

    private val cache = LinkedHashMap<Tile, Bitmap>(16, 0.75f, true)
    private val active = mutableMapOf<Tile, Job>()
    private val failed = mutableSetOf<Tile>()
    private val reported = mutableSetOf<Int>()
    private val paint = Paint(Paint.FILTER_BITMAP_FLAG)
    private var bytes = 0
    private var order = 0
    private var wanted = emptySet<Tile>()
    private var document: Document? = null

    fun reset(next: Document?) {
        stop()
        cache.clear()
        bytes = 0
        order = 0
        reported.clear()
        document?.close()
        document = next
    }

    fun stop() {
        active.values.forEach { it.cancelled = true }
        wanted = emptySet()
        failed.clear()
    }

    fun update(view: Viewport, frames: List<Frame>, settled: Boolean) {
        wanted = Tiles.plan(view, frames, settled)
        active.values.filter { it.tile !in wanted }.forEach { it.cancelled = true }
        failed.retainAll(wanted)
        pump()
    }

    private fun pump() {
        val doc = document ?: return
        for (tile in wanted) {
            if (active.size == 2) break
            if (tile in active || tile in cache || tile in failed) continue
            val job = Job(tile)
            active[tile] = job
            val sequence = ++order
            doc.retain()
            renderWorkers.execute {
                var bitmap: Bitmap? = null
                var failure: PdfFailure? = null
                try {
                    if (!job.cancelled) {
                        bitmap = Bitmap.createBitmap(tile.width, tile.height, Bitmap.Config.ARGB_8888)
                        checked(Engine.render(doc.handle, tile.page, tile.scale.toFloat(),
                            tile.x, tile.y, sequence, bitmap))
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
            cache[tile] = image
            bytes += image.allocationByteCount
            val entries = cache.entries.iterator()
            while (bytes > Tiles.CACHE_BYTES && entries.hasNext()) {
                val entry = entries.next()
                if (entry.key !in wanted) {
                    bytes -= entry.value.allocationByteCount
                    entries.remove()
                }
            }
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

    fun draw(canvas: Canvas, frames: List<Frame>) {
        for (frame in frames) {
            val left = round(frame.left).toFloat()
            val top = round(frame.top).toFloat()
            val bounds = RectF(left, top, left + frame.width.toFloat(), top + frame.height.toFloat())
            canvas.save()
            canvas.clipRect(bounds)
            canvas.drawColor(Color.WHITE)
            for (tile in wanted) {
                if (tile.page != frame.page) continue
                val bitmap = cache[tile] ?: continue
                if (tile.preview) {
                    canvas.drawBitmap(bitmap, null, bounds, paint)
                } else {
                    canvas.drawBitmap(bitmap, left + tile.x, top + tile.y, null)
                }
            }
            canvas.restore()
        }
    }

    private companion object {
        val main = Handler(Looper.getMainLooper())
        val renderWorkers = Executors.newFixedThreadPool(2)
    }
}
