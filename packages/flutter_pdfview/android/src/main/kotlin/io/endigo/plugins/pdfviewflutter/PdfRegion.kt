package io.endigo.plugins.pdfviewflutter

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Rect
import android.util.Size
import androidx.pdf.PdfDocument
import kotlin.coroutines.coroutineContext
import kotlin.math.roundToInt
import kotlinx.coroutines.ensureActive

// AndroidX returns a Bitmap in each Binder reply. Keep even an inline tile to 256 KiB.
private const val TILE = 256

// PdfPageRenderParams.maxSide and maxPixels in Dart.
private const val MAX_SIDE = 8192
private const val MAX_PIXELS = 16 * 1024 * 1024

internal class PdfRegion(args: Map<*, *>, pageSizes: DoubleArray) {
    private val page = args.int("pageIndex")
    private val x = args.int("x")
    private val y = args.int("y")
    private val width = args.int("width")
    private val height = args.int("height")
    private val matrix = PdfColorMatrix.forMode(args["colorMode"] as? String)
    private val scaledPage: Size

    init {
        require(page in 0 until pageSizes.size / 2)
        require(width in 1..MAX_SIDE && height in 1..MAX_SIDE && width * height <= MAX_PIXELS)
        require(args["colorMode"] in listOf("light", "dark", "sepia"))
        val scale = requireNotNull((args["scale"] as? Number)?.toDouble())
        require(scale.isFinite() && scale > 0)
        fun scaled(points: Double): Int {
            val pixels = points * scale
            require(pixels <= Int.MAX_VALUE)
            return pixels.roundToInt().coerceAtLeast(1)
        }
        scaledPage = Size(scaled(pageSizes[2 * page]), scaled(pageSizes[2 * page + 1]))
    }

    suspend fun render(document: PdfDocument): ByteArray {
        val pixels = ByteArray(width * height * 4)
        val left = maxOf(0, x)
        val top = maxOf(0, y)
        val right = minOf(scaledPage.width.toLong(), x.toLong() + width).toInt()
        val bottom = minOf(scaledPage.height.toLong(), y.toLong() + height).toInt()
        if (right - left != width || bottom - top != height) {
            val paper = transform(Color.WHITE)
            for (row in 0 until height) {
                coroutineContext.ensureActive()
                val start = row * width * 4
                for (offset in start until start + width * 4 step 4) {
                    pixels.putRgba(offset, paper)
                }
            }
        }
        if (left >= right || top >= bottom) return pixels

        val colors = IntArray(minOf(width, TILE) * minOf(height, TILE))
        document.getPageBitmapSource(page).use { source ->
            for (ty in top until bottom step TILE) {
                for (tx in left until right step TILE) {
                    coroutineContext.ensureActive()
                    val tile = Rect(tx, ty, tx + minOf(TILE, right - tx), ty + minOf(TILE, bottom - ty))
                    val bitmap = source.getBitmap(scaledPage, tile)
                    try {
                        coroutineContext.ensureActive()
                        copyTile(bitmap, tile, colors, pixels)
                    } finally {
                        bitmap.recycle()
                    }
                }
            }
        }
        return pixels
    }

    private fun copyTile(bitmap: Bitmap, tile: Rect, colors: IntArray, pixels: ByteArray) {
        val stride = tile.width()
        bitmap.getPixels(colors, 0, stride, 0, 0, stride, tile.height())
        var index = 0
        for (row in tile.top until tile.bottom) {
            var offset = ((row - y) * width + (tile.left - x)) * 4
            repeat(stride) {
                pixels.putRgba(offset, transform(colors[index++]))
                offset += 4
            }
        }
    }

    private fun transform(color: Int): Int =
        if (matrix == null) color else PdfColorMatrix.transformColor(color, matrix)

    // Bitmap.getPixels returns straight ARGB, independent of the bitmap's native layout.
    private fun ByteArray.putRgba(offset: Int, color: Int) {
        val alpha = Color.alpha(color)
        this[offset] = ((Color.red(color) * alpha + 127) / 255).toByte()
        this[offset + 1] = ((Color.green(color) * alpha + 127) / 255).toByte()
        this[offset + 2] = ((Color.blue(color) * alpha + 127) / 255).toByte()
        this[offset + 3] = alpha.toByte()
    }
}

internal fun Map<*, *>.int(key: String): Int = requireNotNull(this[key] as? Int) {
    "Expected a 32-bit integer for $key."
}
