package ai.egvox.capture.record

import ai.egvox.capture.core.crypto.StagedFile
import ai.egvox.capture.core.record.Interruption
import ai.egvox.capture.core.record.RecordingLog
import ai.egvox.capture.core.record.RecordingStore
import ai.egvox.capture.core.record.SidecarAssembler
import ai.egvox.capture.core.record.SidecarLine
import ai.egvox.capture.core.record.StagedResult
import android.media.MediaExtractor
import android.media.MediaFormat
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.util.MediaFormatUtil
import androidx.media3.common.util.UnstableApi
import androidx.media3.container.Mp4OrientationData
import androidx.media3.muxer.BufferInfo
import androidx.media3.muxer.FragmentedMp4Muxer
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.file.Files
import java.nio.file.StandardCopyOption.ATOMIC_MOVE
import java.nio.file.StandardCopyOption.REPLACE_EXISTING
import java.security.MessageDigest
import javax.crypto.SecretKey

/** Turns the segments of a recording into the two files that will be uploaded. */
interface RecordingFinalizer {
    /** Length of a segment that may have been cut short, in milliseconds. */
    fun measure(log: RecordingLog, segment: Int): Long

    /** Can be repeated after a crash or an error; the segments stay until [clean]. */
    @Throws(IOException::class)
    fun finish(log: RecordingLog): StagedResult

    /** Removes the segments once the result has been saved. */
    fun clean(log: RecordingLog)
}

/** Works on encrypted files only. The plain video never touches the storage. */
@OptIn(UnstableApi::class)
class PhoneFinalizer(private val store: RecordingStore) : RecordingFinalizer {

    override fun measure(log: RecordingLog, segment: Int): Long {
        val file = store.segmentVideo(log.id, segment)
        val key = store.key(log.id) ?: return 0
        if (!file.exists()) return 0
        return try {
            StagedMedia(file, key).use { media ->
                if (media.size == 0L) 0 else Video(media).use { duration(it.frameTimes(), log.settings.fps) }
            }
        } catch (_: IOException) {
            0
        }
    }

    override fun finish(log: RecordingLog): StagedResult {
        val key = store.key(log.id) ?: throw IOException("The key of the recording is gone")
        val counts = joinedVideo(log, key)
        val file = store.video(log.id)
        val video = StagedMedia(file, key).use { media ->
            if (!media.complete) throw IOException("The video is not complete")
            val digest = digest(file, key)
            Video(media).use { Summary(it.width, it.height, it.codec, it.frameTimes(), digest) }
        }
        if (video.times.size != counts.sum()) throw IOException("The video lost frames while it was joined")
        val sidecar = writeSidecar(log, key, counts, video.times)
        val durationMs = duration(video.times, log.settings.fps)
        return StagedResult(
            durationMs = durationMs,
            width = video.width,
            height = video.height,
            fpsMilli = (video.times.size * 1_000_000L / durationMs).toInt(),
            codec = video.codec,
            videoSha256 = video.digest.sha256,
            videoBytes = video.digest.bytes,
            sidecarSha256 = sidecar.sha256,
            sidecarBytes = sidecar.bytes,
        )
    }

    override fun clean(log: RecordingLog) = log.segments.forEach {
        store.segmentVideo(log.id, it.index).delete()
        store.segmentMeasurements(log.id, it.index).delete()
    }

    private class Summary(val width: Int, val height: Int, val codec: String, val times: LongArray, val digest: Digest)
    private class Digest(val sha256: String, val bytes: Long)

    /** Returns how many frames each segment has in the joined video. */
    private fun joinedVideo(log: RecordingLog, key: SecretKey): List<Int> {
        val sources = log.segments.map { store.segmentVideo(log.id, it.index) }
        val target = File(store.video(log.id).path + ".tmp")
        val counts = mutableListOf<Int>()
        var output: FragmentedMp4Muxer? = null
        try {
            var header: Header? = null
            val tracks = mutableMapOf<Boolean, Int>()
            var baseUs = 0L
            for (source in sources) {
                if (!source.exists()) {
                    counts += 0
                    continue
                }
                StagedMedia(source, key).use { media ->
                    if (media.size == 0L) {
                        counts += 0
                        return@use
                    }
                    Video(media).use { video ->
                        if (header == null) {
                            header = video.header
                            val opened = FragmentedMp4Muxer.Builder(StagedFile.Writer(target.outputStream(), key)).build()
                            output = opened
                            opened.addMetadataEntry(Mp4OrientationData(video.rotation))
                            for ((audio, format) in video.formats) {
                                tracks[audio] = opened.addTrack(MediaFormatUtil.createFormatFromMediaFormat(format))
                            }
                        } else if (header != video.header) {
                            throw IOException("The parts of the video have different formats")
                        }
                        var frames = 0
                        var endUs = baseUs
                        video.samples { audio, timeUs, data, flags ->
                            output!!.writeSampleData(tracks.getValue(audio), data, BufferInfo(baseUs + timeUs, data.remaining(), flags))
                            if (!audio) {
                                frames++
                                endUs = baseUs + timeUs + 1_000_000L / log.settings.fps
                            }
                        }
                        counts += frames
                        baseUs = endUs
                    }
                }
            }
            (output ?: throw IOException("The recording has no video")).close()
            output = null
        } catch (e: Exception) {
            try { output?.close() } catch (_: Exception) { }
            target.delete()
            throw e as? IOException ?: IOException(e)
        }
        Files.move(target.toPath(), store.video(log.id).toPath(), ATOMIC_MOVE, REPLACE_EXISTING)
        return counts
    }

