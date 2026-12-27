package com.anonimcam.anonimcam.video

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaRecorder
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Mikrofondan ham PCM alip AAC-LC formatinda MediaCodec ile kodlayarak
 * Mp4MuxerController'a yazar. Video ile ayni monotonik saat tabanini kullanir.
 */
class AudioRecorderEncoder(
    private val muxer: Mp4MuxerController,
    private val startTimeNs: Long,
    initialPitchShift: Boolean = false,
) {
    private val running = AtomicBoolean(false)
    private var worker: Thread? = null

    @Volatile
    var pitchShiftEnabled: Boolean = initialPitchShift

    @SuppressLint("MissingPermission")
    fun start(): Boolean {
        val minBuf = AudioRecord.getMinBufferSize(
            SAMPLE_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        if (minBuf <= 0) {
            muxer.disableAudio()
            return false
        }

        val bufferSize = maxOf(minBuf * 2, SAMPLES_PER_FRAME * 2 * 4)
        val audioRecord = try {
            AudioRecord(
                MediaRecorder.AudioSource.MIC,
                SAMPLE_RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                bufferSize,
            )
        } catch (_: Throwable) {
            muxer.disableAudio()
            return false
        }
        if (audioRecord.state != AudioRecord.STATE_INITIALIZED) {
            audioRecord.release()
            muxer.disableAudio()
            return false
        }

        val codec = try {
            val format = MediaFormat.createAudioFormat(
                MediaFormat.MIMETYPE_AUDIO_AAC,
                SAMPLE_RATE,
                1,
            ).apply {
                setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
                setInteger(MediaFormat.KEY_BIT_RATE, BITRATE)
                setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, bufferSize)
            }
            MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC).also {
                it.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
                it.start()
            }
        } catch (_: Throwable) {
            audioRecord.release()
            muxer.disableAudio()
            return false
        }

        running.set(true)
        worker = Thread({
            val pcmBuffer = ByteArray(SAMPLES_PER_FRAME * 2)
            val bufferInfo = MediaCodec.BufferInfo()
            val pitchShifter = PitchShifter()
            var wasPitchShifting = false
            try {
                audioRecord.startRecording()
                while (running.get()) {
                    val read = audioRecord.read(pcmBuffer, 0, pcmBuffer.size)
                    if (read > 0) {
                        val anonymize = pitchShiftEnabled
                        if (anonymize) {
                            if (!wasPitchShifting) pitchShifter.reset()
                            pitchShifter.processInPlace(pcmBuffer, read)
                        }
                        wasPitchShifting = anonymize
                        val inputIndex = codec.dequeueInputBuffer(TIMEOUT_US)
                        if (inputIndex >= 0) {
                            val inputBuf = codec.getInputBuffer(inputIndex)
                            inputBuf?.clear()
                            inputBuf?.put(pcmBuffer, 0, read)
                            val ptsUs = (System.nanoTime() - startTimeNs).coerceAtLeast(0L) / 1000L
                            codec.queueInputBuffer(inputIndex, 0, read, ptsUs, 0)
                        }
                    }
                    drainEncoder(codec, bufferInfo, endOfStream = false)
                }

                // End of stream gonder ve kalan paketleri bosalt.
                val eosIndex = codec.dequeueInputBuffer(TIMEOUT_US)
                if (eosIndex >= 0) {
                    val ptsUs = (System.nanoTime() - startTimeNs).coerceAtLeast(0L) / 1000L
                    codec.queueInputBuffer(eosIndex, 0, 0, ptsUs, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                }
                drainEncoder(codec, bufferInfo, endOfStream = true)
            } catch (_: Throwable) {
                muxer.disableAudio()
            } finally {
                try {
                    audioRecord.stop()
                } catch (_: Throwable) {
                }
                audioRecord.release()
                try {
                    codec.stop()
                } catch (_: Throwable) {
                }
                codec.release()
            }
        }, "AnonimCamAudio").apply { start() }
        return true
    }

    private fun drainEncoder(
        codec: MediaCodec,
        bufferInfo: MediaCodec.BufferInfo,
        endOfStream: Boolean,
    ) {
        var attempts = 0
        while (true) {
            val outIndex = codec.dequeueOutputBuffer(bufferInfo, if (endOfStream) TIMEOUT_US else 0L)
            when {
                outIndex == MediaCodec.INFO_TRY_AGAIN_LATER -> {
                    if (!endOfStream || ++attempts > 20) return
                }
                outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                    muxer.setAudioFormat(codec.outputFormat)
                }
                outIndex >= 0 -> {
                    val outBuf = codec.getOutputBuffer(outIndex)
                    if (outBuf != null && (bufferInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0 && bufferInfo.size > 0) {
                        outBuf.position(bufferInfo.offset)
                        outBuf.limit(bufferInfo.offset + bufferInfo.size)
                        muxer.writeAudioSample(outBuf, bufferInfo)
                    }
                    codec.releaseOutputBuffer(outIndex, false)
                    if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) return
                }
                else -> return
            }
        }
    }

    fun stop() {
        running.set(false)
        worker?.join(2000L)
        worker = null
    }

    companion object {
        private const val SAMPLE_RATE = 44_100
        private const val BITRATE = 128_000
        private const val SAMPLES_PER_FRAME = 1024
        private const val TIMEOUT_US = 10_000L
    }
}
