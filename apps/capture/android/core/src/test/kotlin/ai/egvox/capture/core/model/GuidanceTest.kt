package ai.egvox.capture.core.model

import ai.egvox.capture.core.prompt.PromptTrigger
import ai.egvox.capture.core.record.EventContent
import ai.egvox.capture.core.task.ObjectRule
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Synthetic thresholds, not recommendations (OD-C1). */
class GuidanceTest {
    private val times = CoverageThresholds(200, 500, 300)
    private val box = Box(0.2f, 0.2f, 0.4f, 0.4f)
    private val terms = GuidanceTerms(
        "b", 5, 500, GuidanceTerms.ActiveModel("m", Accelerator.GPU), listOf(ObjectRule("tool", 600, times)),
        GuidanceTerms.ActiveModel("h", Accelerator.CPU), HandRules(1, 500, 20, 60, times, times),
    )
    private val guidance = Guidance(terms, startMs = 0)

    private fun objects(ms: Long, vararg scores: Float) =
        guidance.next(DetectorReport.Objects(ZERO + ms * 1_000, scores.map { DetectedObject("tool", it, box) }), ZERO)

    private fun outage(ms: Long) = guidance.next(DetectorReport.Unavailable(ZERO + ms * 1_000, Outage.INFERENCE_SLOW), ZERO)

    @Test
    fun `only a sure detection counts, and other objects do not`() {
        objects(0, 0.59f)
        assertEquals(Coverage.State.UNKNOWN, guidance.view.objects[0].state)
        guidance.next(DetectorReport.Objects(ZERO + 100_000, listOf(DetectedObject("other", 0.9f, box))), ZERO)
        assertEquals(Coverage.State.UNKNOWN, guidance.view.objects[0].state)
        objects(200, 0.3f, 0.6f)
        assertEquals(Coverage.State.VISIBLE, guidance.view.objects[0].state)
        assertEquals(box, guidance.view.objects[0].box)
    }

    @Test
    fun `an outage is logged once, hides the boxes and never makes an object missing`() {
        objects(0, 0.9f)
        objects(100)
        assertEquals(listOf(EventContent.GuidanceDegraded(Outage.INFERENCE_SLOW)), outage(200))
        assertEquals(emptyList<EventContent>(), outage(300))
        assertEquals(Outage.INFERENCE_SLOW, guidance.view.outage)
        // A frame from before the outage that arrives late says nothing about now.
        assertEquals(emptyList<EventContent>(), objects(150))
        assertEquals(listOf(EventContent.GuidanceRestored(4_800)), objects(5_000))
        assertNull(guidance.view.outage)
        assertEquals(Coverage.State.GRACE, guidance.view.objects[0].state)
        assertEquals(listOf(EventContent.ObjectMissing("tool", "m", true)), objects(5_500))
    }

    @Test
    fun `hands and models are logged under their own version`() {
        assertEquals(
            listOf(EventContent.ModelActivated("h", "b", Accelerator.CPU)),
            guidance.next(DetectorReport.Loaded(DetectionModel.Role.HANDS), ZERO),
        )
        fun hands(ms: Long, vararg boxes: Box) =
            guidance.next(DetectorReport.Hands(ZERO + ms * 1_000, boxes.map { DetectedHand(0.9f, it) }), ZERO)
        hands(0, box)
        assertEquals(1, guidance.view.handCount)
        val cut = Box(0f, 0.2f, 0.4f, 0.4f)
        hands(100, cut)
        assertEquals(listOf(EventContent.HandsMissing(HandRequirement.FRAMED, "h", true)), hands(600, cut))
    }

    @Test
    fun `only one of the two hand needs is active, and none during an outage`() {
        val cut = Box(0f, 0.2f, 0.4f, 0.4f)
        fun hands(ms: Long, vararg boxes: Box) {
            guidance.next(DetectorReport.Hands(ZERO + ms * 1_000, boxes.map { DetectedHand(0.9f, it) }), ZERO)
        }
        fun needs() = guidance.needs().associate { it.trigger to it.active }
        hands(0, box)
        assertEquals(emptyMap<PromptTrigger, Boolean>(), needs())
        hands(100, cut)
        hands(600, cut)
        assertEquals(mapOf(PromptTrigger.FRAMING_OFF to true), needs())
        hands(700)
        hands(1_200)
        assertEquals(mapOf(PromptTrigger.FRAMING_OFF to false, PromptTrigger.HANDS_NOT_VISIBLE to true), needs())
        outage(1_300)
        assertEquals(mapOf(PromptTrigger.FRAMING_OFF to false, PromptTrigger.HANDS_NOT_VISIBLE to false), needs())
        for (ms in listOf(1_400L, 1_600L, 1_800L)) hands(ms, box)
        assertEquals(emptyMap<PromptTrigger, Boolean>(), needs())
    }

    private companion object {
        const val ZERO = 7_000_000L
    }
}
