package ai.egvox.capture

import ai.egvox.capture.core.crypto.StagedFile
import ai.egvox.capture.core.model.LumaCount
import ai.egvox.capture.core.model.LumaLimit
import ai.egvox.capture.core.model.QualityCheck
import ai.egvox.capture.core.model.QualityRules
import ai.egvox.capture.core.model.WarningTimes
import ai.egvox.capture.core.record.CaptureSettings
import ai.egvox.capture.core.record.QualityMoment
import ai.egvox.capture.core.record.RecordingLog
import ai.egvox.capture.core.record.RecordingState
import ai.egvox.capture.core.record.RecordingStore
import ai.egvox.capture.core.record.RecordingTerms
import ai.egvox.capture.core.record.SidecarLine
import ai.egvox.capture.device.PhoneHardware
import ai.egvox.capture.device.PhoneMonitor
import ai.egvox.capture.record.PhoneCamera
import ai.egvox.capture.record.PhoneClock
import ai.egvox.capture.record.PhoneFinalizer
import ai.egvox.capture.record.PhonePrompter
import ai.egvox.capture.record.PictureCopy
import ai.egvox.capture.record.Recorder
import ai.egvox.capture.record.ScreenPicture
import ai.egvox.capture.record.VoiceSettings
import ai.egvox.capture.security.KeystoreKey
import android.Manifest
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.ImageFormat
import android.hardware.HardwareBuffer
import android.media.ImageReader
import android.media.MediaMetadataRetriever
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.rule.GrantPermissionRule
import java.io.File
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.math.abs
import kotlin.math.sqrt
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.filterIsInstance
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeoutOrNull
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** The emulator's own camera, encoder, sensors and Keystore, from the first frame to the two encrypted files. */
@RunWith(AndroidJUnit4::class)
class RecordingTest {
    @get:Rule val permissions: GrantPermissionRule =
        GrantPermissionRule.grant(Manifest.permission.CAMERA, Manifest.permission.RECORD_AUDIO)

    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val root = File(context.noBackupFilesDir, "test-${UUID.randomUUID()}")
    private val key = KeystoreKey(context, "egvox.capture.recordings.test")
    private val hardware = PhoneHardware(context)
    private val recorders = mutableListOf<Recorder>()

    private val terms = RecordingTerms("task", "res", "profile", "spec", true, minDurationMs = 1_000, maxDurationMs = 600_000)

    private fun settings(audio: Boolean) = CaptureSettings(
        1280, 720, 30, "h264", audio, imu = true, displayRotation = 0, clockAligned = hardware.cameraClockAligned(),
    )

    private fun store(folder: String) = RecordingStore(File(root, folder), "account", key::getOrCreate)

    private val views = mutableListOf<ImageReader>()

    /**
     * Stands in for the viewfinder: CameraX starts no camera until every output has a surface. It is read by the GPU like the
     * real one. The camera of the API 29 emulator accepts any other kind only once and refuses it when an output is added.
     * A picture that the app draws itself needs no screen.
     */
    private fun PhoneCamera.shown() = also {
        scope.launch {
            viewfinder.filterIsInstance<ScreenPicture.Direct>().collect { shown ->
                val request = shown.request
                val size = request.resolution
                val view = ImageReader.newInstance(size.width, size.height, ImageFormat.PRIVATE, 3, HardwareBuffer.USAGE_GPU_SAMPLED_IMAGE)
                view.setOnImageAvailableListener({ it.acquireLatestImage()?.close() }, Handler(Looper.getMainLooper()))
                views += view
                request.provideSurface(view.surface, Runnable::run) {}
            }
        }
    }

    private val voice = object : VoiceSettings {
        override var voiceOn = true
        override var voiceVolume = 1f
    }

