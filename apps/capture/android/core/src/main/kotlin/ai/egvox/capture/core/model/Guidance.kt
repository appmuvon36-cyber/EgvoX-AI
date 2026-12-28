package ai.egvox.capture.core.model

import ai.egvox.capture.core.prompt.Need
import ai.egvox.capture.core.prompt.PromptTrigger
import ai.egvox.capture.core.record.EventContent
import ai.egvox.capture.core.task.DetectionRules
import ai.egvox.capture.core.task.LocalizedText
import ai.egvox.capture.core.task.ObjectRule
import kotlinx.serialization.Serializable

/**
 * The models and rules a recording runs with. They are fixed when it starts, whatever is published or revoked later. A
 * part without a usable model is null, and the recording goes on without it.
 */
@Serializable
data class GuidanceTerms(
    val bundleVersionId: String,
    val sampleHz: Int,
    val maxGapMs: Long,
    val objectModel: ActiveModel?,
    val objects: List<ObjectRule>,
    val handModel: ActiveModel?,
    val hands: HandRules?,
    /** As the task names the objects, by key. */
    val labels: Map<String, LocalizedText> = emptyMap(),
) {
    @Serializable
    data class ActiveModel(val versionId: String, val accelerator: Accelerator)

    companion object {
        /** Null when no part has a model. */
        fun of(rules: DetectionRules, models: Map<DetectionModel.Role, UsableModel>, labels: Map<String, LocalizedText>): GuidanceTerms? {
            fun active(role: DetectionModel.Role) = models[role]?.let { ActiveModel(it.model.versionId, it.accelerator) }
            val objects = active(DetectionModel.Role.OBJECTS)
            val hands = active(DetectionModel.Role.HANDS)
            if (objects == null && hands == null) return null
            return GuidanceTerms(
                rules.bundleVersionId, rules.sampleHz, rules.maxGapMs, objects, rules.objects.takeIf { objects != null }.orEmpty(),
                hands, rules.hands.takeIf { hands != null }, labels,
            )
        }
    }
}

/** Edges from 0 to 1 of the upright picture. */
data class Box(val left: Float, val top: Float, val right: Float, val bottom: Float)

/** [box] is on the recorded video. */
data class DetectedObject(val key: String, val score: Float, val box: Box)

/** Why there are no results. The names are those of the event log. */
enum class Outage {
    THERMAL, LOW_POWER, MODEL_UNAVAILABLE, INFERENCE_FAILED, INFERENCE_SLOW,
    ;

    val wire: String get() = name.lowercase()
}

/** What the detector of a running segment has to say. A frame's time is when it was captured, not when it was analysed. */
sealed interface DetectorReport {
    data class Loaded(val role: DetectionModel.Role) : DetectorReport
    data class Objects(val frameUs: Long, val found: List<DetectedObject>) : DetectorReport
    data class Hands(val frameUs: Long, val found: List<DetectedHand>) : DetectorReport
    data class Unavailable(val atUs: Long, val cause: Outage) : DetectorReport
}

/**
 * Advice during one segment of a recording that began at [startMs] of its clock. It is shown, and logged as
 * `device_advisory`, and never decides anything about the recording (FR-C-44).
 */
class Guidance(private val terms: GuidanceTerms, startMs: Long) {
    data class ObjectStatus(
        val key: String,
        val label: LocalizedText?,
        val state: Coverage.State = Coverage.State.UNKNOWN,
        val searching: Boolean = false,
        /** Where it is now. Null as soon as a result does not have it. */
        val box: Box? = null,
    )

    /** [handCount] is null when the task has no hand requirement. While there is an [outage] the states may no longer be true. */
    data class View(
        val objects: List<ObjectStatus>,
        val handCount: Int?,
        val handsNearEdge: Boolean = false,
        val outage: Outage? = null,
    )

    private val objects = terms.objects.map { it to Coverage(it.thresholds, terms.maxGapMs).apply { start(startMs) } }
    private val hands = terms.hands?.let { HandCoverage(it, terms.maxGapMs).apply { start(startMs) } }
    private var openHandTriggers = emptySet<PromptTrigger>()
    private var lastObjectsMs = startMs
    private var outageSinceMs = 0L

    var view = View(terms.objects.map { ObjectStatus(it.key, terms.labels[it.key]) }, hands?.count)
        private set

