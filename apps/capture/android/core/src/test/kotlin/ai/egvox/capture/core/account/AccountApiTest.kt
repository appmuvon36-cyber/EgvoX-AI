package ai.egvox.capture.core.account

import ai.egvox.capture.core.ApiFixture
import ai.egvox.capture.core.json
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test

class AccountApiTest {
    @get:Rule val fixture = ApiFixture()

    private suspend fun statusFor(items: String): VerificationStatus {
        fixture.sessions.restore()
        fixture.server.enqueue(
            json(200, """{"user_id":"user-1","email":"test@example.invalid","profile":{"id":"user-1","display_name":"Test","status":"active"}}"""),
        )
        fixture.server.enqueue(json(200, """{"items":$items}"""))
        return AccountApi(fixture.api).load().verification
    }

    private fun case(type: String, id: String, status: String) =
        """{"id":"c","subject_type":"$type","subject_id":"$id","case_type":"identity","status":"$status"}"""

    @Test
    fun `newest personal case wins over organization cases`() = runTest {
        val items = "[${case("organization", "org-1", "approved")},${case("freelancer", "user-1", "under_review")}," +
            "${case("freelancer", "user-1", "rejected")}]"
        assertEquals(VerificationStatus.UNDER_REVIEW, statusFor(items))
    }

    @Test
    fun `no case or only a draft means not started`() = runTest {
        assertEquals(VerificationStatus.NOT_STARTED, statusFor("[]"))
        assertEquals(VerificationStatus.NOT_STARTED, statusFor("[${case("freelancer", "user-1", "draft")}]"))
    }

    @Test
    fun `an unknown status is not mistaken for approval`() = runTest {
        assertEquals(VerificationStatus.UNKNOWN, statusFor("[${case("freelancer", "user-1", "new_status")}]"))
    }
}
