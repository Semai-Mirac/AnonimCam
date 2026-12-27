package com.anonimcam.anonimcam.video

import android.opengl.GLES11Ext
import android.opengl.GLES20
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer

/**
 * OpenGL ES 2.0 GLSL fragment shader ile yuz anonimlestirme:
 *  0 = Gaussian Blur
 *  1 = Mozaik (Piksel)
 *  2 = Siyah Kutu
 *  3 = Maske (koyu yuzey + oval cerceve + goz bandi)
 *
 * Yesil takip cerceveleri ASLA shader icinde cizilmez.
 */
class FaceShaderProgram {
    private val programId: Int
    private val posLoc: Int
    private val texCoordLoc: Int
    private val texMatrixLoc: Int
    private val textureLoc: Int
    private val faceCountLoc: Int
    private val facesLoc: Int
    private val effectLoc: Int
    private val intensityLoc: Int
    private val resolutionLoc: Int
    private val mirrorXLoc: Int

    private val vertexBuffer: FloatBuffer
    private val texCoordBuffer: FloatBuffer
    private val faceFloatArray = FloatArray(MAX_FACES * 4)

    init {
        val vertexShader = compileShader(GLES20.GL_VERTEX_SHADER, VERTEX_SHADER)
        val fragmentShader = compileShader(GLES20.GL_FRAGMENT_SHADER, FRAGMENT_SHADER)
        programId = GLES20.glCreateProgram()
        GLES20.glAttachShader(programId, vertexShader)
        GLES20.glAttachShader(programId, fragmentShader)
        GLES20.glLinkProgram(programId)

        val linked = IntArray(1)
        GLES20.glGetProgramiv(programId, GLES20.GL_LINK_STATUS, linked, 0)
        if (linked[0] == 0) {
            val info = GLES20.glGetProgramInfoLog(programId)
            GLES20.glDeleteProgram(programId)
            error("GLSL program baglanamadi: $info")
        }
        GLES20.glDeleteShader(vertexShader)
        GLES20.glDeleteShader(fragmentShader)

        posLoc = GLES20.glGetAttribLocation(programId, "aPosition")
        texCoordLoc = GLES20.glGetAttribLocation(programId, "aTexCoord")
        texMatrixLoc = GLES20.glGetUniformLocation(programId, "uTexMatrix")
        textureLoc = GLES20.glGetUniformLocation(programId, "uTexture")
        faceCountLoc = GLES20.glGetUniformLocation(programId, "uFaceCount")
        facesLoc = GLES20.glGetUniformLocation(programId, "uFaces")
        effectLoc = GLES20.glGetUniformLocation(programId, "uEffect")
        intensityLoc = GLES20.glGetUniformLocation(programId, "uIntensity")
        resolutionLoc = GLES20.glGetUniformLocation(programId, "uResolution")
        mirrorXLoc = GLES20.glGetUniformLocation(programId, "uMirrorX")

        vertexBuffer = ByteBuffer.allocateDirect(QUAD_VERTICES.size * 4)
            .order(ByteOrder.nativeOrder())
            .asFloatBuffer()
            .put(QUAD_VERTICES)
        vertexBuffer.position(0)

        texCoordBuffer = ByteBuffer.allocateDirect(QUAD_TEX_COORDS.size * 4)
            .order(ByteOrder.nativeOrder())
            .asFloatBuffer()
            .put(QUAD_TEX_COORDS)
        texCoordBuffer.position(0)
    }

    fun draw(
        oesTextureId: Int,
        texMatrix: FloatArray,
        viewportWidth: Int,
        viewportHeight: Int,
        faces: List<FloatArray>,
        effect: Int,
        intensity: Float,
        mirrorX: Boolean,
    ) {
        GLES20.glViewport(0, 0, viewportWidth, viewportHeight)
        GLES20.glUseProgram(programId)

        GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, oesTextureId)
        GLES20.glUniform1i(textureLoc, 0)

