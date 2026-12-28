package ai.egvox.capture.record

import ai.egvox.capture.core.model.FrameSampler
import ai.egvox.capture.core.record.CaptureSettings
import android.graphics.SurfaceTexture
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLSurface
import android.opengl.GLES11Ext
import android.opengl.GLES30
import android.opengl.Matrix
import android.os.Handler
import android.os.HandlerThread
import android.util.Log
import android.util.Size
import android.view.Surface
import androidx.camera.core.SurfaceRequest
import java.nio.ByteBuffer
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.math.roundToInt
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * A small copy of what the camera saw at [timeUs], on the clock that also counts sleep. It is upright, four bytes RGBA per
 * pixel, and begins with the top row. [rgba] may be read only during the call that delivers it.
 */
class PictureCopy(val rgba: ByteBuffer, val width: Int, val height: Int, val timeUs: Long)

/**
 * Stands between the camera's picture for the screen and the screen, and makes [PictureCopy]s on the way. The recorded video
 * has its own camera output and never comes here. See CAPTURE_ENGINE_DESIGN.md §3.1.
 *
 * It is not a CameraEffect: one with the target PREVIEW would also catch the encoder's output, because that is a Preview too,
 * and CameraX would then lead both through one stream on the GPU.
 *
 * Everything runs on one thread of its own. The copies are read back only when the GPU has finished them, so nothing waits.
 */
class ScreenFeed private constructor(private val settings: CaptureSettings, sampleHz: Int) {
    private val thread = HandlerThread("screen").apply { start() }
    private val handler = Handler(thread.looper)
    private val sampler = FrameSampler(sampleHz)
    private val mutablePicture = MutableStateFlow<ScreenPicture?>(null)
    val picture: StateFlow<ScreenPicture?> = mutablePicture.asStateFlow()

    /** Gets the copies, on this feed's thread. There are none without it, or when the screen shows another part than the video. */
    @Volatile var consumer: ((PictureCopy) -> Unit)? = null

    private val display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
    private var context = EGL14.EGL_NO_CONTEXT
    private var config: EGLConfig? = null
    private var nowhere: EGLSurface = EGL14.EGL_NO_SURFACE
    private var program = 0
    private var copyTexture = 0
    private var copyFrame = 0
    private var copyPixels = 0

    private val inputs = mutableListOf<Input>()
    private var window: Window? = null
    private var pending: Pending? = null
    private var copySize = Size(0, 0)
    private var closing = false
    private var broken = false

    private class Input(val texture: SurfaceTexture, val textureId: Int, val size: Size) {
        val surface = Surface(texture)
        var upright = size
    }

    private class Window(val surface: Surface, val egl: EGLSurface, var width: Int, var height: Int)

    /** A copy that the GPU is still working on. */
    private class Pending(val fence: Long, val timeUs: Long)

    private inner class Drawn(override val aspect: Float) : ScreenPicture.Drawn {
        override fun show(surface: Surface, width: Int, height: Int) {
            handler.post { attach(surface, width, height) }
        }

        override fun hide(surface: Surface) {
            val done = CountDownLatch(1)
            val posted = handler.post {
                if (window?.surface === surface) detach()
                done.countDown()
            }
            if (posted) done.await(HIDE_TIMEOUT_MS, TimeUnit.MILLISECONDS)
        }
    }

    /** Takes over the camera's output for the screen. */
    fun take(request: SurfaceRequest) {
        handler.post {
            if (closing) {
                request.willNotProvideSurface()
                return@post
            }
            val size = request.resolution
            Log.i(TAG, "Screen $size, video ${settings.width}x${settings.height}, copies: ${showsTheVideo(size)}")
            val id = externalTexture()
            val texture = SurfaceTexture(id)
            texture.setDefaultBufferSize(request.resolution.width, request.resolution.height)
            val input = Input(texture, id, request.resolution)
            inputs += input
            request.setTransformationInfoListener(handler::post) { info ->
                input.upright = if (info.rotationDegrees % 180 == 0) input.size else Size(input.size.height, input.size.width)
                mutablePicture.value = Drawn(input.upright.width.toFloat() / input.upright.height)
            }
            texture.setOnFrameAvailableListener({ frame(input) }, handler)
            request.provideSurface(input.surface, handler::post) { release(input) }
        }
    }