    /** What is missing now, for the prompts. During an outage nobody can tell, so nothing is active. */
    fun needs(): List<Need> {
        val certain = view.outage == null
        return objects.filter { (_, machine) -> machine.state.open }.map { (rule, machine) ->
            Need(PromptTrigger.OBJECT_MISSING, rule.key, certain && machine.state == Coverage.State.MISSING)
        } + openHandTriggers.map { Need(it, active = certain && it == handTrigger()) }
    }

    /** Hands that cannot be seen are not framed either, so only one of the two is asked for (MODEL_BUNDLE.md §7). */
    private fun handTrigger(): PromptTrigger? = when (Coverage.State.MISSING) {
        hands?.visible -> PromptTrigger.HANDS_NOT_VISIBLE
        hands?.framed -> PromptTrigger.FRAMING_OFF
        else -> null
    }

    private val Coverage.State.open get() = this == Coverage.State.MISSING || this == Coverage.State.RECOVERING

    /** Returns what belongs in the event log. [zeroUs] is the zero of the recording clock. */
    fun next(report: DetectorReport, zeroUs: Long): List<EventContent> {
        fun ms(us: Long) = (us - zeroUs) / 1_000
        return when (report) {
            is DetectorReport.Loaded -> {
                val model = if (report.role == DetectionModel.Role.HANDS) terms.handModel else terms.objectModel
                listOfNotNull(model?.let { EventContent.ModelActivated(it.versionId, terms.bundleVersionId, it.accelerator) })
            }
            is DetectorReport.Unavailable -> unavailable(ms(report.atUs), report.cause)
            is DetectorReport.Objects -> restored(ms(report.frameUs)) + objects(ms(report.frameUs), report.found)
            is DetectorReport.Hands -> restored(ms(report.frameUs)) + hands(ms(report.frameUs), report.found)
        }
    }

    private fun unavailable(atMs: Long, cause: Outage): List<EventContent> {
        objects.forEach { (_, machine) -> machine.unavailable() }
        hands?.unavailable()
        if (view.outage != null) return emptyList()
        outageSinceMs = atMs
        view = view.copy(objects = view.objects.map { it.copy(box = null) }, handsNearEdge = false, outage = cause)
        return listOf(EventContent.GuidanceDegraded(cause))
    }

    /** A frame from before the outage does not end it. */
    private fun restored(atMs: Long): List<EventContent> {
        if (view.outage == null || atMs < outageSinceMs) return emptyList()
        view = view.copy(outage = null)
        return listOf(EventContent.GuidanceRestored(atMs - outageSinceMs))
    }

    private fun objects(atMs: Long, found: List<DetectedObject>): List<EventContent> {
        val model = terms.objectModel
        if (model == null || view.outage != null || atMs < lastObjectsMs) return emptyList()
        lastObjectsMs = atMs
        val events = mutableListOf<EventContent>()
        val states = objects.map { (rule, machine) ->
            val best = found.filter { it.key == rule.key && it.score * 1_000 >= rule.minConfidencePermille }.maxByOrNull { it.score }
            when (val event = machine.result(best != null, atMs)) {
                is Coverage.Event.Missing -> events += EventContent.ObjectMissing(rule.key, model.versionId, event.seenBefore)
                is Coverage.Event.Recovered -> events += EventContent.ObjectRecovered(rule.key, model.versionId, event.missingMs)
                null -> Unit
            }
            ObjectStatus(rule.key, terms.labels[rule.key], machine.state, machine.searching, best?.box)
        }
        view = view.copy(objects = states)
        return events
    }

    private fun hands(atMs: Long, found: List<DetectedHand>): List<EventContent> {
        val model = terms.handModel
        if (model == null || hands == null || view.outage != null) return emptyList()
        val events = hands.result(found, atMs).map { (requirement, event) ->
            when (event) {
                is Coverage.Event.Missing -> EventContent.HandsMissing(requirement, model.versionId, event.seenBefore)
                is Coverage.Event.Recovered -> EventContent.HandsRecovered(requirement, model.versionId, event.missingMs)
            }
        }
        openHandTriggers = openHandTriggers.filter {
            (if (it == PromptTrigger.HANDS_NOT_VISIBLE) hands.visible else hands.framed).open
        }.toSet() + setOfNotNull(handTrigger())
        view = view.copy(handCount = hands.count, handsNearEdge = hands.nearEdge)
        return events
    }
}
