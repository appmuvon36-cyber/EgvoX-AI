package ai.egvox.capture.ui.earnings

import ai.egvox.capture.core.earnings.Eligibility
import ai.egvox.capture.core.earnings.Payout
import ai.egvox.capture.core.earnings.PayoutAccount
import ai.egvox.capture.core.earnings.PayoutApi
import ai.egvox.capture.core.net.ApiException
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/** Withdrawals of one region through the existing payout routes. Nothing here is kept on the phone or queued. */
class WithdrawModel(
    private val region: String,
    private val api: PayoutApi,
    private val scope: CoroutineScope,
    private val onChanged: () -> Unit,
) {
    enum class Message { REQUESTED, REFUSED, CHANGED }

    data class Answer(val eligibility: Eligibility, val accounts: List<PayoutAccount>, val payouts: List<Payout>) {
        val account: PayoutAccount? get() = accounts.firstOrNull { it.active }
    }

    data class State(
        val answer: Answer? = null,
        /** This account may not use the payout routes. */
        val forbidden: Boolean = false,
        val refreshing: Boolean = false,
        val error: ApiException? = null,
        val acting: Boolean = false,
        val actionError: ApiException? = null,
        val message: Message? = null,
        /** Counts accepted requests, so that the form knows when to empty itself. */
        val requested: Int = 0,
    ) {
        val confirmed: Boolean get() = answer != null && !refreshing && error == null && !acting
    }

    private class Attempt(val amountMinor: Long, val key: String)

    private val mutableState = MutableStateFlow(State())
    val state: StateFlow<State> = mutableState.asStateFlow()
    private var attempt: Attempt? = null

    fun refresh() {
        if (state.value.refreshing || state.value.acting) return
        mutableState.update { it.copy(refreshing = true) }
        scope.launch { load() }
    }

    /** What was said about the last command is over with the visit. */
    fun leave() = mutableState.update { it.copy(message = null, actionError = null) }

    /** An unanswered request is repeated with the same key, so the server carries it out once. */
    fun request(amountMinor: Long) = perform(Message.REQUESTED, Message.REFUSED) {
        val current = attempt?.takeIf { it.amountMinor == amountMinor } ?: Attempt(amountMinor, UUID.randomUUID().toString()).also { attempt = it }
        try {
            api.request(region, amountMinor, current.key)
            attempt = null
        } catch (e: ApiException.Rejected) {
            if (e.status in 400..499) attempt = null
            throw e
        }
    }

    fun cancel(payout: Payout) = perform(done = null, refused = Message.CHANGED) { api.cancel(region, payout.id) }

    private fun perform(done: Message?, refused: Message, command: suspend () -> Unit) {
        if (state.value.acting) return
        mutableState.update { it.copy(acting = true, actionError = null, message = null) }
        scope.launch {
            val error = try {
                command()
                null
            } catch (e: ApiException) {
                e
            }
            val conflict = (error as? ApiException.Rejected)?.status in CONFLICTS
            if (error == null || error is ApiException.Rejected) load()
            mutableState.update {
                val message = when {
                    error == null -> done
                    !conflict || it.error != null -> null
                    // Otherwise the reason in the answer explains the refusal.
                    refused == Message.REFUSED && it.answer?.eligibility?.eligible != true -> null
                    else -> refused
                }
                it.copy(
                    acting = false,
                    actionError = error.takeUnless { conflict },
                    message = message,
                    requested = if (error == null && done == Message.REQUESTED) it.requested + 1 else it.requested,
                )
            }
            if (error == null) onChanged()
        }
    }

    private suspend fun load() {
        try {
            val answer = Answer(api.eligibility(region), api.accounts(region), api.payouts(region))
            mutableState.update { it.copy(answer = answer, forbidden = false, refreshing = false, error = null) }
        } catch (e: ApiException) {
            val forbidden = e is ApiException.Rejected && e.status == 403
            mutableState.update { it.copy(refreshing = false, forbidden = forbidden, error = e.takeUnless { forbidden }) }
        }
    }

    private companion object {
        /** Refused because of what the server holds, not because of the request itself. */
        val CONFLICTS = setOf(409, 422)
    }
}
