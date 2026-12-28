package ai.egvox.capture.core.prompt

/**
 * Something the person should put right now. It is open until the condition has cleared for good. While it is not
 * [active] nothing is asked: the object is just coming back, or the detector cannot tell.
 */
data class Need(val trigger: PromptTrigger, val subject: String? = null, val active: Boolean = true)

/**
 * Turns needs into at most one prompt at a time, by the rules of PROMPTS.md. It has no clock of its own: times are on
 * the recording clock.
 *
 * [say] starts to speak and cuts off what is being spoken. It returns false when the prompt stays silent.
 */
class PromptResolver(private val terms: PromptTerms, private val say: (Prompt) -> Boolean) {
    enum class Cause {
        COOLDOWN, HIGHER_PRIORITY_ACTIVE, CONDITION_CLEARED,
        ;

        val wire: String get() = name.lowercase()
    }

    /** How a request ended. Each one does so once. */
    sealed interface Outcome {
        val prompt: Prompt

        data class Shown(override val prompt: Prompt, val spoken: Boolean) : Outcome
        data class Suppressed(override val prompt: Prompt, val cause: Cause) : Outcome
    }

    private data class Request(val trigger: PromptTrigger, val subject: String?, val prompt: Prompt) {
        fun concerns(need: Need) = need.trigger == trigger && need.subject == subject
    }

    private val inOrder = compareBy<Request>({ it.prompt.priority }, { terms.prompts.indexOf(it.prompt) })
    private var needs = emptyList<Need>()

    /** By cooldown key. */
    private val shownAt = mutableMapOf<String, Long>()
    private var lastShownAt: Long? = null
    private var last: Pair<Request, Outcome.Shown>? = null
    private var speakingFor: Request? = null
    private var waitingFor: Request? = null

    val speaking: Prompt? get() = speakingFor?.prompt
    val waiting: Prompt? get() = waitingFor?.prompt

    /** The last prompt, for as long as its reason lasts. */
    val current: Outcome.Shown? get() = last?.takeIf { (request, _) -> needs.any(request::concerns) }?.second

    /** [now] is everything that is open, objects in the order of the task. */
    fun update(now: List<Need>, atMs: Long, speechFinished: Boolean = false): List<Outcome> {
        val opened = now.filter { need -> need.active && needs.none { it.trigger == need.trigger && it.subject == need.subject } }
        needs = now
        val outcomes = mutableListOf<Outcome>()
        fun suppress(request: Request, cause: Cause) {
            outcomes += Outcome.Suppressed(request.prompt, cause)
        }

        waitingFor?.let { request ->
            if (now.none { it.active && request.concerns(it) }) {
                waitingFor = null
                suppress(request, Cause.CONDITION_CLEARED)
            }
        }
        if (speechFinished) speakingFor = null

        val (cooling, fresh) = opened.mapNotNull(::request).partition { cooling(it.prompt, atMs) }
        cooling.forEach { suppress(it, Cause.COOLDOWN) }
        val requests = fresh.toMutableList()
        waitingFor?.takeIf { speakingFor == null }?.let { request ->
            waitingFor = null
            if (cooling(request.prompt, atMs)) suppress(request, Cause.COOLDOWN) else requests.add(0, request)
        }

        val first = requests.minWithOrNull(inOrder)
        if (first != null) {
            val speaks = speaking
            var ending = requests.filter { it !== first }.sortedWith(inOrder)
            if (speaks == null || first.prompt.isCritical && !speaks.isCritical) {
                outcomes += show(first, atMs)
            } else {
                val before = waitingFor
                if (before == null || first.prompt.priority < before.prompt.priority) {
                    waitingFor = first
                    ending = listOfNotNull(before) + ending
                } else {
                    ending = listOf(first) + ending
                }
            }
            ending.forEach { suppress(it, Cause.HIGHER_PRIORITY_ACTIVE) }
        } else if (speakingFor == null && waitingFor == null) {
            now.filter { it.active && it.trigger != PromptTrigger.RECORDING_STOPPED }.mapNotNull(::request)
                .filterNot { cooling(it.prompt, atMs) }.minWithOrNull(inOrder)?.let { outcomes += show(it, atMs) }
        }
        return outcomes
    }

    private val Prompt.isCritical get() = priority == PromptPriority.CRITICAL

    private fun request(need: Need): Request? =
        terms.prompts.firstOrNull { it.trigger == need.trigger }?.let { Request(need.trigger, need.subject, it) }

    private fun cooling(prompt: Prompt, atMs: Long): Boolean {
        fun within(since: Long?, ms: Long) = since != null && atMs - since < ms
        return within(shownAt[prompt.cooldownKey], terms.cooldownMs(prompt)) ||
            !prompt.isCritical && within(lastShownAt, terms.globalCooldownMs)
    }

    private fun show(request: Request, atMs: Long): Outcome.Shown {
        shownAt[request.prompt.cooldownKey] = atMs
        lastShownAt = atMs
        val shown = Outcome.Shown(request.prompt, say(request.prompt))
        speakingFor = request.takeIf { shown.spoken }
        last = request to shown
        return shown
    }
}
