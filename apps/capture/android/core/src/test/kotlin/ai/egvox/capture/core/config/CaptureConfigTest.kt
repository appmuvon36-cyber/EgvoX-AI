package ai.egvox.capture.core.config

import ai.egvox.capture.core.config.CaptureConfig.Problem
import ai.egvox.capture.core.config.CaptureConfig.Result
import java.util.Base64
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class CaptureConfigTest {
    private val api = "https://api.example.invalid"
    private val supabase = "https://project.example.invalid"

    private fun jwt(role: String) = listOf("""{"alg":"HS256"}""", """{"role":"$role"}""", "signature")
        .joinToString(".") { Base64.getUrlEncoder().withoutPadding().encodeToString(it.toByteArray()) }

    private fun problems(api: String = this.api, supabase: String = this.supabase, key: String = "sb_publishable_x") =
        (CaptureConfig.parse(api, supabase, key) as Result.Invalid).problems

    @Test
    fun `publishable and anon keys are accepted`() {
        assertTrue(CaptureConfig.parse(api, supabase, "sb_publishable_x") is Result.Valid)
        assertTrue(CaptureConfig.parse("$api/", supabase, jwt("anon")) is Result.Valid)
    }

    @Test
    fun `missing values are all reported`() {
        assertEquals(setOf(Problem.API_URL, Problem.SUPABASE_URL, Problem.SUPABASE_KEY), problems("", "", ""))
    }

    @Test
    fun `cleartext, credentials and paths are rejected`() {
        assertEquals(setOf(Problem.API_URL), problems(api = "http://api.example.invalid"))
        assertEquals(setOf(Problem.API_URL), problems(api = "https://user:pass@api.example.invalid"))
        assertEquals(setOf(Problem.SUPABASE_URL), problems(supabase = "$supabase/auth/v1"))
    }

    @Test
    fun `privileged keys are rejected`() {
        assertEquals(setOf(Problem.PRIVILEGED_KEY), problems(key = "sb_secret_x"))
        assertEquals(setOf(Problem.PRIVILEGED_KEY), problems(key = jwt("service_role")))
    }
}
