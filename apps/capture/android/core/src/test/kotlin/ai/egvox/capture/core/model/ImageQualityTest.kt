package ai.egvox.capture.core.model

import ai.egvox.capture.core.prompt.Need
import ai.egvox.capture.core.prompt.PromptTrigger
import ai.egvox.capture.core.record.EventContent
import java.nio.ByteBuffer
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The shared vectors, which the iOS app runs too. Their limits are synthetic (OD-C1). */
class ImageQualityTest {
    private val document = vectors("image-quality")
    private val anyTimes = WarningTimes(1, 1)

    private fun cases(name: String) = document.getValue(name).jsonArray.map { it.jsonObject }.also { assertTrue(it.isNotEmpty()) }
    private fun JsonObject.expected() = getValue("bad").jsonPrimitive.booleanOrNull

    @Test
    fun `luma follows the shared vectors`() {
        for (pair in document.getValue("video_to_full_range").jsonArray.map { it.jsonArray }) {
            assertEquals(pair[1].jsonPrimitive.int, LumaCount.fullRange(pair[0].jsonPrimitive.int))
        }
        for (case in document.getValue("rgb_to_luma").jsonArray.map { it.jsonArray }) {
            val (red, green, blue, luma) = case.map { it.jsonPrimitive.int }
            assertEquals(luma, LumaCount.luma(red, green, blue))
            // Two rows of five: the pixels at x = 0 and x = 4 of the first row count, and only they have the colour.
            val pixels = ByteBuffer.allocate(2 * 5 * 4)
            for (x in listOf(0, 4)) listOf(red, green, blue).forEachIndexed { channel, value -> pixels.put(x * 4 + channel, value.toByte()) }
            val count = LumaCount.ofRgba(pixels, width = 5, height = 2)
            assertEquals(true, count.tooDark(LumaLimit(luma, 1_000, anyTimes)))
            assertEquals(true, count.tooBright(LumaLimit(luma, 1_000, anyTimes)))
        }
        for (case in cases("luma")) {
            val plane = case.getValue("plane").jsonArray.map { it.jsonPrimitive.int.toByte() }.toByteArray()
            fun size(name: String) = case.number(name).toInt()
            val count = LumaCount.of(
                ByteBuffer.wrap(plane), size("width"), size("height"), size("stride"), videoRange = case.text("range") == "video",
            )
            val limit = case.getValue("limit").jsonObject
            val dark = "luma_max" in limit
            val rule = LumaLimit(
                limit.number(if (dark) "luma_max" else "luma_min").toInt(), limit.number("pixels_permille").toInt(), anyTimes,
            )
            assertEquals(case.text("name"), case.expected(), if (dark) count.tooDark(rule) else count.tooBright(rule))
        }
    }

    @Test
    fun `turning follows the shared vectors`() {
        for (case in cases("gyroscope")) {
            val window = TurningWindow(TurningLimit(case.number("speed_mrad_s").toInt(), case.number("window_ms").toInt(), anyTimes))
            for (sample in case.getValue("samples").jsonArray.map { it.jsonObject }) {
                val (x, y, z) = sample.getValue("xyz").jsonArray.map { it.jsonPrimitive.long }
                window.add(sample.number("at_ms") * 1_000, x, y, z)
            }
            assertEquals(case.text("name"), case.expected(), window.unstable(case.number("at_ms") * 1_000))
        }
    }

    @Test
    fun `warnings follow the shared vectors`() {
        val limits = document.getValue("limits").jsonObject
        val times = WarningTimes(limits.number("onset_ms"), limits.number("clear_ms"))
        val rules = QualityRules(5, limits.number("max_result_gap_ms"), null, null, TurningLimit(1, 2, times))
        for (vector in cases("warnings")) {
            var warnings = QualityWarnings(rules, 0)
            vector.getValue("steps").jsonArray.map { it.jsonObject }.forEachIndexed { n, step ->
                val at = step.number("at_ms")
                val input = step.text("input")
                val event = if (input == "segment_started") {
                    warnings = QualityWarnings(rules, at)
                    null
                } else {
                    val bad = when (input) {
                        "bad" -> true
                        "good" -> false
                        "unavailable" -> null
                        else -> error("unknown input")
                    }
                    warnings.next(QualityResult(QualityCheck.CAMERA_UNSTABLE, bad, ZERO + at * 1_000), ZERO)
                }
                val where = "${vector.text("name")}, step $n"
                val expected = step.getValue("event").takeIf { it != JsonNull }?.jsonObject
                assertEquals(where, expected?.let { it + ("kind" to JsonPrimitive("unstable")) }, event?.let { it.data + ("type" to JsonPrimitive(it.type)) })
                val need = when (step.text("state")) {
                    "MISSING" -> listOf(Need(PromptTrigger.CAMERA_UNSTABLE))
                    "RECOVERING" -> listOf(Need(PromptTrigger.CAMERA_UNSTABLE, active = false))
                    else -> emptyList()
                }
                assertEquals(where, need, warnings.needs(at))
            }
        }
    }

    @Test
    fun `a warning is held but asks for nothing once its results stop`() {
        val dark = LumaLimit(20, 500, WarningTimes(500, 300))
        val warnings = QualityWarnings(QualityRules(5, 500, dark, null, null), 0)
        fun result(ms: Long, bad: Boolean?) = warnings.next(QualityResult(QualityCheck.TOO_DARK, bad, ZERO + ms * 1_000), ZERO)
        result(0, true)
        assertEquals(EventContent.QualityWarning(QualityCheck.TOO_DARK), result(500, true))
        fun active(ms: Long) = warnings.needs(ms).single().active
        assertEquals(listOf(true, false), listOf(active(1_000), active(1_001)))
        result(600, null)
        assertEquals(false, active(600))
        result(700, true)
        assertEquals(true, active(700))
    }

    @Test
    fun `frames are picked at the rate of the profile`() {
        val sampler = FrameSampler(5)
        assertEquals(10, (0L until 60).count { sampler.take(it * 33_333) })
    }

    private companion object {
        const val ZERO = 7_000_000L
    }
}
