package com.witnexlabs.cammind

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ClipData
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import androidx.core.content.FileProvider
import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val worker = Executors.newSingleThreadExecutor()
    private var detector: Detector? = null
    private var nextId = 1
    private val streams = HashMap<Int, Stream>()
    private var nextStream = 1

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel("alerts", "Camera alerts", NotificationManager.IMPORTANCE_HIGH),
        )
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cammind/detector")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "detect", "snapshot" -> worker.execute {
                        try {
                            @Suppress("UNCHECKED_CAST")
                            val args = call.arguments as Map<String, Any>
                            val d = detector ?: load().also { detector = it }
                            val out: Any = if (call.method == "detect") d.detect(args) else d.snapshot(args)
                            runOnUiThread { result.success(out) }
                        } catch (e: Throwable) {
                            runOnUiThread { result.error("detector", e.message ?: e.toString(), null) }
                        }
                    }
                    "askNotifications" -> {
                        if (Build.VERSION.SDK_INT >= 33 &&
                            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
                        ) {
                            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 7301)
                        }
                        result.success(null)
                    }
                    "notify" -> {
                        alert(call.argument("title")!!, call.argument("body")!!, call.argument("image")!!)
                        result.success(null)
                    }
                    // One stream per open camera screen; a late stop must not end a newer one.
                    "streamStart" -> {
                        val id = nextStream++
                        streams[id] = Stream(this, call.argument("url")!!)
                        result.success(id)
                    }
                    "streamFrame" -> result.success(
                        streams[call.argument<Int>("id")]?.take() ?: mapOf("error" to "stopped"),
                    )
                    "streamStop" -> {
                        streams.remove(call.argument<Int>("id"))?.release()
                        result.success(null)
                    }
                    "share" -> {
                        share(call.argument("image")!!, call.argument("text")!!)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun load(): Detector {
        val key = FlutterInjector.instance().flutterLoader().getLookupKeyForAsset("assets/model/dfine-s.onnx")
        return Detector(assets.open(key).use { it.readBytes() })
    }

    private fun alert(title: String, body: String, jpeg: ByteArray) {
        val picture = BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size)
        val open = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val note = Notification.Builder(this, "alerts")
            .setSmallIcon(R.drawable.ic_alert)
            .setContentTitle(title)
            .setContentText(body)
            .setLargeIcon(picture)
            .setStyle(Notification.BigPictureStyle().bigPicture(picture).setSummaryText(body))
            .setContentIntent(open)
            .setAutoCancel(true)
            .build()
        // Does nothing if the person refused notifications; the alert is still in the app.
        getSystemService(NotificationManager::class.java).notify(nextId++, note)
    }

    private fun share(jpeg: ByteArray, text: String) {
        val file = File(File(cacheDir, "shared").apply { mkdirs() }, "cammind-alert.jpg")
        file.writeBytes(jpeg)
        val uri = FileProvider.getUriForFile(this, "$packageName.files", file)
        val send = Intent(Intent.ACTION_SEND).setType("image/jpeg")
            .putExtra(Intent.EXTRA_STREAM, uri)
            .putExtra(Intent.EXTRA_TEXT, text)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        send.clipData = ClipData.newRawUri(null, uri)
        startActivity(Intent.createChooser(send, null))
    }

    override fun onDestroy() {
        streams.values.forEach { it.release() }
        streams.clear()
        worker.shutdown()
        super.onDestroy()
    }
}