    private fun recorder(store: RecordingStore, onCopy: (PictureCopy) -> Unit = {}) = Recorder(
        store, PhoneCamera(context, onCopy).shown(), PhoneFinalizer(store), PhoneClock(context), PhoneMonitor(context)::read,
        PhonePrompter(context, voice),
        File(root, "clip"), scope, Dispatchers.IO,
    ).also(recorders::add)

    /** The system gives the camera only to an app that is on the screen. */
    private lateinit var screen: ActivityScenario<MainActivity>

    @Before
    fun show() {
        screen = ActivityScenario.launch(MainActivity::class.java)
    }

    @After
    fun clean() = runBlocking {
        recorders.forEach { it.close() }
        scope.cancel()
        views.forEach { it.close() }
        root.deleteRecursively()
        key.delete()
        screen.close()
    }

    private suspend fun Recorder.wait(what: String, condition: (Recorder.State) -> Boolean): Recorder.State {
        val found = withTimeoutOrNull(60_000) { state.first(condition) }
        assertNotNull("Waited for $what, but the recorder is at ${state.value}", found)
        return found!!
    }

    private fun Recorder.State.log() = recordings.single()

    private fun check(store: RecordingStore, log: RecordingLog, closed: SidecarLine.Closed): List<SidecarLine> {
        assertEquals("$log", RecordingState.STAGED_ENCRYPTED, log.state)
        val result = log.result!!
        val key = store.key(log.id)!!
        // Four bytes at offset 4 of a plain MP4 are "ftyp"; the stored file must not show them anywhere at its start.
        assertFalse("ftyp" in store.video(log.id).inputStream().use { ByteArray(4_096).also(it::read) }.decodeToString())
        val lines = StagedFile.Reader(store.sidecar(log.id), key).use { reader ->
            val bytes = ByteArray(reader.size.toInt())
            var done = 0
            while (done < bytes.size) done += reader.read(done.toLong(), bytes, done, bytes.size - done)
            SidecarLine.wholeLines(bytes.inputStream()).map(SidecarLine::decode).toList()
        }
        val frames = lines.filterIsInstance<SidecarLine.Frame>()
        assertEquals(0, frames.first().timeUs)
        assertEquals(0, frames.first().ptsUs)
        assertTrue(frames.zipWithNext().all { (a, b) -> b.timeUs > a.timeUs && b.ptsUs > a.ptsUs && b.n == a.n + 1 })
        val end = lines.last() as SidecarLine.End
        assertEquals(SidecarLine.End(frames.size, result.durationMs, closed), end)
        assertTrue("No motion samples", lines.any { it is SidecarLine.Imu })
        MediaMetadataRetriever().use { player ->
            player.setDataSource(ai.egvox.capture.record.StagedMedia(store.video(log.id), key))
            assertNotNull("The first picture cannot be decoded", player.getFrameAtTime(0))
            val middle = frames[frames.size * 3 / 4].ptsUs
            assertNotNull("A later picture cannot be decoded", player.getFrameAtTime(middle))
        }
        return lines
    }

    @Test
    fun recordsPausesResumesAndJoins() = runBlocking {
        val store = store("a")
        val recorder = recorder(store)
        recorder.openCamera(settings(audio = true))
        recorder.start(terms, settings(audio = true))
        recorder.wait("3 s of video") { it.runningMs >= 3_000 }
        recorder.leave()
        val paused = recorder.wait("the pause") { it.recordings.singleOrNull()?.state == RecordingState.PAUSED_INTERRUPTED }.log()
        delay(1_000)
        recorder.resume(paused.id)
        recorder.wait("2 s more") { it.runningMs >= paused.savedMs + 2_000 }
        recorder.finish(paused.id)
        val done = recorder.wait("the end") {
            it.recordings.single().state in setOf(RecordingState.STAGED_ENCRYPTED, RecordingState.FINALIZE_FAILED)
        }.log()
        val lines = check(store, done, SidecarLine.Closed.NORMAL)
        val frames = lines.filterIsInstance<SidecarLine.Frame>()
        val gap = frames.zipWithNext().maxOf { (a, b) -> b.timeUs - a.timeUs }
        assertTrue("The gap is missing from the recording clock: $gap", gap >= 1_000_000)
        assertEquals(done.savedMs.toDouble(), done.result!!.durationMs.toDouble(), 100.0)
        assertEquals(2, done.segments.size)
        assertFalse(store.segmentVideo(done.id, 0).exists())
    }

