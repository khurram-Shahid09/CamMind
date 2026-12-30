package com.witnexlabs.cammind

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.SystemClock
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import kotlin.math.exp
import kotlin.math.ln

/**
 * D-FINE-S (Apache-2.0, COCO), the same model as services/vision, on ONNX Runtime.
 * Input: RGB 0-1, plain resize. Output: 300 boxes with 80 class logits each.
 */
class Detector(model: ByteArray) {
    private val env = OrtEnvironment.getEnvironment()
    private val session: OrtSession = env.createSession(
        model,
        OrtSession.SessionOptions().apply {
            setIntraOpNumThreads(Runtime.getRuntime().availableProcessors().coerceIn(2, 4))
        },
    )
    private var size = 416
    private var runs = 0
    private var slowRuns = 0
    private var pixels = IntArray(size * size)
    private var input = buffer(size)

    private fun buffer(side: Int): FloatBuffer =
        ByteBuffer.allocateDirect(3 * side * side * 4).order(ByteOrder.nativeOrder()).asFloatBuffer()

    /** [class, score, left, top, right, bottom] per object, coordinates 0-1; and the time taken. */
    fun detect(args: Map<String, Any>): Map<String, Any> {
        val started = SystemClock.elapsedRealtime()
        val n = size * size
        upright(args, size, size, pixels)
        for (i in 0 until n) {
            val p = pixels[i]
            input.put(i, ((p shr 16) and 255) / 255f)
            input.put(n + i, ((p shr 8) and 255) / 255f)
            input.put(2 * n + i, (p and 255) / 255f)
        }
        input.rewind()
        val out = ArrayList<Float>()
        OnnxTensor.createTensor(env, input, longArrayOf(1, 3, size.toLong(), size.toLong())).use { tensor ->
            session.run(mapOf(session.inputNames.first() to tensor), setOf("logits", "pred_boxes")).use { result ->
                val logits = (result.get("logits").get() as OnnxTensor).floatBuffer
                val boxes = (result.get("pred_boxes").get() as OnnxTensor).floatBuffer
                val classes = 80
                for (q in 0 until logits.capacity() / classes) {
                    var best = 0
                    var top = Float.NEGATIVE_INFINITY
                    for (c in 0 until classes) {
                        val v = logits.get(q * classes + c)
                        if (v > top) { top = v; best = c }
                    }
                    if (top < MIN_LOGIT) continue
                    val cx = boxes.get(q * 4); val cy = boxes.get(q * 4 + 1)
                    val w = boxes.get(q * 4 + 2) / 2; val h = boxes.get(q * 4 + 3) / 2
                    out += listOf(
                        best.toFloat(), 1f / (1f + exp(-top)),
                        (cx - w).coerceIn(0f, 1f), (cy - h).coerceIn(0f, 1f),
                        (cx + w).coerceIn(0f, 1f), (cy + h).coerceIn(0f, 1f),
                    )
                }
            }
        }
        val ms = (SystemClock.elapsedRealtime() - started).toInt()
        adapt(ms)
        return mapOf("boxes" to out.toFloatArray(), "ms" to ms)
    }

    /** Slow phone: use a smaller picture. The first run is always slow, so it is not counted. */
    private fun adapt(ms: Int) {
        if (runs++ == 0 || size == SMALL) return
        slowRuns = if (ms > 600) slowRuns + 1 else 0
        if (slowRuns >= 4) {
            size = SMALL
            pixels = IntArray(size * size)
            input = buffer(size)
        }
    }

    fun snapshot(args: Map<String, Any>): ByteArray {
        val turned = (args["rotation"] as Int) % 180 != 0
        val w = args["width"] as Int
        val h = args["height"] as Int
        val outW = 720
        val outH = if (turned) outW * w / h else outW * h / w
        val px = IntArray(outW * outH)
        upright(args, outW, outH, px)
        val stream = ByteArrayOutputStream()
        val bitmap = Bitmap.createBitmap(px, outW, outH, Bitmap.Config.ARGB_8888)
        bitmap.compress(Bitmap.CompressFormat.JPEG, 85, stream)
        bitmap.recycle()
        return stream.toByteArray()
    }

    /** The frame, turned upright and resized to outW x outH, as ARGB pixels. */
    private fun upright(args: Map<String, Any>, outW: Int, outH: Int, out: IntArray) {
        val jpeg = args["jpeg"] as ByteArray?
        if (jpeg != null) {
            val full = BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size)
            val scaled = Bitmap.createScaledBitmap(full, outW, outH, true)
            scaled.getPixels(out, 0, outW, 0, 0, outW, outH)
            if (scaled !== full) scaled.recycle()
            full.recycle()
            return
        }
        val y = args["y"] as ByteArray
        val u = args["u"] as ByteArray
        val v = args["v"] as ByteArray
        val yRow = args["yRow"] as Int
        val uvRow = args["uvRow"] as Int
        val uvStep = args["uvStep"] as Int
        val w = args["width"] as Int
        val h = args["height"] as Int
        val rotation = args["rotation"] as Int
        for (oy in 0 until outH) {
            val fy = (oy + .5f) / outH
            for (ox in 0 until outW) {
                val fx = (ox + .5f) / outW
                val sx: Int
                val sy: Int
                when (rotation) {
                    90 -> { sx = (fy * w).toInt(); sy = ((1 - fx) * h).toInt() }
                    180 -> { sx = ((1 - fx) * w).toInt(); sy = ((1 - fy) * h).toInt() }
                    270 -> { sx = ((1 - fy) * w).toInt(); sy = (fx * h).toInt() }
                    else -> { sx = (fx * w).toInt(); sy = (fy * h).toInt() }
                }
                val x = sx.coerceIn(0, w - 1)
                val yy = sy.coerceIn(0, h - 1)
                val lum = y[yy * yRow + x].toInt() and 255
                val at = (yy / 2) * uvRow + (x / 2) * uvStep
                val cb = (u[at.coerceAtMost(u.size - 1)].toInt() and 255) - 128
                val cr = (v[at.coerceAtMost(v.size - 1)].toInt() and 255) - 128
                val r = (lum + 1.402f * cr).toInt().coerceIn(0, 255)
                val g = (lum - .344f * cb - .714f * cr).toInt().coerceIn(0, 255)
                val b = (lum + 1.772f * cb).toInt().coerceIn(0, 255)
                out[oy * outW + ox] = (255 shl 24) or (r shl 16) or (g shl 8) or b
            }
        }
    }

    private companion object {
        const val SMALL = 320
        val MIN_LOGIT = ln(.4f / .6f)
    }
}