    /** After the camera was told to let go. The rest follows when it has. */
    fun close() {
        consumer = null
        mutablePicture.value = null
        handler.post {
            closing = true
            if (inputs.isEmpty()) end()
        }
    }

    private fun release(input: Input) {
        inputs -= input
        input.texture.setOnFrameAvailableListener(null)
        input.surface.release()
        input.texture.release()
        GLES30.glDeleteTextures(1, intArrayOf(input.textureId), 0)
        if (closing && inputs.isEmpty()) end()
    }

    private fun attach(surface: Surface, width: Int, height: Int) {
        if (closing) return
        window?.let {
            if (it.surface === surface) {
                it.width = width
                it.height = height
                return
            }
        }
        detach()
        val egl = try {
            EGL14.eglCreateWindowSurface(display, config, surface, intArrayOf(EGL14.EGL_NONE), 0)
        } catch (_: IllegalArgumentException) {
            // The screen took it back in the meantime.
            return
        }
        if (egl == null || egl == EGL14.EGL_NO_SURFACE) return
        window = Window(surface, egl, width, height)
        if (!use(egl)) return detach()
        // The camera must not wait for the screen.
        EGL14.eglSwapInterval(display, 0)
    }

    private fun detach() {
        val old = window ?: return
        window = null
        use(nowhere)
        EGL14.eglDestroySurface(display, old.egl)
    }

    private fun use(surface: EGLSurface): Boolean = EGL14.eglMakeCurrent(display, surface, surface, context)

    private fun frame(input: Input) {
        if (input !in inputs) return
        input.texture.updateTexImage()
        if (input !== inputs.last()) return
        val matrix = uprightMatrix(input.texture)
        window?.let {
            draw(input.textureId, matrix, it.width, it.height, topFirst = false)
            // The screen went away without a word. A new surface comes with a new call.
            if (!EGL14.eglSwapBuffers(display, it.egl)) detach()
        }
        try {
            deliver()
            copy(input, matrix)
        } catch (e: IllegalStateException) {
            broken = true
            Log.w(TAG, "No more copies: ${e.message}")
        }
    }

    private fun deliver() {
        val done = pending ?: return
        when (GLES30.glClientWaitSync(done.fence, 0, 0)) {
            GLES30.GL_TIMEOUT_EXPIRED -> return
            GLES30.GL_WAIT_FAILED -> error("glClientWaitSync")
        }
        GLES30.glDeleteSync(done.fence)
        pending = null
        GLES30.glBindBuffer(GLES30.GL_PIXEL_PACK_BUFFER, copyPixels)
        val bytes = copySize.width * copySize.height * RGBA
        val mapped = GLES30.glMapBufferRange(GLES30.GL_PIXEL_PACK_BUFFER, 0, bytes, GLES30.GL_MAP_READ_BIT) as? ByteBuffer
        if (mapped != null) consumer?.invoke(PictureCopy(mapped, copySize.width, copySize.height, done.timeUs))
        GLES30.glUnmapBuffer(GLES30.GL_PIXEL_PACK_BUFFER)
        GLES30.glBindBuffer(GLES30.GL_PIXEL_PACK_BUFFER, 0)
        checkNotNull(mapped) { "glMapBufferRange" }
    }

