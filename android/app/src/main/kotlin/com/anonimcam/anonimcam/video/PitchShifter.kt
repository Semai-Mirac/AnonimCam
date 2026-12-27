package com.anonimcam.anonimcam.video

import kotlin.math.PI
import kotlin.math.floor
import kotlin.math.sin

/**
 * Cihaz ici gercek zamanli PCM ses perdesi degistirici (Dual-Head Hann-Windowed Delay-Line Pitch Shifter).
 *
 * - Heap tahsisi yapmadan (zero-allocation) 16-bit Little-Endian mono PCM uzerinde calisir.
 * - Iki okuma kafasi arasinda 0.5 faz farki vardir:
 *     sin^2(pi * p) + sin^2(pi * (p + 0.5)) = sin^2 + cos^2 = 1.0
 *   boylece gecislerde tiklama (click/pop) olusmaz ve konusma anlasilirligi korunur.
 * - Varsayilan pitchRatio = 0.80f (~ -3.86 yarim ton, kalinlastirilmis anonim ses).
 */
class PitchShifter(
    private val pitchRatio: Float = 0.80f,
) {
    private val windowSize = WINDOW_SIZE
    private val bufferSize = WINDOW_SIZE * 2
    private val bufferMask = bufferSize - 1 // 2048 -> 2047 (2'nin kuvveti)
    private val ring = FloatArray(bufferSize)

    private var writeIndex = 0
    private var phaseA = 0.0
    private val phaseStep = (1.0 - pitchRatio.toDouble()) / windowSize.toDouble()
    private var lpState = 0f

    fun reset() {
        ring.fill(0f)
        writeIndex = 0
        phaseA = 0.0
        lpState = 0f
    }

    /**
     * [pcmBytes] icindeki ilk [byteCount] bayti (16-bit LE mono) yerinde (in-place) isler.
     */
    fun processInPlace(pcmBytes: ByteArray, byteCount: Int) {
        val sampleCount = byteCount / 2
        var byteIdx = 0
        for (i in 0 until sampleCount) {
            val lo = pcmBytes[byteIdx].toInt() and 0xFF
            val hi = pcmBytes[byteIdx + 1].toInt() // isaretli yuksek bayt
            val inSample = ((hi shl 8) or lo).toShort().toFloat() / 32768f

            ring[writeIndex] = inSample

            val phaseB = (phaseA + 0.5).let { if (it >= 1.0) it - 1.0 else it }
            val delayA = phaseA * windowSize
            val delayB = phaseB * windowSize

            val sampleA = readFractional(writeIndex - delayA)
            val sampleB = readFractional(writeIndex - delayB)

            // Hann penceresi: sin^2(pi * phase)
            val sA = sin(PI * phaseA).toFloat()
            val sB = sin(PI * phaseB).toFloat()
            val gainA = sA * sA
            val gainB = sB * sB

            val mixed = sampleA * gainA + sampleB * gainB
            // Hafif tek-kutuplu yumusatma filtresi (yuksek frekans titresimini azaltir)
            lpState += 0.65f * (mixed - lpState)
            val outInt = (lpState * 32767f).toInt().coerceIn(-32768, 32767)

            pcmBytes[byteIdx] = (outInt and 0xFF).toByte()
            pcmBytes[byteIdx + 1] = ((outInt shr 8) and 0xFF).toByte()

            writeIndex = (writeIndex + 1) and bufferMask
            phaseA += phaseStep
            if (phaseA >= 1.0) phaseA -= 1.0
            else if (phaseA < 0.0) phaseA += 1.0

            byteIdx += 2
        }
    }

    private fun readFractional(pos: Double): Float {
        var wrapped = pos
        while (wrapped < 0.0) wrapped += bufferSize.toDouble()
        val base = floor(wrapped).toInt()
        val frac = (wrapped - base).toFloat()
        val idx0 = base and bufferMask
        val idx1 = (idx0 + 1) and bufferMask
        return ring[idx0] * (1f - frac) + ring[idx1] * frac
    }

    companion object {
        // 44.1 kHz'de 1024 ornek (~23.2 ms) konusma formanti icin ideal pencere boyutu.
        private const val WINDOW_SIZE = 1024
    }
}
