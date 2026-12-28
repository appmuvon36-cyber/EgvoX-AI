package ai.egvox.capture.core.device

import ai.egvox.capture.core.ApiFixture
import ai.egvox.capture.core.auth.AuthState
import ai.egvox.capture.core.auth.SignOutReason
import ai.egvox.capture.core.json
import ai.egvox.capture.core.net.ApiException
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

class DeviceRegistrarTest {
    @get:Rule val fixture = ApiFixture()

    private val input = DeviceInput(
        installId = "3f0c5a52-8a53-4d0b-9f0e-0d3b0f6f2a11",
        platform = "android",
        model = "Test Model",
        osVersion = "16",
        appVersion = "0.1.0",
        capabilities = DeviceCapabilities(listOf(VideoMode(1920, 1080, 30, "hevc")), imu = true, accelerators = emptyList()),
    )

    private fun device(id: String, revokedAt: String = "null") =
        """{"id":"$id","install_id":"${input.installId}","platform":"android","model":"Test Model","os_version":"16",
           "app_version":"0.1.0","integrity":{"status":"not_checked","checked_at":null},
           "registered_at":"2026-12-27T00:00:00.000Z","last_seen_at":"2026-12-27T00:00:00.000Z","revoked_at":$revokedAt}"""

    @Test
    fun `registration sends exactly the contract fields and runs once per session`() = runTest {
        fixture.sessions.restore()
        val registrar = DeviceRegistrar(DeviceApi(fixture.api)) { input }
        fixture.server.enqueue(json(200, device("d1")))

        registrar.register()
        registrar.register()

        assertEquals(DeviceState.Registered("d1"), registrar.state.value)
        assertEquals(1, fixture.server.requestCount)
        assertEquals(
            """{"install_id":"${input.installId}","platform":"android","model":"Test Model","os_version":"16",""" +
                """"app_version":"0.1.0","capabilities":{"video_modes":[{"width":1920,"height":1080,"fps":30,""" +
                """"codec":"hevc"}],"imu":true,"accelerators":[]}}""",
            fixture.server.takeRequest().body?.utf8(),
        )
    }

    @Test
    fun `failure keeps the sign-in and can be retried`() = runTest {
        fixture.sessions.restore()
        val registrar = DeviceRegistrar(DeviceApi(fixture.api)) { input }
        fixture.server.enqueue(json(503, "{}"))
        registrar.register()
        assertTrue(registrar.state.value is DeviceState.Failed)
        assertTrue(fixture.sessions.state.value is AuthState.SignedIn)

        fixture.server.enqueue(json(200, device("d1")))
        registrar.register()
        assertEquals(DeviceState.Registered("d1"), registrar.state.value)
    }

    @Test
    fun `a revoked installation is signed out`() = runTest {
        fixture.sessions.restore()
        val registrar = DeviceRegistrar(DeviceApi(fixture.api)) { input }
        fixture.server.enqueue(json(409, """{"error":{"code":"device_revoked","message":"Revoked"},"request_id":"r"}"""))
        fixture.server.enqueue(json(204, ""))

        registrar.register()

        assertTrue((registrar.state.value as DeviceState.Failed).error is ApiException.DeviceRevoked)
        assertEquals(AuthState.SignedOut(SignOutReason.DEVICE_REVOKED), fixture.sessions.state.value)
    }

    @Test
    fun `listing follows cursors, hides revoked devices and revoking accepts an empty reply`() = runTest {
        fixture.sessions.restore()
        fixture.deviceId = "d1"
        val api = DeviceApi(fixture.api)
        val revokedAt = "\"2026-12-27T00:00:00.000Z\""
        fixture.server.enqueue(json(200, """{"items":[${device("d1")},${device("d2", revokedAt)}],"next_cursor":"n1"}"""))
        fixture.server.enqueue(json(200, """{"items":[${device("d3")}],"next_cursor":null}"""))
        fixture.server.enqueue(json(204, ""))

        assertEquals(listOf("d1", "d3"), api.listActive().map { it.id })
        api.revoke("d3")

        val first = fixture.server.takeRequest()
        assertEquals("d1", first.headers["X-Egvox-Device-Id"])
        assertNull(first.url.queryParameter("cursor"))
        assertEquals("n1", fixture.server.takeRequest().url.queryParameter("cursor"))
        assertEquals("DELETE /api/v1/capture/devices/d3", fixture.server.takeRequest().let { "${it.method} ${it.target}" })
    }

    @Test
    fun `a phone is recognised, not listed, or the server says nothing about it`() = runTest {
        fixture.sessions.restore()
        fun phone(value: String) = device("d1").trim().dropLast(1) + ""","phone_model":$value}"""
        val model = """{"id":"m1","platform":"android","brand":"Samsung","name":"Galaxy S25","recommendation":"recommended",
            "camera_note":{"en":"Note","id":"Catatan"},"verification":"team_tested"}"""
        for (body in listOf(device("d1"), phone("null"), phone(model))) fixture.server.enqueue(json(200, body))
        fixture.server.enqueue(json(200, """{"items":[$model,${model.replace("Galaxy S25", "Samsung A1").replace("team_tested", "x")}]}"""))
        val api = DeviceApi(fixture.api)

        assertEquals(PhoneMatch.NotSent, api.register(input).phone)
        val unlisted = api.register(input)
        assertEquals(PhoneMatch.NotListed, unlisted.phone)
        assertEquals("Test Model", unlisted.name)
        assertEquals("Samsung Galaxy S25", api.register(input).name)
        val (tested, other) = api.recommendedPhones()
        assertTrue(tested.recommended && tested.teamTested && !other.teamTested)
        assertEquals("Samsung A1", other.fullName)
    }
}
