package ai.egvox.capture

import ai.egvox.capture.core.model.Accelerator
import ai.egvox.capture.core.model.Box
import ai.egvox.capture.core.model.CoverageThresholds
import ai.egvox.capture.core.model.DetectedHand
import ai.egvox.capture.core.model.DetectedObject
import ai.egvox.capture.core.model.DetectorReport
import ai.egvox.capture.core.model.GuidanceTerms
import ai.egvox.capture.core.model.HandRules
import ai.egvox.capture.core.model.LumaLimit
import ai.egvox.capture.core.model.QualityRules
import ai.egvox.capture.core.model.WarningTimes
import ai.egvox.capture.core.prompt.Prompt
import ai.egvox.capture.core.prompt.PromptPriority
import ai.egvox.capture.core.prompt.PromptTerms
import ai.egvox.capture.core.prompt.PromptTrigger
import ai.egvox.capture.core.record.AudioRoute
import ai.egvox.capture.core.task.LocalizedText
import ai.egvox.capture.core.task.ObjectRule
import ai.egvox.capture.record.Prompter
import java.util.concurrent.CopyOnWriteArrayList

/** Synthetic thresholds, not recommendations (OD-C1). */
object GuidanceFixture {
    private val times = CoverageThresholds(200, 500, 300)
    val terms = GuidanceTerms(
        "bundle", 5, 5_000,
        GuidanceTerms.ActiveModel("objects", Accelerator.CPU), listOf(ObjectRule("wrench", 600, times), ObjectRule("panel", 600, times)),
        GuidanceTerms.ActiveModel("hands", Accelerator.CPU), HandRules(2, 500, 20, 60, times, times),
        mapOf("wrench" to LocalizedText("Torque wrench", "Kunci momen"), "panel" to LocalizedText("Service panel", "Panel servis")),
    )

    fun objects(frameUs: Long, vararg keys: String) = DetectorReport.Objects(
        frameUs,
        keys.map { DetectedObject(it, 0.9f, if (it == "wrench") Box(0.1f, 0.35f, 0.4f, 0.8f) else Box(0.55f, 0.15f, 0.9f, 0.6f)) },
    )

    /** The first two of these are the objects of [terms]. */
    val crowded = terms.copy(
        objects = listOf("wrench", "panel", "bolt", "gasket", "cover", "gauge").map { ObjectRule(it, 600, times) },
        labels = terms.labels + mapOf(
            "bolt" to LocalizedText("Bolt", "Baut"), "gasket" to LocalizedText("Gasket", "Paking"),
            "cover" to LocalizedText("Cover", "Penutup"), "gauge" to LocalizedText("Gauge", "Alat ukur"),
        ),
    )

    fun hands(frameUs: Long, count: Int, nearEdge: Boolean = false) = DetectorReport.Hands(
        frameUs,
        List(count) {
            val left = if (nearEdge) 0.03f else 0.3f + it * 0.2f
            DetectedHand(0.9f, Box(left, 0.5f, left + 0.15f, 0.8f))
        },
    )

    val quality = QualityRules(5, 5_000, LumaLimit(20, 500, WarningTimes(500, 300)), null, null)

    /** Synthetic cooldowns. The sentences are those of the shared example. */
    val prompts = PromptTerms(
        "00000000-0000-4000-8000-000000000071",
        listOf(
            prompt("target_object_not_visible", PromptTrigger.OBJECT_MISSING, PromptPriority.HIGH, "Target object is not visible.", "Objek target tidak terlihat."),
            prompt("show_both_hands", PromptTrigger.HANDS_NOT_VISIBLE, PromptPriority.MEDIUM, "Show both hands.", "Tunjukkan kedua tangan."),
            prompt("too_dark", PromptTrigger.TOO_DARK, PromptPriority.MEDIUM, "Too dark. Add more light.", "Kamera terlalu gelap. Tambah cahaya."),
            prompt("stopped", PromptTrigger.RECORDING_STOPPED, PromptPriority.CRITICAL, "Recording stopped.", "Rekaman berhenti."),
        ),
        globalCooldownMs = 1_000, cooldownsMs = mapOf("any" to 5_000), voice = true,
    )

    private fun prompt(key: String, trigger: PromptTrigger, priority: PromptPriority, en: String, id: String) =
        Prompt(key, trigger, priority, "any", Prompt.Channels(voice = true, visual = true, haptic = true), LocalizedText(en, id))
}

/** Says nothing and remembers what it was asked to say. */
class FakePrompter(private val on: () -> Boolean) : Prompter {
    @Volatile var speech = Prompter.Speech.STARTED
    @Volatile var end: () -> Unit = {}
    val said = CopyOnWriteArrayList<String>()
    @Volatile var vibrations = 0
    override val voiceOn get() = on()
    @Volatile override var route = AudioRoute.BUILT_IN
    override fun open() = Unit
    override fun speak(text: LocalizedText, onEnd: () -> Unit): Prompter.Speech {
        if (speech == Prompter.Speech.STARTED) {
            said += text.en
            end = onEnd
        }
        return speech
    }
    override fun vibrate() {
        vibrations++
    }
    override fun close() = Unit
}
