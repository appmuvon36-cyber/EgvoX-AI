package ai.egvox.capture.core.prompt

import ai.egvox.capture.core.model.number
import ai.egvox.capture.core.model.text
import ai.egvox.capture.core.model.vectors
import ai.egvox.capture.core.prompt.PromptResolver.Outcome
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The shared vectors, which the iOS app runs too. */
class PromptResolverTest {
    private val document = vectors("prompt-resolver")
    private val catalog = PromptCatalog.parse(document.getValue("catalog").jsonObject)
    private val terms = document.getValue("guidance").jsonObject.let { guidance ->
        PromptTerms(
            catalog.versionId, catalog.prompts, guidance.number("global_cooldown_ms"),
            guidance.getValue("cooldowns_ms").jsonObject.mapValues { it.value.jsonPrimitive.long }, voice = true,
        )
    }

    private fun JsonObject.flag(name: String) = getValue(name).jsonPrimitive.boolean
    private fun JsonObject.optional(name: String) = getValue(name).jsonPrimitive.contentOrNull

    private fun Outcome.wire() = when (this) {
        is Outcome.Shown -> mapOf("type" to "prompt_shown", "prompt_key" to prompt.key)
        is Outcome.Suppressed -> mapOf("type" to "prompt_suppressed", "prompt_key" to prompt.key, "cause" to cause.wire)
    }

    @Test
    fun `prompts follow the shared vectors`() {
        val vectors = document.getValue("vectors").jsonArray.map { it.jsonObject }
        assertTrue(vectors.isNotEmpty())
        for (vector in vectors) {
            val resolver = PromptResolver(terms) { vector.flag("voice") }
            vector.getValue("steps").jsonArray.map { it.jsonObject }.forEachIndexed { n, step ->
                val needs = step.getValue("needs").jsonArray.map { it.jsonObject }.map { need ->
                    val trigger = Json.decodeFromJsonElement(PromptTrigger.serializer(), need.getValue("trigger"))
                    Need(trigger, need.optional("object_key"), need.flag("active"))
                }
                val outcomes = resolver.update(needs, step.number("at_ms"), step.flag("speech_finished"))
                val where = "${vector.text("name")}, step $n"
                val expected = step.getValue("events").jsonArray.map { e -> e.jsonObject.mapValues { it.value.jsonPrimitive.content } }
                assertEquals(where, expected, outcomes.map { it.wire() })
                assertEquals(where, step.optional("speaking"), resolver.speaking?.key)
                assertEquals(where, step.optional("waiting"), resolver.waiting?.key)
            }
        }
    }

    @Test
    fun `channels follow the shared vectors`() {
        val vectors = document.getValue("channels").jsonArray.map { it.jsonObject }
        assertTrue(vectors.isNotEmpty())
        for (vector in vectors) {
            val wanted = vector.getValue("prompt").jsonObject
            val prompt = catalog.prompts.first()
                .copy(channels = Prompt.Channels(wanted.flag("voice"), visual = true, wanted.flag("haptic")))
            val allowed = PromptTerms.mayUseVoice(
                vector.flag("voice_enabled"), vector.flag("has_audio"), vector.flag("prompts_in_audio_track"),
            )
            val spoken = terms.copy(voice = allowed).speaks(prompt, vector.flag("user_voice_on")) && vector.flag("voice_installed")
            assertEquals(
                vector.text("name"),
                vector.getValue("expect").jsonArray.map { it.jsonPrimitive.content }, prompt.used(spoken).map { it.wire },
            )
        }
    }

    @Test
    fun `the shown prompt stays for as long as its reason`() {
        val resolver = PromptResolver(terms) { false }
        val cup = Need(PromptTrigger.OBJECT_MISSING, "cup")
        assertEquals(1, resolver.update(listOf(cup), 0).size)
        assertEquals("object_gone", resolver.current?.prompt?.key)
        assertEquals(0, resolver.update(listOf(cup.copy(active = false)), 100).size)
        assertEquals("object_gone", resolver.current?.prompt?.key)
        assertEquals(1, resolver.update(listOf(Need(PromptTrigger.OBJECT_MISSING, "towel")), 200).size)
        assertNull(resolver.current)
    }
}
