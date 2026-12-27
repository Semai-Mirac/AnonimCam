package com.anonimcam.anonimcam.video

import android.media.MediaCodec
import android.media.MediaFormat
import android.media.MediaMuxer
import java.io.File
import java.nio.ByteBuffer

/**
 * Thread-safe MediaMuxer sarmalayicisi.
 * Video ve (varsa) ses formati geldiginde start() cagirir.
 * Monoton timestamp garanti ederek MediaMuxer cokmelerini onler;
 * stop() sirasinda moov atomunun yazilmasini saglar.
 */
class Mp4MuxerController(
    private val outputPath: String,
    private val expectAudio: Boolean,
) {
    private val partPath = "$outputPath.part"
    private val muxer = MediaMuxer(partPath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
    private val lock = Any()

    private var videoTrack = -1
    private var audioTrack = -1
    private var audioDisabled = !expectAudio
    private var started = false
    private var released = false

    private var lastVideoPtsUs = -1L
    private var lastAudioPtsUs = -1L
    private var videoSampleCount = 0

    fun setVideoFormat(format: MediaFormat) {
        synchronized(lock) {
            if (released || videoTrack >= 0) return
            videoTrack = muxer.addTrack(format)
            tryStartLocked()
        }
    }

    fun setAudioFormat(format: MediaFormat) {
        synchronized(lock) {
            if (released || audioTrack >= 0 || audioDisabled) return
            audioTrack = muxer.addTrack(format)
            tryStartLocked()
        }
    }

    fun disableAudio() {
        synchronized(lock) {
            if (released || audioTrack >= 0) return
            audioDisabled = true
            tryStartLocked()
        }
    }

    private fun tryStartLocked() {
        if (started) return
        val audioReady = audioDisabled || audioTrack >= 0
        if (videoTrack >= 0 && audioReady) {
            muxer.start()
            started = true
        }
    }

    fun writeVideoSample(buffer: ByteBuffer, info: MediaCodec.BufferInfo) {
        synchronized(lock) {
            if (!started || released || videoTrack < 0 || info.size <= 0) return
            val adjustedPts = if (info.presentationTimeUs <= lastVideoPtsUs) {
                lastVideoPtsUs + 1L
            } else {
                info.presentationTimeUs
            }
            lastVideoPtsUs = adjustedPts
            val safeInfo = MediaCodec.BufferInfo().apply {
                set(info.offset, info.size, adjustedPts, info.flags)
            }
            muxer.writeSampleData(videoTrack, buffer, safeInfo)
            videoSampleCount++
        }
    }

    fun writeAudioSample(buffer: ByteBuffer, info: MediaCodec.BufferInfo) {
        synchronized(lock) {
            if (!started || released || audioTrack < 0 || info.size <= 0) return
            val adjustedPts = if (info.presentationTimeUs <= lastAudioPtsUs) {
                lastAudioPtsUs + 1L
            } else {
                info.presentationTimeUs
            }
            lastAudioPtsUs = adjustedPts
            val safeInfo = MediaCodec.BufferInfo().apply {
                set(info.offset, info.size, adjustedPts, info.flags)
            }
            muxer.writeSampleData(audioTrack, buffer, safeInfo)
        }
    }

    /**
     * Muxer'i kapatir ve gecici `.part` dosyasini nihai MP4 yoluna tasir.
     * Donus: dosya basariyla olusturulduysa true.
     */
    fun stopAndFinalize(): Boolean {
        synchronized(lock) {
            if (released) return false
            released = true
            var ok = false
            try {
                if (started && videoSampleCount > 0) {
                    muxer.stop()
                    ok = true
                }
            } catch (_: Throwable) {
                ok = false
            } finally {
                try {
                    muxer.release()
                } catch (_: Throwable) {
                }
            }

            val partFile = File(partPath)
            val outFile = File(outputPath)
            if (ok && partFile.exists() && partFile.length() > 0L) {
                if (outFile.exists()) outFile.delete()
                ok = partFile.renameTo(outFile)
            } else {
                if (partFile.exists()) partFile.delete()
            }
            return ok
        }
    }
}
