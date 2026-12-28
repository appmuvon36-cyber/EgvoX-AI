package ai.egvox.capture

import ai.egvox.capture.core.model.QualityRules
import ai.egvox.capture.core.record.CaptureSettings
import ai.egvox.capture.core.record.Clock
import ai.egvox.capture.core.record.RecordingLog
import ai.egvox.capture.core.record.StagedResult
import ai.egvox.capture.record.RecordingFinalizer
import ai.egvox.capture.record.ScreenPicture
import ai.egvox.capture.record.SegmentFiles
import ai.egvox.capture.record.SegmentListener
import ai.egvox.capture.record.SegmentSource
import java.io.IOException
import java.time.Instant
import kotlinx.coroutines.flow.MutableStateFlow

/** A camera that films only when a test says so. */
class FakeCamera : SegmentSource {
    override val viewfinder = MutableStateFlow<ScreenPicture?>(null)
    @Volatile var opened: CaptureSettings? = null
    @Volatile var checks: QualityRules? = null
    @Volatile var segment: Segment? = null
    @Volatile var lose: () -> Unit = {}
    @Volatile var available = true
    @Volatile var bytesPerSecond = 1_000_000L
    override fun bytesPerSecond(settings: CaptureSettings) = bytesPerSecond

    /** Whether the encoder still knows the length when it is stopped. */
    @Volatile var writable = true

    inner class Segment(val files: SegmentFiles, val quality: QualityRules?, val listener: SegmentListener) : SegmentSource.Running {
        @Volatile private var ms = 0L
        fun film(durationMs: Long, bytes: Long = 0) {
            ms = durationMs
            listener.progress(durationMs, bytes)
        }
        override suspend fun stop(): Long? {
            segment = null
            files.video.appendBytes(ByteArray(1))
            return ms.takeIf { writable }
        }
    }

    override suspend fun open(settings: CaptureSettings, quality: QualityRules?, onLost: () -> Unit) {
        checks = quality
        opened = settings
        lose = onLost
    }

    override suspend fun close() {
        opened = null
    }

    override fun start(files: SegmentFiles, zeroUs: Long?, settings: CaptureSettings, quality: QualityRules?, listener: SegmentListener): Segment {
        check(available && opened != null)
        return Segment(files, quality, listener).also { segment = it }
    }
}

class FakeFinalizer : RecordingFinalizer {
    @Volatile var measured = 0L
    @Volatile var broken = false
    override fun measure(log: RecordingLog, segment: Int) = measured
    override fun finish(log: RecordingLog): StagedResult {
        if (broken) throw IOException("test")
        return StagedResult(log.savedMs, 1920, 1080, 30_000, "h264", "0".repeat(64), 1, "1".repeat(64), 1)
    }
    override fun clean(log: RecordingLog) = Unit
}

class FakeClock : Clock {
    @Volatile var ms = 1_000_000L
    @Volatile var boot = 1
    override fun elapsedUs() = ms * 1_000
    override fun bootCount() = boot
    override fun now(): Instant = Instant.parse("2027-01-01T00:00:00Z").plusMillis(ms)
}
