package ai.egvox.capture

import ai.egvox.capture.core.task.BundleFixture
import ai.egvox.capture.core.task.BundleFixture.plus
import ai.egvox.capture.core.task.BundleFixture.stamp
import java.time.Instant
import kotlinx.serialization.json.JsonPrimitive

/** One task with the behaviour that the C3 contract describes. Exists only in tests. */
class FakeTasks(backend: FakeBackend) {
    var reasons = emptyList<String>()
    var legalPublished = true
    var accepted = false
    var maxVideoBytes = 1_900_000_000L
    private var reservation: String? = null

    /** As the server sends it, or null. */
    var acceptUntil: Instant? = null

    fun reserve(state: String = "HELD") {
        reservation = """{"id":"${BundleFixture.reservation.id}","task_id":"$ID","work_order_id":"${BundleFixture.reservation.workOrderId}",
            "device_id":"${BundleFixture.DEVICE}","state":"$state","expires_at":"${stamp(Instant.now().plusSeconds(6_730))}",
            "recording_accept_until":${acceptUntil?.let { "\"${stamp(it)}\"" }}}"""
    }

    init {
        backend.replies["POST /api/v1/capture/devices"] = 200 to backend.device(BundleFixture.DEVICE)
        backend.replies["GET /api/v1/capture/devices"] =
            200 to """{"items":[${backend.device(BundleFixture.DEVICE)},${backend.device("d2")}],"next_cursor":null}"""
        val base = "/api/v1/capture/tasks"
        backend.dynamic["GET $base"] = {
            val held = reservation?.takeIf { "HELD" in it }
            200 to """{"items":[{${summary()},"reservation":$held}],"next_cursor":null}"""
        }
        backend.dynamic["GET $base/$ID"] = { 200 to detail() }
        backend.dynamic["POST $base/$ID/reservations"] = { reserve(); 201 to reservation!! }
        backend.dynamic["POST /api/v1/capture/reservations/${BundleFixture.reservation.id}/release"] = {
            val released = reservation!!.replace("HELD", "RELEASED_BY_USER")
            reservation = null
            200 to released
        }
        backend.dynamic["POST $base/$ID/consent"] = { accepted = true; 200 to detail() }
        backend.dynamic["GET $base/$ID/bundle"] = { 200 to BundleFixture.bundle(from = Instant.now(), changeBundle = { it + ("max_video_bytes" to JsonPrimitive(maxVideoBytes)) }) }
        for ((kind, id) in listOf("capture_consent" to "doc-consent", "capture_prohibited_scenes" to "doc-scenes")) {
            backend.replies["GET /api/v1/global/legal/$kind"] =
                200 to """{"id":"$id","title":"Test document $kind","body":"Synthetic text for tests only."}"""
        }
    }

    private fun summary() = """"id":"$ID","title":"$TITLE","category":{"slug":"test","label_en":"Test","label_id":"Uji"},
        "work_order_id":"${BundleFixture.reservation.workOrderId}","mounting":["head"],"min_duration_ms":480000,
        "max_duration_ms":720000,"allowed_countries":["ID"],"window_start":"2026-12-01T00:00:00.000Z",
        "window_end":"${stamp(Instant.now().plusSeconds(86_400))}","slots_remaining":3,
        "reward":{"price_basis":"clip","currency":"IDR","gross_minor":15000000,"volume_milli":3000,"terms_version":1}"""

    private fun document(id: String, kind: String) = if (!legalPublished) "null" else
        """{"id":"$id","kind":"$kind","country_code":"ID","locale":"en","version":"1","title":"Test document $kind"}"""

    private fun detail() = """{${summary()},"purpose":{"en":"Test purpose","id":"Tujuan uji"},
        "steps":[{"en":"First step","id":"Langkah pertama"},{"en":"Second step","id":"Langkah kedua"}],
        "required_objects":[{"key":"target_component","label":{"en":"Test object","id":"Objek uji"}}],
        "sop":{"version_id":"v","version":2,"title":"Test procedure","body":"Synthetic procedure for tests only.","sha256":"s"},
        "consent":{"accepted":$accepted,"consent_document":${document("doc-consent", "capture_consent")},
          "prohibited_scenes_document":${document("doc-scenes", "capture_prohibited_scenes")},
          "minimum_age":${if (legalPublished) 21 else null}},
        "audio":"off","acceptance_criteria":[{"en":"Test criterion","id":"Kriteria uji"}],"binding_version":3,
        "profile_version_id":"p","reservation":$reservation,
        "ineligible_reasons":[${reasons.joinToString(",") { "\"$it\"" }}]}"""

    companion object {
        const val TITLE = "Synthetic test task"
        val ID = BundleFixture.reservation.taskId
    }
}