        GLES20.glUniformMatrix4fv(texMatrixLoc, 1, false, texMatrix, 0)
        GLES20.glUniform2f(resolutionLoc, viewportWidth.toFloat(), viewportHeight.toFloat())
        GLES20.glUniform1i(effectLoc, effect.coerceIn(0, 3))
        GLES20.glUniform1f(intensityLoc, intensity.coerceIn(0f, 1f))
        GLES20.glUniform1f(mirrorXLoc, if (mirrorX) 1f else 0f)

        val count = minOf(faces.size, MAX_FACES)
        GLES20.glUniform1i(faceCountLoc, count)
        for (i in 0 until count) {
            val r = faces[i]
            val base = i * 4
            faceFloatArray[base] = r[0]
            faceFloatArray[base + 1] = r[1]
            faceFloatArray[base + 2] = r[2]
            faceFloatArray[base + 3] = r[3]
        }
        if (count > 0) {
            GLES20.glUniform4fv(facesLoc, count, faceFloatArray, 0)
        }

        GLES20.glEnableVertexAttribArray(posLoc)
        GLES20.glVertexAttribPointer(posLoc, 2, GLES20.GL_FLOAT, false, 0, vertexBuffer)

        GLES20.glEnableVertexAttribArray(texCoordLoc)
        GLES20.glVertexAttribPointer(texCoordLoc, 2, GLES20.GL_FLOAT, false, 0, texCoordBuffer)

        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)

        GLES20.glDisableVertexAttribArray(posLoc)
        GLES20.glDisableVertexAttribArray(texCoordLoc)
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, 0)
    }

    fun release() {
        GLES20.glDeleteProgram(programId)
    }

    private fun compileShader(type: Int, src: String): Int {
        val shader = GLES20.glCreateShader(type)
        GLES20.glShaderSource(shader, src)
        GLES20.glCompileShader(shader)
        val compiled = IntArray(1)
        GLES20.glGetShaderiv(shader, GLES20.GL_COMPILE_STATUS, compiled, 0)
        if (compiled[0] == 0) {
            val info = GLES20.glGetShaderInfoLog(shader)
            GLES20.glDeleteShader(shader)
            error("GLSL derleme hatasi: $info")
        }
        return shader
    }

    companion object {
        const val MAX_FACES = 12

        fun createOesTexture(): Int {
            val tex = IntArray(1)
            GLES20.glGenTextures(1, tex, 0)
            GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, tex[0])
            GLES20.glTexParameteri(
                GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
                GLES20.GL_TEXTURE_MIN_FILTER,
                GLES20.GL_LINEAR,
            )
            GLES20.glTexParameteri(
                GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
                GLES20.GL_TEXTURE_MAG_FILTER,
                GLES20.GL_LINEAR,
            )
            GLES20.glTexParameteri(
                GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
                GLES20.GL_TEXTURE_WRAP_S,
                GLES20.GL_CLAMP_TO_EDGE,
            )
            GLES20.glTexParameteri(
                GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
                GLES20.GL_TEXTURE_WRAP_T,
                GLES20.GL_CLAMP_TO_EDGE,
            )
            GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, 0)
            return tex[0]
        }

        private val QUAD_VERTICES = floatArrayOf(
            -1f, -1f,
             1f, -1f,
            -1f,  1f,
             1f,  1f,
        )

        private val QUAD_TEX_COORDS = floatArrayOf(
            0f, 0f,
            1f, 0f,
            0f, 1f,
            1f, 1f,
        )

        private const val VERTEX_SHADER = """
            attribute vec4 aPosition;
            attribute vec2 aTexCoord;
            uniform mat4 uTexMatrix;
            uniform float uMirrorX;
            varying vec2 vScreenUv;
            varying vec2 vTexCoord;

            void main() {
                gl_Position = aPosition;
                // Ekran koordinatlari: ust-sol (0,0), alt-sag (1,1) -> Flutter/ML Kit ile ayni.
                vScreenUv = vec2(aTexCoord.x, 1.0 - aTexCoord.y);
                vec2 tc = vec2(uMirrorX > 0.5 ? (1.0 - aTexCoord.x) : aTexCoord.x, aTexCoord.y);
                vTexCoord = (uTexMatrix * vec4(tc, 0.0, 1.0)).xy;
            }
        """

        /*
         * ESKİ KOD (FRAGMENT_SHADER içindeki sampleGaussianBlur fonksiyonu):
         *
         * vec4 sampleGaussianBlur(vec2 screenUv, vec2 faceSize) {
         *     float radius = (0.012 + 0.028 * uIntensity) * min(faceSize.x, faceSize.y) / 0.25;
         *     vec2 stepUv = vec2(radius, radius * (uResolution.x / uResolution.y)) * 0.5;
         *     vec4 sum = vec4(0.0);
         *     float total = 0.0;
         *
         *     // 5x5 yaklasik Gaussian cekirdegi (GPU uzerinde tek pass, yuksek FPS).
         *     for (int dy = -2; dy <= 2; dy++) {
         *         float wy = (dy == 0) ? 4.0 : (abs(float(dy)) == 1.0 ? 2.5 : 1.0);
         *         for (int dx = -2; dx <= 2; dx++) {
         *             float wx = (dx == 0) ? 4.0 : (abs(float(dx)) == 1.0 ? 2.5 : 1.0);
         *             float w = wx * wy;
         *             vec2 offset = vec2(float(dx), float(dy)) * stepUv;
         *             sum += texture2D(uTexture, screenToTex(clamp(screenUv + offset, 0.0, 1.0))) * w;
         *             total += w;
         *         }
         *     }
         *     return sum / total;
         * }
         *
         * DEĞİŞİKLİK NEDENİ:
         * `samplerExternalOES` üzerinde 5x5 = 25 kez `texture2D` çağırmak, her okumada
         * donanımsal YUV->RGB dönüşümü yaptığı için orta segment mobil GPU'larda kare hızını
         * düşürüyordu. Donanımsal GL_LINEAR bilinear filtrelemeden yararlanan döngüsüz
         * 9-tap (merkez + 4 eksen + 4 çapraz) Gaussian çekirdeğine geçilerek OES doku okuma
         * sayısı %64 azaltıldı (25 -> 9) ve bulanıklık yarıçapı korundu.
         * (Not: Bazı mobil GLSL derleyicileri UTF-8 Türkçe karakterlerde hata verdiği için
         * detaylı Türkçe açıklama GLSL string'inin hemen üstüne eklendi.)
         */
        private const val FRAGMENT_SHADER = """
            #extension GL_OES_EGL_image_external : require
            precision mediump float;

            uniform samplerExternalOES uTexture;
            uniform mat4 uTexMatrix;
            uniform float uMirrorX;
            uniform vec2 uResolution;
            uniform int uEffect;
            uniform float uIntensity;
            uniform int uFaceCount;
            uniform vec4 uFaces[12];

            varying vec2 vScreenUv;
            varying vec2 vTexCoord;

            vec2 screenToTex(vec2 screenUv) {
                vec2 raw = vec2(screenUv.x, 1.0 - screenUv.y);
                if (uMirrorX > 0.5) raw.x = 1.0 - raw.x;
                return (uTexMatrix * vec4(raw, 0.0, 1.0)).xy;
            }

            vec4 sampleGaussianBlur(vec2 screenUv, vec2 faceSize) {
                float radius = (0.014 + 0.032 * uIntensity) * min(faceSize.x, faceSize.y) / 0.25;
                vec2 step1 = vec2(radius, radius * (uResolution.x / uResolution.y)) * 0.45;
                vec2 step2 = step1 * 1.85;

                // 9-tap hardware-bilinear Gaussian (unrolled, 64% fewer OES fetches than 5x5)
                vec4 sum = texture2D(uTexture, screenToTex(screenUv)) * 0.20;

                sum += texture2D(uTexture, screenToTex(clamp(screenUv + vec2( step1.x, 0.0), 0.0, 1.0))) * 0.12;
                sum += texture2D(uTexture, screenToTex(clamp(screenUv + vec2(-step1.x, 0.0), 0.0, 1.0))) * 0.12;
                sum += texture2D(uTexture, screenToTex(clamp(screenUv + vec2(0.0,  step1.y), 0.0, 1.0))) * 0.12;
                sum += texture2D(uTexture, screenToTex(clamp(screenUv + vec2(0.0, -step1.y), 0.0, 1.0))) * 0.12;

                sum += texture2D(uTexture, screenToTex(clamp(screenUv + vec2( step2.x,  step2.y), 0.0, 1.0))) * 0.08;
                sum += texture2D(uTexture, screenToTex(clamp(screenUv + vec2(-step2.x,  step2.y), 0.0, 1.0))) * 0.08;
                sum += texture2D(uTexture, screenToTex(clamp(screenUv + vec2( step2.x, -step2.y), 0.0, 1.0))) * 0.08;
                sum += texture2D(uTexture, screenToTex(clamp(screenUv + vec2(-step2.x, -step2.y), 0.0, 1.0))) * 0.08;
                return sum;
            }

            vec4 sampleMosaic(vec2 screenUv, vec4 face) {
                float cells = mix(14.0, 5.0, uIntensity);
                vec2 faceSize = max(face.zw - face.xy, vec2(0.01));
                float blockW = faceSize.x / cells;
                float blockH = blockW * (uResolution.x / uResolution.y);
                vec2 cell = floor((screenUv - face.xy) / vec2(blockW, blockH));
                vec2 sampleUv = face.xy + (cell + 0.5) * vec2(blockW, blockH);
                return texture2D(uTexture, screenToTex(clamp(sampleUv, 0.0, 1.0)));
            }

            vec4 sampleBlackBox(vec4 baseColor) {
                float a = mix(0.88, 1.0, uIntensity);
                return mix(baseColor, vec4(0.0, 0.0, 0.0, 1.0), a);
            }

            vec4 sampleMask(vec2 screenUv, vec4 face, vec4 baseColor) {
                vec2 faceSize = max(face.zw - face.xy, vec2(0.01));
                vec2 local = (screenUv - face.xy) / faceSize; // [0..1]
                float a = mix(0.92, 1.0, uIntensity);
                vec3 surface = vec3(0.078, 0.106, 0.098); // #141B19
                vec3 strokeColor = vec3(0.722, 0.780, 0.757); // #B8C7C1
                vec3 color = mix(baseColor.rgb, surface, a);

                // Oval cerceve
                vec2 e = (local - vec2(0.5, 0.5)) / vec2(0.35, 0.40);
                float d = length(e);
                if (abs(d - 1.0) < 0.03) {
                    color = strokeColor;
                }
                // Goz bandi
                float eyeY = 0.404;
                if (abs(local.y - eyeY) < 0.03 &&
                    (abs(local.x - 0.36) < 0.08 || abs(local.x - 0.64) < 0.08)) {
                    color = strokeColor;
                }
                return vec4(color, 1.0);
            }

            void main() {
                vec4 baseColor = texture2D(uTexture, vTexCoord);
                vec4 outColor = baseColor;

                for (int i = 0; i < 12; i++) {
                    if (i >= uFaceCount) break;
                    vec4 f = uFaces[i];
                    if (vScreenUv.x >= f.x && vScreenUv.x <= f.z &&
                        vScreenUv.y >= f.y && vScreenUv.y <= f.w) {
                        vec2 fSize = max(f.zw - f.xy, vec2(0.01));
                        if (uEffect == 0) {
                            outColor = sampleGaussianBlur(vScreenUv, fSize);
                        } else if (uEffect == 1) {
                            outColor = sampleMosaic(vScreenUv, f);
                        } else if (uEffect == 2) {
                            outColor = sampleBlackBox(baseColor);
                        } else {
                            outColor = sampleMask(vScreenUv, f, baseColor);
                        }
                        break;
                    }
                }
                gl_FragColor = outColor;
            }
        """
    }
}
