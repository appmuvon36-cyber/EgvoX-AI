package ai.egvox.capture.core.model

import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

internal fun vectors(name: String): JsonObject =
    Json.parseToJsonElement(File(System.getProperty("egvox.vectors"), "$name.json").readText()).jsonObject

internal fun JsonObject.text(name: String) = getValue(name).jsonPrimitive.content
internal fun JsonObject.number(name: String) = getValue(name).jsonPrimitive.long

/** The shared vectors, which the iOS app runs too. */
class CoverageTest {
    private val lenient = Json { ignoreUnknownKeys = true }

    private fun Coverage.Event.wire(): Map<String, String> = when (this) {
        is Coverage.Event.Missing -> mapOf("cause" to if (seenBefore) "lost" else "never_seen")
        is Coverage.Event.Recovered -> mapOf("missing_ms" to "$missingMs")
    }

    @Test
    fun `required objects follow the shared vectors`() {
        val vectors = vectors("object-coverage").getValue("vectors").jsonArray.map { it.jsonObject }
        assertTrue(vectors.isNotEmpty())
        for (vector in vectors) {
            val limits = vector.getValue("thresholds").jsonObject
            val machine = Coverage(
                lenient.decodeFromJsonElement(CoverageThresholds.serializer(), limits), limits.number("max_result_gap_ms"),
            )
            vector.getValue("steps").jsonArray.map { it.jsonObject }.forEachIndexed { n, step ->
                val at = step.number("at_ms")
                var event: Coverage.Event? = null
                when (step.text("input")) {
                    "segment_started" -> machine.start(at)
                    "unavailable" -> machine.unavailable()
                    "detected" -> event = machine.result(true, at)
                    "absent" -> event = machine.result(false, at)
                    else -> error("unknown input")
                }
                val where = "${vector.text("name")}, step $n"
                assertEquals(where, step.text("state"), machine.state.name)
                assertEquals(where, step.getValue("searching").jsonPrimitive.boolean, machine.searching)
                val expected = step.getValue("event").takeIf { it != JsonNull }?.jsonObject
                assertEquals(where, expected?.let { e -> (e - "type").mapValues { it.value.jsonPrimitive.content } }, event?.wire())
                if (expected != null) assertEquals(where, expected.text("type") == "object_missing", event is Coverage.Event.Missing)
            }
        }
    }

    @Test
    fun `hands follow the shared vectors`() {
        val document = vectors("hand-coverage")
        val rules = Json.decodeFromJsonElement(HandRules.serializer(), document.getValue("hands"))
        assertTrue(rules.usable)
        val vectors = document.getValue("vectors").jsonArray.map { it.jsonObject }
        assertTrue(vectors.isNotEmpty())
        for (vector in vectors) {
            val machine = HandCoverage(rules, document.number("max_result_gap_ms"))
            vector.getValue("steps").jsonArray.map { it.jsonObject }.forEachIndexed { n, step ->
                val at = step.number("at_ms")
                var events = emptyList<Pair<HandRequirement, Coverage.Event>>()
                when (step.text("input")) {
                    "segment_started" -> machine.start(at)
                    "unavailable" -> machine.unavailable()
                    "hands" -> events = machine.result(step.getValue("hands").jsonArray.map { hand(it.jsonObject) }, at)
                    else -> error("unknown input")
                }
                val where = "${vector.text("name")}, step $n"
                assertEquals(where, step.text("visible"), machine.visible.name)
                assertEquals(where, step.text("framed"), machine.framed.name)
                assertEquals(where, step.getValue("near_edge").jsonPrimitive.boolean, machine.nearEdge)
                assertEquals(
                    where,
                    step.getValue("events").jsonArray.map { e -> (e.jsonObject - "type").mapValues { it.value.jsonPrimitive.content } },
                    events.map { (requirement, event) -> event.wire() + ("requirement" to requirement.name.lowercase()) },
                )
            }
        }
    }

    private fun hand(json: JsonObject): DetectedHand {
        val (left, top, right, bottom) = json.getValue("box_permille").jsonArray.map { it.jsonPrimitive.int / 1_000f }
        return DetectedHand(json.number("confidence_permille") / 1_000f, Box(left, top, right, bottom))
    }
}
