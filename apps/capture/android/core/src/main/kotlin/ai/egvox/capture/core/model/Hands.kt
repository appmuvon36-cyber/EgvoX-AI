package ai.egvox.capture.core.model

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** The hand requirement of a profile. */
@Serializable
data class HandRules(
    @SerialName("min_hands") val minHands: Int,
    @SerialName("min_confidence_permille") val minConfidencePermille: Int,
    @SerialName("edge_margin_permille") val edgeMarginPermille: Int,
    @SerialName("near_edge_margin_permille") val nearEdgeMarginPermille: Int,
    val visible: CoverageThresholds,
    val framed: CoverageThresholds,
) {
    val usable: Boolean
        get() = minHands in 1..2 && minConfidencePermille in 0..1_000 && edgeMarginPermille in 0..1_000 &&
            nearEdgeMarginPermille in edgeMarginPermille + 1..1_000 && visible.usable && framed.usable
}

/** [box] is on the recorded video, not on the picture that was analysed. */
data class DetectedHand(val score: Float, val box: Box)

enum class HandRequirement { VISIBLE, FRAMED }

/** The hand requirement as two machines side by side (MODEL_BUNDLE.md §7). */
class HandCoverage(private val rules: HandRules, maxGapMs: Long) {
    private val visibleMachine = Coverage(rules.visible, maxGapMs)
    private val framedMachine = Coverage(rules.framed, maxGapMs)
    private var lastMs = 0L

    val visible: Coverage.State get() = visibleMachine.state
    val framed: Coverage.State get() = framedMachine.state

    /** A hand comes close to the edge. A cue on the screen, never logged. */
    var nearEdge = false
        private set

    /** How many hands the last result had. */
    var count = 0
        private set

    fun start(atMs: Long) {
        visibleMachine.start(atMs)
        framedMachine.start(atMs)
        lastMs = atMs
        nearEdge = false
        count = 0
    }

    fun unavailable() {
        visibleMachine.unavailable()
        framedMachine.unavailable()
        nearEdge = false
    }

    fun result(hands: List<DetectedHand>, atMs: Long): List<Pair<HandRequirement, Coverage.Event>> {
        if (atMs < lastMs) return emptyList()
        lastMs = atMs
        val found = hands.filter { it.score * 1_000 >= rules.minConfidencePermille }.map { it.box.marginPermille() }
        val clear = found.filter { it >= rules.edgeMarginPermille }
        count = found.size
        nearEdge = clear.any { it < rules.nearEdgeMarginPermille }
        return listOf(
            HandRequirement.VISIBLE to visibleMachine.result(found.size >= rules.minHands, atMs),
            HandRequirement.FRAMED to framedMachine.result(clear.size >= rules.minHands, atMs),
        ).mapNotNull { (requirement, event) -> event?.let { requirement to it } }
    }

    private fun Box.marginPermille(): Float = minOf(left * 1_000, top * 1_000, 1_000 - right * 1_000, 1_000 - bottom * 1_000)
}