    private fun copy(input: Input, matrix: FloatArray) {
        // While the last copy is unfinished, frames are skipped and never queued.
        if (broken || consumer == null || pending != null || !showsTheVideo(input.size)) return
        val timeUs = settings.elapsedUs(input.texture.timestamp / 1_000)
        if (!sampler.take(timeUs)) return
        prepareCopy(small(input.upright))
        GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER, copyFrame)
        draw(input.textureId, matrix, copySize.width, copySize.height, topFirst = true)
        GLES30.glBindBuffer(GLES30.GL_PIXEL_PACK_BUFFER, copyPixels)
        GLES30.glReadPixels(0, 0, copySize.width, copySize.height, GLES30.GL_RGBA, GLES30.GL_UNSIGNED_BYTE, 0)
        GLES30.glBindBuffer(GLES30.GL_PIXEL_PACK_BUFFER, 0)
        GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER, 0)
        val fence = GLES30.glFenceSync(GLES30.GL_SYNC_GPU_COMMANDS_COMPLETE, 0)
        GLES30.glFlush()
        checkGl("copy")
        pending = Pending(fence, timeUs)
    }

    /** Camera2 cuts every output from the same middle of the sensor, so outputs of one shape show the same. */
    private fun showsTheVideo(size: Size) = size.width.toLong() * settings.height == size.height.toLong() * settings.width

    private fun prepareCopy(size: Size) {
        if (size == copySize) return
        copySize = size
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, copyTexture)
        GLES30.glTexImage2D(
            GLES30.GL_TEXTURE_2D, 0, GLES30.GL_RGBA8, size.width, size.height, 0, GLES30.GL_RGBA, GLES30.GL_UNSIGNED_BYTE, null,
        )
        GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER, copyFrame)
        GLES30.glFramebufferTexture2D(GLES30.GL_FRAMEBUFFER, GLES30.GL_COLOR_ATTACHMENT0, GLES30.GL_TEXTURE_2D, copyTexture, 0)
        check(GLES30.glCheckFramebufferStatus(GLES30.GL_FRAMEBUFFER) == GLES30.GL_FRAMEBUFFER_COMPLETE) { "Incomplete framebuffer" }
        GLES30.glBindBuffer(GLES30.GL_PIXEL_PACK_BUFFER, copyPixels)
        GLES30.glBufferData(GLES30.GL_PIXEL_PACK_BUFFER, size.width * size.height * RGBA, null, GLES30.GL_STREAM_READ)
        GLES30.glBindBuffer(GLES30.GL_PIXEL_PACK_BUFFER, 0)
    }

    /** The texture's own matrix makes the picture upright on a phone in its natural position. The rest is the display's rotation. */
    private fun uprightMatrix(texture: SurfaceTexture): FloatArray {
        val natural = FloatArray(16).also(texture::getTransformMatrix)
        val turn = FloatArray(16)
        Matrix.setIdentityM(turn, 0)
        Matrix.translateM(turn, 0, 0.5f, 0.5f, 0f)
        Matrix.rotateM(turn, 0, -90f * settings.displayRotation, 0f, 0f, 1f)
        Matrix.translateM(turn, 0, -0.5f, -0.5f, 0f)
        return FloatArray(16).also { Matrix.multiplyMM(it, 0, natural, 0, turn, 0) }
    }

    private fun draw(texture: Int, matrix: FloatArray, width: Int, height: Int, topFirst: Boolean) {
        GLES30.glViewport(0, 0, width, height)
        GLES30.glUseProgram(program)
        GLES30.glActiveTexture(GLES30.GL_TEXTURE0)
        GLES30.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, texture)
        GLES30.glUniformMatrix4fv(GLES30.glGetUniformLocation(program, "place"), 1, false, matrix, 0)
        GLES30.glUniform1f(GLES30.glGetUniformLocation(program, "up"), if (topFirst) -1f else 1f)
        GLES30.glDrawArrays(GLES30.GL_TRIANGLE_STRIP, 0, 4)
    }

    private fun externalTexture(): Int {
        val id = IntArray(1).also { GLES30.glGenTextures(1, it, 0) }[0]
        GLES30.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, id)
        for ((name, value) in listOf(
            GLES30.GL_TEXTURE_MIN_FILTER to GLES30.GL_LINEAR, GLES30.GL_TEXTURE_MAG_FILTER to GLES30.GL_LINEAR,
            GLES30.GL_TEXTURE_WRAP_S to GLES30.GL_CLAMP_TO_EDGE, GLES30.GL_TEXTURE_WRAP_T to GLES30.GL_CLAMP_TO_EDGE,
        )) {
            GLES30.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, name, value)
        }
        return id
    }

    private fun begin() {
        check(EGL14.eglInitialize(display, IntArray(1), 0, IntArray(1), 0)) { "eglInitialize" }
        val wanted = intArrayOf(
            EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8,
            EGL14.EGL_RENDERABLE_TYPE, EGL_OPENGL_ES3_BIT, EGL14.EGL_SURFACE_TYPE, EGL14.EGL_WINDOW_BIT or EGL14.EGL_PBUFFER_BIT,
            EGL14.EGL_NONE,
        )
        val found = arrayOfNulls<EGLConfig>(1)
        val count = IntArray(1)
        check(EGL14.eglChooseConfig(display, wanted, 0, found, 0, 1, count, 0) && count[0] > 0) { "eglChooseConfig" }
        config = found[0]
        context = EGL14.eglCreateContext(
            display, config, EGL14.EGL_NO_CONTEXT, intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 3, EGL14.EGL_NONE), 0,
        )
        check(context != EGL14.EGL_NO_CONTEXT) { "eglCreateContext" }
        nowhere = EGL14.eglCreatePbufferSurface(display, config, intArrayOf(EGL14.EGL_WIDTH, 1, EGL14.EGL_HEIGHT, 1, EGL14.EGL_NONE), 0)
        check(use(nowhere)) { "eglMakeCurrent" }
        program = GLES30.glCreateProgram()
        for ((type, source) in listOf(GLES30.GL_VERTEX_SHADER to VERTEX, GLES30.GL_FRAGMENT_SHADER to FRAGMENT)) {
            val shader = GLES30.glCreateShader(type)
            GLES30.glShaderSource(shader, source)
            GLES30.glCompileShader(shader)
            GLES30.glAttachShader(program, shader)
            GLES30.glDeleteShader(shader)
        }
        GLES30.glLinkProgram(program)
        val linked = IntArray(1).also { GLES30.glGetProgramiv(program, GLES30.GL_LINK_STATUS, it, 0) }[0]
        check(linked == GLES30.GL_TRUE) { "glLinkProgram: ${GLES30.glGetProgramInfoLog(program)}" }
        val id = IntArray(1)
        copyTexture = id.also { GLES30.glGenTextures(1, it, 0) }[0]
        copyFrame = id.also { GLES30.glGenFramebuffers(1, it, 0) }[0]
        copyPixels = id.also { GLES30.glGenBuffers(1, it, 0) }[0]
        checkGl("setup")
    }

    /** The context owns every texture and buffer. The display is shared with the rest of the app and stays. */
    private fun end() {
        window?.let { EGL14.eglDestroySurface(display, it.egl) }
        window = null
        EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
        if (nowhere != EGL14.EGL_NO_SURFACE) EGL14.eglDestroySurface(display, nowhere)
        if (context != EGL14.EGL_NO_CONTEXT) EGL14.eglDestroyContext(display, context)
        EGL14.eglReleaseThread()
        thread.quitSafely()
    }

    private fun checkGl(what: String) {
        val code = GLES30.glGetError()
        check(code == GLES30.GL_NO_ERROR) { "$what: GL error 0x${code.toString(16)}" }
    }

    companion object {
        const val TAG = "egvox.light"
        private const val EGL_OPENGL_ES3_BIT = 0x40
        private const val HIDE_TIMEOUT_MS = 500L
        private const val LONG_SIDE = 640
        private const val RGBA = 4

        private const val VERTEX = """#version 300 es
            uniform mat4 place;
            uniform float up;
            out vec2 at;
            void main() {
                vec2 corner = vec2(gl_VertexID & 1, gl_VertexID >> 1);
                at = (place * vec4(corner, 0.0, 1.0)).xy;
                gl_Position = vec4(corner.x * 2.0 - 1.0, (corner.y * 2.0 - 1.0) * up, 0.0, 1.0);
            }"""

        private const val FRAGMENT = """#version 300 es
            #extension GL_OES_EGL_image_external_essl3 : require
            precision mediump float;
            uniform samplerExternalOES picture;
            in highp vec2 at;
            out vec4 colour;
            void main() { colour = vec4(texture(picture, at).rgb, 1.0); }"""

        private fun small(size: Size): Size {
            val scale = LONG_SIDE.toFloat() / maxOf(size.width, size.height)
            return Size((size.width * scale).roundToInt(), (size.height * scale).roundToInt())
        }

        /** Null on a phone whose GPU cannot do this. It then records without these copies. */
        suspend fun create(settings: CaptureSettings, sampleHz: Int): ScreenFeed? {
            val feed = ScreenFeed(settings, sampleHz)
            val ready = CompletableDeferred<Boolean>()
            feed.handler.post {
                try {
                    feed.begin()
                    ready.complete(true)
                } catch (e: IllegalStateException) {
                    Log.w(TAG, "Recording without light checks: ${e.message}")
                    feed.end()
                    ready.complete(false)
                }
            }
            return feed.takeIf { ready.await() }
        }
    }
}
