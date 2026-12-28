package ai.egvox.capture

import ai.egvox.capture.core.model.Accelerator
import ai.egvox.capture.core.model.Box
import ai.egvox.capture.core.model.CoverageThresholds
import ai.egvox.capture.core.model.DetectedHand
import ai.egvox.capture.core.model.DetectedObject
import ai.egvox.capture.core.model.DetectorReport
import ai.egvox.capture.core.model.GuidanceTerms
import ai.egvox.capture.core.model.HandRules
import ai.egvox.capture.core.task.LocalizedText
import ai.egvox.capture.core.task.ObjectRule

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

    fun hands(frameUs: Long, count: Int) =
        DetectorReport.Hands(frameUs, List(count) { DetectedHand(0.9f, Box(0.3f + it * 0.2f, 0.5f, 0.45f + it * 0.2f, 0.8f)) })
}
