package com.anonimcam.anonimcam

import android.Manifest
import android.content.ContentValues
import android.content.pm.PackageManager
import android.os.Build
import android.os.Environment
import android.os.StatFs
import android.provider.MediaStore
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.anonimcam.anonimcam.video.VideoRecordingEngine
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream

class MainActivity : FlutterFragmentActivity() {
    private var videoEngine: VideoRecordingEngine? = null
    private var eventSink: EventChannel.EventSink? = null
    private var pendingAudioPermAction: (() -> Unit)? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val engine = VideoRecordingEngine(
            activity = this,
            textureRegistry = flutterEngine.renderer,
            onEvent = { event -> eventSink?.success(event) },
        )
        videoEngine = engine

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startRecording" -> {
                        val outputPath = call.argument<String>("outputPath")
                        if (outputPath.isNullOrBlank()) {
                            result.error("INVALID_ARGS", "outputPath gerekli", null)
                            return@setMethodCallHandler
                        }
                        val width = call.argument<Int>("width") ?: 1080
                        val height = call.argument<Int>("height") ?: 1920
                        val fps = call.argument<Int>("fps") ?: 30
                        val isFront = call.argument<Boolean>("isFrontCamera") ?: false
                        val effect = call.argument<Int>("effect") ?: 0
                        val intensity = (call.argument<Double>("intensity") ?: 0.7).toFloat()
                        val disabledIds = call.argument<List<Int>>("disabledIds") ?: emptyList()
                        val highAccuracy = call.argument<Boolean>("highAccuracy") ?: false
                        val enableAudio = call.argument<Boolean>("enableAudio") ?: true
                        val audioAnonymization = call.argument<Boolean>("audioAnonymization") ?: false

                        val launch = {
                            engine.startRecording(
                                outputPath = outputPath,
                                requestedWidth = width,
                                requestedHeight = height,
                                requestedFps = fps,
                                isFrontCamera = isFront,
                                effect = effect,
                                intensity = intensity,
                                disabledIds = disabledIds,
                                highAccuracy = highAccuracy,
                                enableAudio = enableAudio,
                                audioAnonymization = audioAnonymization,
                            ) { res ->
                                res.onSuccess { map -> result.success(map) }
                                    .onFailure { err ->
                                        result.error("RECORD_START_ERROR", err.message, null)
                                    }
                            }
                        }

                        if (enableAudio &&
                            ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) !=
                            PackageManager.PERMISSION_GRANTED
                        ) {
                            pendingAudioPermAction = launch
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf(Manifest.permission.RECORD_AUDIO),
                                REQ_RECORD_AUDIO,
                            )
                        } else {
                            launch()
                        }
                    }

                    "stopRecording" -> {
                        engine.stopRecording { res ->
                            res.onSuccess { map -> result.success(map) }
                                .onFailure { err ->
                                    result.error("RECORD_STOP_ERROR", err.message, null)
                                }
                        }
                    }

                    "updateFaces" -> {
                        val raw = call.argument<List<List<Double>>>("faces")
                        if (raw == null) {
                            engine.clearExternalFaces()
                        } else {
                            val rects = raw.mapNotNull { r ->
                                if (r.size >= 4) {
                                    floatArrayOf(
                                        r[0].toFloat(),
                                        r[1].toFloat(),
                                        r[2].toFloat(),
                                        r[3].toFloat(),
                                    )
                                } else null
                            }
                            engine.updateFaces(rects)
                        }
                        result.success(null)
                    }

                    "setEffect" -> {
                        val effect = call.argument<Int>("effect") ?: 0
                        engine.setEffect(effect)
                        result.success(null)
                    }

                    "setIntensity" -> {
                        val intensity = (call.argument<Double>("intensity") ?: 0.7).toFloat()
                        engine.setIntensity(intensity)
                        result.success(null)
                    }

                    "setDisabledFaces" -> {
                        val ids = call.argument<List<Int>>("disabledIds") ?: emptyList()
                        engine.setDisabledFaces(ids)
                        result.success(null)
                    }

                    "setAudioAnonymization" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        engine.setAudioAnonymization(enabled)
                        result.success(null)
                    }

                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SYSTEM_IO_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getAvailableBytes" -> {
                        val path = call.argument<String>("path") ?: filesDir.absolutePath
                        try {
                            val target = File(path).let { if (it.exists()) it else filesDir }
                            val stat = StatFs(target.absolutePath)
                            result.success(stat.availableBytes)
                        } catch (t: Throwable) {
                            result.error("STAT_ERROR", t.message, null)
                        }
                    }

                    "exportFile" -> {
                        val sourcePath = call.argument<String>("sourcePath")
                        val fileName = call.argument<String>("fileName")
                        val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                        if (sourcePath.isNullOrBlank() || fileName.isNullOrBlank()) {
                            result.error("INVALID_ARGS", "sourcePath ve fileName gerekli", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val exported = exportCleanFile(File(sourcePath), fileName, mimeType)
                            result.success(exported)
                        } catch (t: Throwable) {
                            result.error("EXPORT_ERROR", t.message, null)
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }

    private fun exportCleanFile(src: File, fileName: String, mimeType: String): String {
        require(src.exists()) { "Kaynak dosya bulunamadi" }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = applicationContext.contentResolver
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
                put(MediaStore.MediaColumns.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/AnonimCam")
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: error("MediaStore kaydi olusturulamadi")
            resolver.openOutputStream(uri)?.use { out ->
                FileInputStream(src).use { input -> input.copyTo(out, bufferSize = 64 * 1024) }
            } ?: error("Cikis akisi acilamadi")
            val done = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
            resolver.update(uri, done, null, null)
            return "Download/AnonimCam/$fileName"
        } else {
            val base = getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS) ?: filesDir
            val dir = File(base, "AnonimCam").apply { if (!exists()) mkdirs() }
            val dst = File(dir, fileName)
            FileInputStream(src).use { input ->
                FileOutputStream(dst).use { out -> input.copyTo(out, bufferSize = 64 * 1024) }
            }
            return dst.absolutePath
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_RECORD_AUDIO) {
            val action = pendingAudioPermAction
            pendingAudioPermAction = null
            action?.invoke()
        }
    }

    override fun onDestroy() {
        pendingAudioPermAction = null
        videoEngine?.release()
        videoEngine = null
        super.onDestroy()
    }

    companion object {
        private const val REQ_RECORD_AUDIO = 4201
        const val METHOD_CHANNEL = "com.anonimcam.anonimcam/video_recorder"
        const val EVENT_CHANNEL = "com.anonimcam.anonimcam/video_recorder_events"
        const val SYSTEM_IO_CHANNEL = "com.anonimcam.anonimcam/system_io"
    }
}