    @Test
    fun aRecordingSurvivesTheDeathOfTheApp() = runBlocking {
        val recorder = recorder(store("a"))
        recorder.openCamera(settings(audio = false))
        recorder.start(terms, settings(audio = false))
        recorder.wait("5 s of video") { it.runningMs >= 5_000 }
        // What the storage holds at this moment is what a killed app would leave.
        File(root, "a").copyRecursively(File(root, "b"))
        recorder.leave()
        recorder.wait("the pause") { it.recordings.single().state == RecordingState.PAUSED_INTERRUPTED }

        val store = store("b")
        val next = recorder(store)
        val found = next.wait("the recovery") { it.loaded }.log()
        assertEquals(RecordingState.PAUSED_INTERRUPTED, found.state)
        assertTrue("Only ${found.savedMs} ms of 5 s are left in ${store.segmentVideo(found.id, 0).length()} bytes", found.savedMs >= 2_500)
        next.finish(found.id)
        val done = next.wait("the end") {
            it.recordings.single().state in setOf(RecordingState.STAGED_ENCRYPTED, RecordingState.FINALIZE_FAILED)
        }.log()
        check(store, done, SidecarLine.Closed.RECOVERED)
        Unit
    }

    /** One small picture, as brightness on a coarse grid that forgives different scaling and compression. */
    private class Scene(val timeUs: Long, private val luma: DoubleArray, private val width: Int, private val height: Int) {
        /** 1 when both show the same, whatever their brightness and contrast. [at] looks up another place in this picture. */
        fun likeness(other: Scene, at: (x: Double, y: Double) -> Pair<Double, Double> = { x, y -> x to y }): Double {
            val places = (0 until GRID * GRID).map { (it % GRID + 0.5) / GRID to (it / GRID + 0.5) / GRID }
            val mine = places.map { (x, y) -> at(x, y).let { (a, b) -> mean(a, b) } }
            val theirs = places.map { (x, y) -> other.mean(x, y) }
            val (m, t) = mine.average() to theirs.average()
            val both = mine.zip(theirs).sumOf { (a, b) -> (a - m) * (b - t) }
            return both / sqrt(mine.sumOf { (it - m) * (it - m) } * theirs.sumOf { (it - t) * (it - t) })
        }

        /** The grid in the log, from dark 0 to bright F, because a phone test's pictures cannot be fetched from everywhere. */
        fun log(name: String) = repeat(GRID) { row ->
            val line = (0 until GRID).joinToString("") { column ->
                (mean((column + 0.5) / GRID, (row + 0.5) / GRID) / 16).toInt().coerceIn(0, 15).toString(16)
            }
            Log.i("egvox.light", "$name $line")
        }

        private fun mean(x: Double, y: Double): Double {
            fun around(at: Double, size: Int) = ((at - 0.5 / GRID) * size).toInt().coerceAtLeast(0)..((at + 0.5 / GRID) * size).toInt().coerceAtMost(size - 1)
            return around(y, height).flatMap { row -> around(x, width).map { luma[row * width + it] } }.average()
        }

        companion object {
            private const val GRID = 24

            fun of(copy: PictureCopy) = Scene(
                copy.timeUs,
                DoubleArray(copy.width * copy.height) { at ->
                    fun channel(n: Int) = copy.rgba[at * 4 + n].toInt() and 0xFF
                    LumaCount.luma(channel(0), channel(1), channel(2)).toDouble()
                },
                copy.width, copy.height,
            )

            fun of(picture: Bitmap): Scene {
                val pixels = IntArray(picture.width * picture.height)
                picture.getPixels(pixels, 0, picture.width, 0, 0, picture.width, picture.height)
                val luma = DoubleArray(pixels.size) { LumaCount.luma(Color.red(pixels[it]), Color.green(pixels[it]), Color.blue(pixels[it])).toDouble() }
                return Scene(0, luma, picture.width, picture.height)
            }
        }
    }

