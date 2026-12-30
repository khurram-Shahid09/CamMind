package com.witnexlabs.cammind

import android.content.Context
import android.graphics.ImageFormat
import android.graphics.Rect
import android.graphics.YuvImage
import android.media.Image
import android.media.ImageReader
import android.net.Uri
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.rtsp.RtspMediaSource
import java.io.ByteArrayOutputStream

/**
 * One RTSP camera: Media3 reads and decodes it, and about ten pictures a second come out as JPEG.
 * Create, and release, on the main thread.
 */
@androidx.annotation.OptIn(UnstableApi::class)
class Stream(context: Context, url: String) {
    private val thread = HandlerThread("stream").apply { start() }
    private val reader = ImageReader.newInstance(1280, 720, ImageFormat.YUV_420_888, 3)
    private var lastAt = 0L

    @Volatile private var jpeg: ByteArray? = null

    @Volatile private var error: String? = null

    private val player = ExoPlayer.Builder(context)
        .setLoadControl(DefaultLoadControl.Builder().setBufferDurationsMs(1000, 3000, 250, 500).build())
        .build()

    init {
        reader.setOnImageAvailableListener({ r ->
            try {
                r.acquireLatestImage()?.use { image ->
                    val now = SystemClock.elapsedRealtime()
                    if (now - lastAt >= 90) {
                        lastAt = now
                        jpeg = compress(image)
                    }
                }
            } catch (e: Exception) {
                error = e.message ?: e.toString()
            }
        }, Handler(thread.looper))

        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
            .setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, true).build()
        player.addListener(object : Player.Listener {
            override fun onPlayerError(e: PlaybackException) {
                error = e.cause?.message ?: e.errorCodeName
            }

            override fun onPlaybackStateChanged(state: Int) {
                if (state == Player.STATE_ENDED) error = "The camera ended the stream"
            }
        })
        player.setVideoSurface(reader.surface)
        // TCP: Wi-Fi drops too many UDP packets, and routers often block them.
        player.setMediaSource(
            RtspMediaSource.Factory().setForceUseRtpTcp(true).setTimeoutMs(8000)
                .createMediaSource(MediaItem.fromUri(Uri.parse(url))),
        )
        player.playWhenReady = true
        player.prepare()
    }

    /** The newest picture since the last call. */
    fun take(): Map<String, Any?> {
        val j = jpeg
        jpeg = null
        return mapOf("jpeg" to j, "error" to error)
    }

    /** Shrinks to at most 960 wide by skipping pixels, then lets Android compress it. */
    private fun compress(image: Image): ByteArray {
        val crop = image.cropRect
        val step = maxOf(1, (crop.width() + 959) / 960)
        val w = crop.width() / step and 1.inv()
        val h = crop.height() / step and 1.inv()
        val out = ByteArray(w * h * 3 / 2)
        val (py, pu, pv) = image.planes
        val y = py.buffer
        val u = pu.buffer
        val v = pv.buffer
        for (r in 0 until h) {
            var at = (crop.top + r * step) * py.rowStride + crop.left * py.pixelStride
            val add = step * py.pixelStride
            for (c in 0 until w) {
                out[r * w + c] = y.get(at)
                at += add
            }
        }
        var o = w * h
        for (r in 0 until h / 2) {
            val row = crop.top / 2 + r * step
            for (c in 0 until w / 2) {
                val col = crop.left / 2 + c * step
                out[o++] = v.get(row * pv.rowStride + col * pv.pixelStride)
                out[o++] = u.get(row * pu.rowStride + col * pu.pixelStride)
            }
        }
        val stream = ByteArrayOutputStream()
        YuvImage(out, ImageFormat.NV21, w, h, null).compressToJpeg(Rect(0, 0, w, h), 82, stream)
        return stream.toByteArray()
    }

    fun release() {
        player.release()
        reader.setOnImageAvailableListener(null, null)
        thread.quitSafely()
        thread.join(500)
        reader.close()
    }
}
