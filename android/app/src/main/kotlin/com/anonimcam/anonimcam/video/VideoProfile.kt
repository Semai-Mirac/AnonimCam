package com.anonimcam.anonimcam.video

import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaFormat

/**
 * Hedeflenen video kayit profili (portrait: width <= height).
 * Cihaz H.264 encoder destegine gore otomatik fallback uygulanir.
 */
data class VideoProfile(
    val width: Int,
    val height: Int,
    val fps: Int,
    val bitrate: Int,
) {
    companion object {
        private val CANDIDATES = listOf(
            VideoProfile(1080, 1920, 60, 16_000_000),
            VideoProfile(1080, 1920, 30, 10_000_000),
            VideoProfile(720, 1280, 30, 6_000_000),
        )

        fun resolve(requestedWidth: Int, requestedHeight: Int, requestedFps: Int): VideoProfile {
            val w = minOf(requestedWidth, requestedHeight)
            val h = maxOf(requestedWidth, requestedHeight)
            val preferred = VideoProfile(
                width = w,
                height = h,
                fps = requestedFps,
                bitrate = when {
                    w >= 1080 && requestedFps >= 60 -> 16_000_000
                    w >= 1080 -> 10_000_000
                    else -> 6_000_000
                },
            )
            val list = buildList {
                add(preferred)
                for (c in CANDIDATES) {
                    if (c.width < preferred.width ||
                        (c.width == preferred.width && c.fps < preferred.fps)
                    ) {
                        add(c)
                    }
                }
            }

            val caps = findAvcEncoderCapabilities()
            if (caps != null) {
                for (p in list) {
                    if (isSupported(caps, p)) return p
                }
            }
            return VideoProfile(720, 1280, 30, 6_000_000)
        }

        private fun findAvcEncoderCapabilities(): MediaCodecInfo.VideoCapabilities? {
            val codecs = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
            for (info in codecs) {
                if (!info.isEncoder) continue
                if (info.supportedTypes.any { it.equals(MediaFormat.MIMETYPE_VIDEO_AVC, ignoreCase = true) }) {
                    return info.getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_AVC).videoCapabilities
                }
            }
            return null
        }

        private fun isSupported(caps: MediaCodecInfo.VideoCapabilities, p: VideoProfile): Boolean {
            return try {
                // Portrait (w, h) ve bazi eski donanimlarda landscape (h, w) olarak kontrol edilir.
                caps.areSizeAndRateSupported(p.width, p.height, p.fps.toDouble()) ||
                    caps.areSizeAndRateSupported(p.height, p.width, p.fps.toDouble())
            } catch (_: Throwable) {
                false
            }
        }
    }
}
