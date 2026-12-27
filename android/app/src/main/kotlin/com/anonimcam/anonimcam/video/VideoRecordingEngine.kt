package com.anonimcam.anonimcam.video

import android.Manifest
import android.annotation.SuppressLint
import android.content.pm.PackageManager
import android.graphics.RectF
import android.graphics.SurfaceTexture
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.util.Size
import android.view.Surface
import androidx.activity.ComponentActivity
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.core.content.ContextCompat
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.face.FaceDetection
import com.google.mlkit.vision.face.FaceDetector
import com.google.mlkit.vision.face.FaceDetectorOptions
import io.flutter.view.TextureRegistry
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.max
import kotlin.math.min

/**
 * Android native video kayit motoru:
 * CameraX -> SurfaceTexture (OES) -> OpenGL ES GLSL Shader -> MediaCodec (H.264 InputSurface)
 * + AudioRecord (AAC) -> MediaMuxer (MP4).
 *
 * Ayrica ayni anonimlestirilmis kareler Flutter TextureEntry yuzeyine cizilir;
 * yesil takip cerceveleri videoya ASLA basilmaz, yalnizca EventChannel ile UI'a gonderilir.
 */
class VideoRecordingEngine(
    private val activity: ComponentActivity,
    private val textureRegistry: TextureRegistry,
    private val onEvent: (Map<String, Any?>) -> Unit,
) {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val isRecording = AtomicBoolean(false)

    // Thread-safe shader parametreleri
    @Volatile
    private var effectIndex: Int = 0

    @Volatile
    private var intensity: Float = 0.7f

    @Volatile
    private var isFrontCamera: Boolean = false

    @Volatile
    private var audioAnonymization: Boolean = false

    private val disabledIdsRef = AtomicReference<Set<Int>>(emptySet())
    private val externalFacesRef = AtomicReference<List<FloatArray>?>(null)
    private val nativeFacesRef = AtomicReference<List<FloatArray>>(emptyList())

    private var glThread: HandlerThread? = null
    private var glHandler: Handler? = null
    private var analysisExecutor: ExecutorService? = null

    private var eglCore: EglCore? = null
    private var shader: FaceShaderProgram? = null
    private var oesTextureId: Int = 0
    private var cameraSurfaceTexture: SurfaceTexture? = null
    private var cameraSurface: Surface? = null

    private var previewEntry: TextureRegistry.SurfaceTextureEntry? = null
    private var previewSurface: Surface? = null
    private var previewEglSurface: android.opengl.EGLSurface? = null

    private var videoCodec: MediaCodec? = null
    private var encoderInputSurface: Surface? = null
    private var encoderEglSurface: android.opengl.EGLSurface? = null
    private var muxer: Mp4MuxerController? = null
    private var audioEncoder: AudioRecorderEncoder? = null
    private var cameraProvider: ProcessCameraProvider? = null
    private var faceDetector: FaceDetector? = null

    private var activeProfile: VideoProfile = VideoProfile(720, 1280, 30, 6_000_000)
    private var previewWidth: Int = 360
    private var previewHeight: Int = 640
    private var outputPath: String = ""
    private var startTimeNs: Long = 0L
    private var lastFrameNs: Long = 0L

    private val texMatrix = FloatArray(16)
    private val bufferInfo = MediaCodec.BufferInfo()
    private val tracker = NativeFaceTracker()

    fun setEffect(effect: Int) {
        effectIndex = effect.coerceIn(0, 3)
    }

    fun setIntensity(value: Float) {
        intensity = value.coerceIn(0f, 1f)
    }

    fun setDisabledFaces(ids: List<Int>) {
        disabledIdsRef.set(ids.toSet())
    }

    fun setAudioAnonymization(enabled: Boolean) {
        audioAnonymization = enabled
        audioEncoder?.pitchShiftEnabled = enabled
    }

    /**
     * Flutter'dan gelen normalize [left, top, right, bottom] yuz kutularini
     * thread-safe AtomicReference uzerinden shader'a aktarir.
     */
    fun updateFaces(rects: List<FloatArray>) {
        externalFacesRef.set(rects)
    }

    fun clearExternalFaces() {
        externalFacesRef.set(null)
    }

    fun startRecording(
        outputPath: String,
        requestedWidth: Int,
        requestedHeight: Int,
        requestedFps: Int,
        isFrontCamera: Boolean,
        effect: Int,
        intensity: Float,
        disabledIds: List<Int>,
        highAccuracy: Boolean,
        enableAudio: Boolean,
        audioAnonymization: Boolean = false,
        callback: (Result<Map<String, Any?>>) -> Unit,
    ) {
        if (!isRecording.compareAndSet(false, true)) {
            callback(Result.failure(IllegalStateException("Kayit zaten devam ediyor")))
            return
        }

        this.outputPath = outputPath
        this.isFrontCamera = isFrontCamera
        this.effectIndex = effect.coerceIn(0, 3)
        this.intensity = intensity.coerceIn(0f, 1f)
        this.audioAnonymization = audioAnonymization
        this.disabledIdsRef.set(disabledIds.toSet())
        this.externalFacesRef.set(null)
        this.nativeFacesRef.set(emptyList())
        this.tracker.reset()

        val profile = VideoProfile.resolve(requestedWidth, requestedHeight, requestedFps)
        this.activeProfile = profile
        this.startTimeNs = System.nanoTime()
        this.lastFrameNs = 0L

        val hasAudioPerm = enableAudio && ContextCompat.checkSelfPermission(
            activity,
            Manifest.permission.RECORD_AUDIO,
        ) == PackageManager.PERMISSION_GRANTED

        val thread = HandlerThread("AnonimCamGL").also { it.start() }
        glThread = thread
        val handler = Handler(thread.looper)
        glHandler = handler
        analysisExecutor = Executors.newSingleThreadExecutor()

        faceDetector = FaceDetection.getClient(
            FaceDetectorOptions.Builder()
                .setPerformanceMode(
                    if (highAccuracy) FaceDetectorOptions.PERFORMANCE_MODE_ACCURATE
                    else FaceDetectorOptions.PERFORMANCE_MODE_FAST,
                )
                .enableTracking()
                .setMinFaceSize(0.075f)
                .build(),
        )

        handler.post {
            try {
                // 1. Muxer ve Video Encoder (H.264/AVC + InputSurface)
                val mp4Muxer = Mp4MuxerController(outputPath, expectAudio = hasAudioPerm)
                muxer = mp4Muxer

                val videoFormat = MediaFormat.createVideoFormat(
                    MediaFormat.MIMETYPE_VIDEO_AVC,
                    profile.width,
                    profile.height,
                ).apply {
                    setInteger(
                        MediaFormat.KEY_COLOR_FORMAT,
                        MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface,
                    )
                    setInteger(MediaFormat.KEY_BIT_RATE, profile.bitrate)
                    setInteger(MediaFormat.KEY_FRAME_RATE, profile.fps)
                    setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
                }

                val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
                codec.configure(videoFormat, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
                val inputSurface = codec.createInputSurface()
                codec.start()
                videoCodec = codec
                encoderInputSurface = inputSurface

                // 2. EGL Context + GLSL Shader
                val egl = EglCore()
                eglCore = egl
                val encEglSurface = egl.createWindowSurface(inputSurface)
                encoderEglSurface = encEglSurface
                egl.makeCurrent(encEglSurface)

                shader = FaceShaderProgram()
                oesTextureId = FaceShaderProgram.createOesTexture()

                // 3. Kamera OES SurfaceTexture
                val camTex = SurfaceTexture(oesTextureId).apply {
                    setDefaultBufferSize(profile.width, profile.height)
                    setOnFrameAvailableListener({ onCameraFrameAvailable() }, handler)
                }
                cameraSurfaceTexture = camTex
                cameraSurface = Surface(camTex)

                // 4. Flutter onizleme TextureEntry (opsiyonel, GPU ciktisini canli gosterir)
                // ESKİ KOD:
                // entry.surfaceTexture().setDefaultBufferSize(profile.width, profile.height)
                //
                // DEĞİŞİKLİK NEDENİ:
                // MP4 video encoder tam çözünürlükte (ör. 1080x1920) çizilirken, telefon
                // ekranındaki canlı önizleme Texture yüzeyinin de ikinci kez tam 1080x1920
                // çözünürlükte shader çalıştırması mobil GPU yükünü ikiye katlıyordu.
                // Önizleme tamponu yarı çözünürlüğe (ör. 540x960) indirilerek kayıt kalitesi
                // hiç düşürülmeden önizleme piksel yükü 4 kat azaltıldı.
                previewWidth = (profile.width / 2).coerceAtLeast(360)
                previewHeight = (profile.height / 2).coerceAtLeast(640)
                var textureId = -1L
                val entryReady = java.util.concurrent.CountDownLatch(1)
                mainHandler.post {
                    try {
                        val entry = textureRegistry.createSurfaceTexture()
                        entry.surfaceTexture().setDefaultBufferSize(previewWidth, previewHeight)
                        previewEntry = entry
                        previewSurface = Surface(entry.surfaceTexture())
                        textureId = entry.id()
                    } finally {
                        entryReady.countDown()
                    }
                }
                entryReady.await()

                previewSurface?.let { ps ->
                    previewEglSurface = egl.createWindowSurface(ps)
                }

                // 5. Ses encoder (mikrofon AAC; opsiyonel ses anonimlestirme kancasi)
                if (hasAudioPerm) {
                    val audio = AudioRecorderEncoder(
                        muxer = mp4Muxer,
                        startTimeNs = startTimeNs,
                        initialPitchShift = this.audioAnonymization,
                    )
                    audioEncoder = audio
                    audio.start()
                } else {
                    mp4Muxer.disableAudio()
                }

                // 6. CameraX baglama (main thread'de yapilir)
                mainHandler.post {
                    bindCameraX(profile, camTex) { bindResult ->
                        if (bindResult.isSuccess) {
                            callback(
                                Result.success(
                                    mapOf(
                                        "textureId" to textureId,
                                        "width" to profile.width,
                                        "height" to profile.height,
                                        "fps" to profile.fps,
                                        "audioEnabled" to hasAudioPerm,
                                    ),
                                ),
                            )
                        } else {
                            val err = bindResult.exceptionOrNull()
                                ?: IllegalStateException("CameraX baslatilamadi")
                            stopInternal()
                            callback(Result.failure(err))
                        }
                    }
                }
            } catch (t: Throwable) {
                stopInternal()
                mainHandler.post { callback(Result.failure(t)) }
            }
        }
    }

    private fun bindCameraX(
        profile: VideoProfile,
        camTex: SurfaceTexture,
        done: (Result<Unit>) -> Unit,
    ) {
        val future = ProcessCameraProvider.getInstance(activity)
        future.addListener(
            {
                try {
                    val provider = future.get()
                    cameraProvider = provider
                    provider.unbindAll()

                    val resSelector = ResolutionSelector.Builder()
                        .setResolutionStrategy(
                            ResolutionStrategy(
                                Size(profile.width, profile.height),
                                ResolutionStrategy.FALLBACK_RULE_CLOSEST_LOWER_THEN_HIGHER,
                            ),
                        )
                        .build()

                    val preview = Preview.Builder()
                        .setResolutionSelector(resSelector)
                        .build()
                    preview.setSurfaceProvider { request ->
                        val size = request.resolution
                        camTex.setDefaultBufferSize(size.width, size.height)
                        val surface = cameraSurface
                        if (surface != null) {
                            request.provideSurface(surface, ContextCompat.getMainExecutor(activity)) {}
                        } else {
                            request.willNotProvideSurface()
                        }
                    }

                    // ESKİ KOD:
                    // val analysis = ImageAnalysis.Builder()
                    //     .setResolutionSelector(resSelector)
                    //     .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                    //     .setOutputImageFormat(ImageAnalysis.OUTPUT_IMAGE_FORMAT_YUV_420_888)
                    //     .build()
                    //
                    // DEĞİŞİKLİK NEDENİ:
                    // `ImageAnalysis` katmanına `Preview` ile aynı yüksek çözünürlüklü
                    // `resSelector` (1080x1920) verildiğinde ML Kit her karede ~2 milyon pikseli
                    // taradığı için tespit gecikmesi 120+ ms'ye çıkıyor ve yüz kutusu hareketin
                    // gerisinde kalıyordu. Video kaydı 1080p kalırken AI analizi için ayrı bir
                    // 480x640 seçici tanımlanarak tespit hızı ~6-7 kat artırıldı.
                    val analysisResSelector = ResolutionSelector.Builder()
                        .setResolutionStrategy(
                            ResolutionStrategy(
                                Size(480, 640),
                                ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER,
                            ),
                        )
                        .build()

                    val analysis = ImageAnalysis.Builder()
                        .setResolutionSelector(analysisResSelector)
                        .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                        .setOutputImageFormat(ImageAnalysis.OUTPUT_IMAGE_FORMAT_YUV_420_888)
                        .build()
                    analysisExecutor?.let { exec ->
                        analysis.setAnalyzer(exec) { proxy -> analyzeFrame(proxy) }
                    }

                    val selector = if (isFrontCamera) {
                        CameraSelector.DEFAULT_FRONT_CAMERA
                    } else {
                        CameraSelector.DEFAULT_BACK_CAMERA
                    }

                    provider.bindToLifecycle(activity, selector, preview, analysis)
                    done(Result.success(Unit))
                } catch (t: Throwable) {
                    done(Result.failure(t))
                }
            },
            ContextCompat.getMainExecutor(activity),
        )
    }

    @SuppressLint("UnsafeOptInUsageError")
    private fun analyzeFrame(proxy: ImageProxy) {
        val mediaImage = proxy.image
        val detector = faceDetector
        if (mediaImage == null || detector == null || !isRecording.get()) {
            proxy.close()
            return
        }

        val rotation = proxy.imageInfo.rotationDegrees
        val uprightW = if (rotation == 90 || rotation == 270) proxy.height else proxy.width
        val uprightH = if (rotation == 90 || rotation == 270) proxy.width else proxy.height
        val input = InputImage.fromMediaImage(mediaImage, rotation)

        detector.process(input)
            .addOnSuccessListener { faces ->
                val raw = faces.map { f ->
                    val b = f.boundingBox
                    var l = b.left.toFloat() / uprightW
                    var r = b.right.toFloat() / uprightW
                    val t = b.top.toFloat() / uprightH
                    val bt = b.bottom.toFloat() / uprightH
                    if (isFrontCamera) {
                        val nl = 1f - r
                        val nr = 1f - l
                        l = nl
                        r = nr
                    }
                    RawNativeFace(RectF(l, t, r, bt), f.trackingId)
                }

                val tracked = tracker.update(raw, System.nanoTime() / 1_000_000L)
                val disabled = disabledIdsRef.get()
                val anonymized = tracked
                    .filter { !disabled.contains(it.id) }
                    .map { floatArrayOf(it.rect.left, it.rect.top, it.rect.right, it.rect.bottom) }

                nativeFacesRef.set(anonymized)

                // Yesil takip cerceveleri icin sadece UI tarafina gonderilir (MP4'e basilmaz).
                val eventFaces = tracked.map {
                    mapOf(
                        "id" to it.id,
                        "left" to it.rect.left.toDouble(),
                        "top" to it.rect.top.toDouble(),
                        "right" to it.rect.right.toDouble(),
                        "bottom" to it.rect.bottom.toDouble(),
                        "isStale" to it.isStale,
                    )
                }
                mainHandler.post {
                    if (isRecording.get()) {
                        onEvent(mapOf("type" to "faces", "faces" to eventFaces))
                    }
                }
            }
            .addOnCompleteListener {
                proxy.close()
            }
    }

    private fun onCameraFrameAvailable() {
        if (!isRecording.get()) return
        val egl = eglCore ?: return
        val shaderProg = shader ?: return
        val camTex = cameraSurfaceTexture ?: return
        val encSurface = encoderEglSurface ?: return
        val codec = videoCodec ?: return

        try {
            egl.makeCurrent(encSurface)
            camTex.updateTexImage()
            camTex.getTransformMatrix(texMatrix)

            val faces = externalFacesRef.get() ?: nativeFacesRef.get()
            val curEffect = effectIndex
            val curIntensity = intensity

            // 1. Video encoder InputSurface'e ciz (kalici bake-in, yesil cerceve yok)
            shaderProg.draw(
                oesTextureId = oesTextureId,
                texMatrix = texMatrix,
                viewportWidth = activeProfile.width,
                viewportHeight = activeProfile.height,
                faces = faces,
                effect = curEffect,
                intensity = curIntensity,
                mirrorX = false,
            )

            val nowNs = System.nanoTime()
            val ptsNs = max(0L, nowNs - startTimeNs).let { p ->
                if (p <= lastFrameNs) lastFrameNs + 1_000L else p
            }
            lastFrameNs = ptsNs
            egl.setPresentationTime(encSurface, ptsNs)
            egl.swapBuffers(encSurface)
            drainVideoEncoder(codec, endOfStream = false)

            // 2. Flutter onizleme TextureEntry yuzeyine ciz (canli WYSIWYG)
            previewEglSurface?.let { ps ->
                egl.makeCurrent(ps)
                // ESKİ KOD:
                // viewportWidth = activeProfile.width,
                // viewportHeight = activeProfile.height,
                //
                // DEĞİŞİKLİK NEDENİ:
                // Kayıt dosyası yukarıda tam çözünürlükte (`activeProfile.width x height`)
                // işlendiği için canlı önizleme yüzeyi yarı çözünürlükte (`previewWidth x previewHeight`)
                // çizilerek GPU dolum (fill-rate) darboğazı önlendi.
                shaderProg.draw(
                    oesTextureId = oesTextureId,
                    texMatrix = texMatrix,
                    viewportWidth = previewWidth,
                    viewportHeight = previewHeight,
                    faces = faces,
                    effect = curEffect,
                    intensity = curIntensity,
                    mirrorX = false,
                )
                egl.swapBuffers(ps)
            }
        } catch (_: Throwable) {
            // Tek kare hatasi tum kaydi bozmasin.
        }
    }

    private fun drainVideoEncoder(codec: MediaCodec, endOfStream: Boolean) {
        val m = muxer ?: return
        var attempts = 0
        while (true) {
            val outIndex = codec.dequeueOutputBuffer(bufferInfo, if (endOfStream) 10_000L else 0L)
            when {
                outIndex == MediaCodec.INFO_TRY_AGAIN_LATER -> {
                    if (!endOfStream || ++attempts > 30) return
                }
                outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                    m.setVideoFormat(codec.outputFormat)
                }
                outIndex >= 0 -> {
                    val outBuf = codec.getOutputBuffer(outIndex)
                    if (outBuf != null &&
                        (bufferInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0 &&
                        bufferInfo.size > 0
                    ) {
                        outBuf.position(bufferInfo.offset)
                        outBuf.limit(bufferInfo.offset + bufferInfo.size)
                        m.writeVideoSample(outBuf, bufferInfo)
                    }
                    codec.releaseOutputBuffer(outIndex, false)
                    if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) return
                }
                else -> return
            }
        }
    }

    fun stopRecording(callback: (Result<Map<String, Any?>>) -> Unit) {
        if (!isRecording.get()) {
            callback(Result.failure(IllegalStateException("Aktif kayit yok")))
            return
        }
        val durationMs = ((System.nanoTime() - startTimeNs) / 1_000_000L).coerceAtLeast(0L)
        val path = outputPath
        val profile = activeProfile

        val handler = glHandler
        if (handler == null) {
            val ok = stopInternal()
            callback(
                if (ok) Result.success(
                    mapOf("path" to path, "width" to profile.width, "height" to profile.height, "fps" to profile.fps, "durationMs" to durationMs),
                )
                else Result.failure(IllegalStateException("Video kaydedilemedi")),
            )
            return
        }

        // CameraX once main thread'de durdurulur, sonra GL thread encoder + muxer kapatir.
        mainHandler.post {
            try {
                cameraProvider?.unbindAll()
            } catch (_: Throwable) {
            }
            handler.post {
                val ok = stopInternal()
                mainHandler.post {
                    if (ok) {
                        callback(
                            Result.success(
                                mapOf(
                                    "path" to path,
                                    "width" to profile.width,
                                    "height" to profile.height,
                                    "fps" to profile.fps,
                                    "durationMs" to durationMs,
                                ),
                            ),
                        )
                    } else {
                        callback(Result.failure(IllegalStateException("Video dosyasi olusturulamadi")))
                    }
                }
            }
        }
    }

    private fun stopInternal(): Boolean {
        isRecording.set(false)

        audioEncoder?.stop()
        audioEncoder = null

        videoCodec?.let { codec ->
            try {
                codec.signalEndOfInputStream()
                drainVideoEncoder(codec, endOfStream = true)
            } catch (_: Throwable) {
            }
            try {
                codec.stop()
            } catch (_: Throwable) {
            }
            codec.release()
        }
        videoCodec = null

        val finalized = muxer?.stopAndFinalize() ?: false
        muxer = null

        try {
            cameraSurfaceTexture?.setOnFrameAvailableListener(null)
            cameraSurface?.release()
            cameraSurfaceTexture?.release()
        } catch (_: Throwable) {
        }
        cameraSurface = null
        cameraSurfaceTexture = null

        eglCore?.let { egl ->
            egl.releaseSurface(previewEglSurface)
            egl.releaseSurface(encoderEglSurface)
            try {
                shader?.release()
            } catch (_: Throwable) {
            }
            egl.release()
        }
        previewEglSurface = null
        encoderEglSurface = null
        shader = null
        eglCore = null

        encoderInputSurface?.release()
        encoderInputSurface = null

        val pe = previewEntry
        val ps = previewSurface
        previewEntry = null
        previewSurface = null
        mainHandler.post {
            try {
                ps?.release()
                pe?.release()
                cameraProvider?.unbindAll()
            } catch (_: Throwable) {
            }
            cameraProvider = null
        }

        try {
            faceDetector?.close()
        } catch (_: Throwable) {
        }
        faceDetector = null

        analysisExecutor?.shutdownNow()
        analysisExecutor = null

        glThread?.quitSafely()
        glThread = null
        glHandler = null

        return finalized
    }

    fun release() {
        if (isRecording.get()) {
            stopInternal()
        }
    }

    // ---- Native FaceTracker (Dart tarafindaki FaceTracker ile ayni kurallar) ----

    private data class RawNativeFace(val rect: RectF, val trackingId: Int?)
    private data class TrackedNativeFace(val id: Int, val rect: RectF, val isStale: Boolean)
    // ESKİ KOD:
    // private data class Track(var rect: RectF, var lastSeenMs: Long, var seenThisFrame: Boolean = true)
    //
    // DEĞİŞİKLİK NEDENİ:
    // Kayıt sırasında hızlı hareketlerde maskenin yüzün gerisinde kalmaması için
    // hız vektörü (vx, vy) ve doğrusal ileri tahminleme (linear extrapolation) eklendi.
    private data class Track(
        var rect: RectF,
        var lastSeenMs: Long,
        var rawCenterX: Float = rect.centerX(),
        var rawCenterY: Float = rect.centerY(),
        var vx: Float = 0f,
        var vy: Float = 0f,
        var lastUpdateMs: Long = lastSeenMs,
        var seenThisFrame: Boolean = true,
    )

    private class NativeFaceTracker(
        private val expandFactor: Float = 0.14f,
        private val graceMs: Long = 250L,
        private val minAlpha: Float = 0.45f,
        private val maxAlpha: Float = 0.90f,
        private val predictionLeadMs: Float = 28f,
    ) {
        private val tracks = mutableMapOf<Int, Track>()
        private val alias = mutableMapOf<Int, Int>()
        private var nextSyntheticId = -1

        fun reset() {
            tracks.clear()
            alias.clear()
            nextSyntheticId = -1
        }

        fun update(detections: List<RawNativeFace>, nowMs: Long): List<TrackedNativeFace> {
            tracks.values.forEach { it.seenThisFrame = false }
            val pending = mutableListOf<RawNativeFace>()
            for (d in detections) {
                val tid = d.trackingId
                val stable = if (tid == null) null else alias[tid]
                if (stable != null && tracks.containsKey(stable)) {
                    apply(stable, expand(d.rect), nowMs)
                } else {
                    pending.add(d)
                }
            }
            for (d in pending) {
                val expanded = expand(d.rect)
                val match = bestLostMatch(expanded)
                val stable = match ?: d.trackingId ?: nextSyntheticId--
                if (d.trackingId != null) alias[d.trackingId] = stable
                apply(stable, expanded, nowMs)
            }
            tracks.entries.removeAll { (_, t) -> nowMs - t.lastSeenMs > graceMs }
            alias.entries.removeAll { (_, stable) -> !tracks.containsKey(stable) }
            for (t in tracks.values) {
                if (!t.seenThisFrame) {
                    val dt = (nowMs - t.lastUpdateMs).coerceIn(0L, graceMs).toFloat()
                    if (dt > 0f && (t.vx != 0f || t.vy != 0f)) {
                        t.rect = shiftClamped(t.rect, t.vx * dt, t.vy * dt)
                        t.vx *= 0.85f
                        t.vy *= 0.85f
                    }
                    t.lastUpdateMs = nowMs
                }
            }
            return tracks.entries.map { (id, t) -> TrackedNativeFace(id, RectF(t.rect), !t.seenThisFrame) }
        }

        private fun apply(id: Int, expanded: RectF, nowMs: Long) {
            val t = tracks[id]
            if (t == null) {
                tracks[id] = Track(expanded, nowMs)
                return
            }
            val dt = nowMs - t.lastSeenMs
            if (dt in 1L..500L) {
                val maxV = 0.004f
                val instVx = ((expanded.centerX() - t.rawCenterX) / dt.toFloat()).coerceIn(-maxV, maxV)
                val instVy = ((expanded.centerY() - t.rawCenterY) / dt.toFloat()).coerceIn(-maxV, maxV)
                t.vx = if (t.vx == 0f) instVx else (t.vx * 0.4f + instVx * 0.6f)
                t.vy = if (t.vy == 0f) instVy else (t.vy * 0.4f + instVy * 0.6f)
            } else if (dt > 500L) {
                t.vx = 0f
                t.vy = 0f
            }

            val projected = if (predictionLeadMs > 0f && (t.vx != 0f || t.vy != 0f)) {
                shiftClamped(expanded, t.vx * predictionLeadMs, t.vy * predictionLeadMs)
            } else {
                expanded
            }

            val dx = projected.centerX() - t.rect.centerX()
            val dy = projected.centerY() - t.rect.centerY()
            val shift = kotlin.math.sqrt(dx * dx + dy * dy)
            val alpha = (minAlpha + shift * 4f).coerceIn(minAlpha, maxAlpha)
            t.rect = RectF(
                t.rect.left + (projected.left - t.rect.left) * alpha,
                t.rect.top + (projected.top - t.rect.top) * alpha,
                t.rect.right + (projected.right - t.rect.right) * alpha,
                t.rect.bottom + (projected.bottom - t.rect.bottom) * alpha,
            )
            t.rawCenterX = expanded.centerX()
            t.rawCenterY = expanded.centerY()
            t.lastSeenMs = nowMs
            t.lastUpdateMs = nowMs
            t.seenThisFrame = true
        }

        private fun shiftClamped(r: RectF, dx: Float, dy: Float): RectF {
            val w = r.width()
            val h = r.height()
            val left = (r.left + dx).coerceIn(0f, (1f - w).coerceAtLeast(0f))
            val top = (r.top + dy).coerceIn(0f, (1f - h).coerceAtLeast(0f))
            return RectF(left, top, left + w, top + h)
        }

        private fun expand(r: RectF): RectF {
            val dx = r.width() * expandFactor
            val dy = r.height() * expandFactor
            return RectF(
                (r.left - dx).coerceIn(0f, 1f),
                (r.top - dy).coerceIn(0f, 1f),
                (r.right + dx).coerceIn(0f, 1f),
                (r.bottom + dy).coerceIn(0f, 1f),
            )
        }

        private fun bestLostMatch(r: RectF): Int? {
            var best: Int? = null
            var bestIou = 0.35f
            for ((id, t) in tracks) {
                if (t.seenThisFrame) continue
                val v = iou(t.rect, r)
                if (v > bestIou) {
                    bestIou = v
                    best = id
                }
            }
            return best
        }

        private fun iou(a: RectF, b: RectF): Float {
            val l = max(a.left, b.left)
            val t = max(a.top, b.top)
            val r = min(a.right, b.right)
            val bt = min(a.bottom, b.bottom)
            if (r <= l || bt <= t) return 0f
            val inter = (r - l) * (bt - t)
            val union = a.width() * a.height() + b.width() * b.height() - inter
            return if (union <= 0f) 0f else inter / union
        }
    }
}
