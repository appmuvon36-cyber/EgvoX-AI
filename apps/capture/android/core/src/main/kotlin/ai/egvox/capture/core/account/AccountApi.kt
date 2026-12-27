package ai.egvox.capture.core.account

import ai.egvox.capture.core.net.ApiClient
import ai.egvox.capture.core.net.HttpMethod
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

data class Account(
    val userId: String,
    val email: String,
    val displayName: String?,
    val verification: VerificationStatus,
)

enum class VerificationStatus {
    NOT_STARTED, SUBMITTED, UNDER_REVIEW, CHANGES_REQUESTED, APPROVED, REJECTED, SUSPENDED, EXPIRED,

    /** The server sent a status this app version does not know. It must not be shown as any other status. */
    UNKNOWN,
}

/** Reads the signed-in person from the existing identity and verification endpoints. */
class AccountApi(private val api: ApiClient) {
    suspend fun load(): Account {
        val me = api.call(HttpMethod.GET, "me", MeResponse.serializer())
        val cases = api.call(HttpMethod.GET, "verification/status", VerificationResponse.serializer())
        return Account(me.userId, me.email, me.profile.displayName, cases.personalStatus(me.userId))
    }

    /** The endpoint also returns cases of the person's organizations; only their own identity matters here. */
    private fun VerificationResponse.personalStatus(userId: String): VerificationStatus {
        // Newest first, as ordered by the server. Drafts were never sent, so they count as not started.
        val case = items.firstOrNull { it.subjectType == "freelancer" && it.subjectId == userId && it.status != "draft" }
            ?: return VerificationStatus.NOT_STARTED
        return VerificationStatus.entries.firstOrNull { it.name.lowercase() == case.status } ?: VerificationStatus.UNKNOWN
    }

    @Serializable
    private data class MeResponse(@SerialName("user_id") val userId: String, val email: String, val profile: Profile)

    @Serializable
    private data class Profile(@SerialName("display_name") val displayName: String? = null)

    @Serializable
    private data class VerificationResponse(val items: List<Case>)

    @Serializable
    private data class Case(
        @SerialName("subject_type") val subjectType: String,
        @SerialName("subject_id") val subjectId: String,
        val status: String,
    )
}