    private fun writeSidecar(log: RecordingLog, key: SecretKey, counts: List<Int>, times: LongArray): Digest {
        val file = store.sidecar(log.id)
        val recovered = log.events.any { it.data["reason"].toString() == "\"${Interruption.PROCESS_KILLED.wire}\"" }
        StagedFile.Writer(file.outputStream(), key).use { out ->
            val assembler = SidecarAssembler(1_000_000L / log.settings.fps) { out.write(ByteBuffer.wrap(it.toByteArray())) }
            assembler.header(
                SidecarLine.Header(
                    schemaVersion = "1.0",
                    artifactType = "recording_sidecar",
                    clientRecordingId = log.id,
                    profileVersionId = log.terms.profileVersionId,
                    source = "device_advisory",
                    startedAt = RecordingLog.stamp(log.startedAt!!),
                    clockAligned = log.settings.clockAligned,
                    imu = log.settings.imu,
                ),
            )
            var from = 0
            log.segments.forEachIndexed { position, segment ->
                val until = from + counts[position]
                val measured = store.segmentMeasurements(log.id, segment.index)
                val part = times.copyOfRange(from, until)
                if (measured.exists() && part.isNotEmpty()) {
                    StagedFile.Reader(measured, key, SegmentRecorder.MEASUREMENT_CHUNK).use {
                        assembler.segment(segment.startOffsetMs * 1_000, part, SidecarLine.wholeLines(StagedInput(it)))
                    }
                } else {
                    assembler.segment(segment.startOffsetMs * 1_000, part, emptySequence())
                }
                from = until
            }
            assembler.end(if (recovered) SidecarLine.Closed.RECOVERED else SidecarLine.Closed.NORMAL)
        }
        return digest(file, key)
    }

    /** Reads the whole file back, so a hash is given only for content that can be opened again. */
    private fun digest(file: File, key: SecretKey): Digest = StagedFile.Reader(file, key).use { reader ->
        if (!reader.complete) throw IOException("The file is not complete")
        val sha = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(StagedFile.CHUNK_BYTES)
        val input = StagedInput(reader)
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            sha.update(buffer, 0, count)
        }
        Digest(sha.digest().toHexString(), reader.size)
    }

    private fun duration(times: LongArray, fps: Int) = if (times.isEmpty()) 0 else (times.last() + 1_000_000L / fps) / 1_000

    private class StagedInput(private val reader: StagedFile.Reader) : InputStream() {
        private var position = 0L
        override fun read(): Int = ByteArray(1).let { if (read(it, 0, 1) < 0) -1 else it[0].toInt() and 0xff }
        override fun read(target: ByteArray, offset: Int, length: Int): Int =
            reader.read(position, target, offset, length).also { if (it > 0) position += it }
    }

    /** What has to be equal for two parts to share one track. */
    private data class Header(val tracks: List<Triple<String, Int, List<ByteBuffer>>>)

    private class Video(media: StagedMedia) : AutoCloseable {
        private val extractor = MediaExtractor().apply {
            try {
                setDataSource(media)
            } catch (e: Exception) {
                release()
                throw e
            }
        }
        private val trackFormats = (0 until extractor.trackCount).map(extractor::getTrackFormat)
        private val videoTrack = trackFormats.indexOfFirst { it.isVideo() }.also {
            if (it < 0) {
                extractor.release()
                throw IOException("The file has no video")
            }
        }
        private val format = trackFormats[videoTrack]

        /** Keyed by whether the track is sound. Video first. */
        val formats: Map<Boolean, MediaFormat> = trackFormats.sortedBy { !it.isVideo() }.associateBy { !it.isVideo() }
        val rotation = if (format.containsKey(MediaFormat.KEY_ROTATION)) format.getInteger(MediaFormat.KEY_ROTATION) else 0
        private val turned = rotation % 180 != 0
        val width = format.getInteger(if (turned) MediaFormat.KEY_HEIGHT else MediaFormat.KEY_WIDTH)
        val height = format.getInteger(if (turned) MediaFormat.KEY_WIDTH else MediaFormat.KEY_HEIGHT)
        val codec = if (format.getString(MediaFormat.KEY_MIME) == MediaFormat.MIMETYPE_VIDEO_HEVC) "hevc" else "h264"
        val header = Header(
            formats.values.map { track ->
                Triple(
                    track.getString(MediaFormat.KEY_MIME)!!,
                    if (track === format) rotation + 1_000 * (width * 10_000 + height) else track.getInteger(MediaFormat.KEY_SAMPLE_RATE),
                    listOf("csd-0", "csd-1", "csd-2").mapNotNull(track::getByteBuffer),
                )
            },
        )

        fun frameTimes(): LongArray {
            extractor.selectTrack(videoTrack)
            extractor.seekTo(0, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            var times = LongArray(1024)
            var count = 0
            while (extractor.sampleTime >= 0) {
                if (count == times.size) times = times.copyOf(count * 2)
                times[count++] = extractor.sampleTime
                extractor.advance()
            }
            return times.copyOf(count)
        }

        fun samples(each: (audio: Boolean, timeUs: Long, data: ByteBuffer, flags: Int) -> Unit) {
            trackFormats.indices.forEach(extractor::selectTrack)
            var buffer = ByteBuffer.allocateDirect(1 shl 20)
            while (extractor.sampleTime >= 0) {
                val size = extractor.sampleSize.toInt()
                if (size > buffer.capacity()) buffer = ByteBuffer.allocateDirect(size)
                buffer.clear()
                buffer.limit(extractor.readSampleData(buffer, 0))
                val key = extractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0
                each(extractor.sampleTrackIndex != videoTrack, extractor.sampleTime, buffer, if (key) C.BUFFER_FLAG_KEY_FRAME else 0)
                extractor.advance()
            }
        }

        override fun close() = extractor.release()

        private fun MediaFormat.isVideo() = getString(MediaFormat.KEY_MIME)!!.startsWith("video/")
    }
}
