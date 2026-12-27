package ai.egvox.capture.core.net

import kotlinx.serialization.json.Json
import okhttp3.MediaType.Companion.toMediaType

/** Unknown response fields are ignored so that additive server changes do not break released apps. */
val wireJson: Json = Json { ignoreUnknownKeys = true }

internal val JSON_MEDIA_TYPE = "application/json".toMediaType()
