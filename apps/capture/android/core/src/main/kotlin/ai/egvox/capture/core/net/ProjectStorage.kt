package ai.egvox.capture.core.net

import okhttp3.HttpUrl

/** `project.supabase.co`, or the host next to it that the storage recommends for large files. No other address is contacted. */
internal fun HttpUrl.isStorageOf(project: HttpUrl): Boolean {
    val direct = project.host.replaceFirst(".", ".storage.")
    return scheme == project.scheme && port == project.port &&
        (host == project.host || host == direct && project.host.endsWith(".supabase.co"))
}