    /** Every picture is brighter than nothing, so this limit must warn. The copies must show what the video shows. */
    @Test
    fun thePictureIsCheckedWhileRecording() = runBlocking {
        val store = store("a")
        val copies = CopyOnWriteArrayList<Scene>()
        val recorder = recorder(store) { copies += Scene.of(it) }
        val always = QualityRules(5, 5_000, null, LumaLimit(0, 1, WarningTimes(500, 500)), null)
        recorder.openCamera(settings(audio = false), always)
        recorder.start(terms.copy(quality = always), settings(audio = false))
        val warned = recorder.wait("the warning") { state -> state.running?.moments()?.isNotEmpty() == true }.log()
        assertEquals(QualityCheck.TOO_BRIGHT, (warned.moments().single() as QualityMoment).check)
        recorder.wait("2 s of video") { it.runningMs >= 2_000 }
        recorder.finish(warned.id)
        val done = recorder.wait("the end") {
            it.recordings.single().state in setOf(RecordingState.STAGED_ENCRYPTED, RecordingState.FINALIZE_FAILED)
        }.log()
        val frames = check(store, done, SidecarLine.Closed.NORMAL).filterIsInstance<SidecarLine.Frame>()

        val copy = copies[copies.size / 2]
        val frame = frames.minBy { abs(it.timeUs + done.zeroUs!! - copy.timeUs) }
        val apartUs = abs(frame.timeUs + done.zeroUs!! - copy.timeUs)
        val video = MediaMetadataRetriever().use { player ->
            player.setDataSource(ai.egvox.capture.record.StagedMedia(store.video(done.id), store.key(done.id)!!))
            Scene.of(player.getFrameAtTime(frame.ptsUs, MediaMetadataRetriever.OPTION_CLOSEST)!!)
        }
        val same = video.likeness(copy)
        val others = mapOf(
            "upside down" to video.likeness(copy) { x, y -> 1 - x to 1 - y },
            "mirrored" to video.likeness(copy) { x, y -> 1 - x to y },
            "a quarter turned" to video.likeness(copy) { x, y -> y to 1 - x },
            "a third narrower" to video.likeness(copy) { x, y -> 0.5 + (x - 0.5) * 0.75 to y },
            "a third shorter" to video.likeness(copy) { x, y -> x to 0.5 + (y - 0.5) * 0.75 },
        )
        val found = "${copies.size} copies, $apartUs us apart, likeness $same, $others"
        Log.i("egvox.light", found)
        video.log("video")
        copy.log("copy ")
        assertTrue(found, apartUs <= 40_000)
        // The emulator's simplest camera draws another scene for every output. Every other camera must pass this.
        if (InstrumentationRegistry.getArguments().getString("camera") != "emulated") {
            assertTrue(found, same > 0.9 && others.values.all { it < same })
        }
    }

    @Test
    fun aTestClipCanBePlayedAndIsGoneAfterwards() = runBlocking {
        val recorder = recorder(store("a"))
        recorder.openCamera(settings(audio = false))
        recorder.wait("the camera") { it.loaded && !it.cameraLost }
        recorder.test()
        recorder.wait("the clip") { it.test == Recorder.Test.READY }
        MediaMetadataRetriever().use {
            it.setDataSource(recorder.openTest())
            assertNotNull(it.getFrameAtTime(0))
        }
        recorder.leave()
        recorder.wait("the clip to go") { it.test == Recorder.Test.NONE }
        assertFalse(File(root, "clip").exists())
    }
}
