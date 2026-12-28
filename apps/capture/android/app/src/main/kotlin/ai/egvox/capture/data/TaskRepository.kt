package ai.egvox.capture.data

import ai.egvox.capture.core.task.BundleRefusedException
import ai.egvox.capture.core.task.LegalDocument
import ai.egvox.capture.core.task.LegalReference
import ai.egvox.capture.core.task.Reservation
import ai.egvox.capture.core.task.Task
import ai.egvox.capture.core.task.TaskApi
import ai.egvox.capture.core.task.TaskBundle
import ai.egvox.capture.core.task.TaskBundleVerifier
import ai.egvox.capture.core.task.TaskSummary
import java.time.Instant
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map
import kotlinx.serialization.KSerializer
import kotlinx.serialization.builtins.ListSerializer

/**
 * Tasks with an encrypted offline copy. The copy is for reading only: every decision is asked from the server, and a
 * stored bundle has to pass the whole signature check again each time it is used.
 */
class TaskRepository(
    private val api: TaskApi,
    private val documents: CachedDocumentDao,
    private val verifier: TaskBundleVerifier,
    private val now: () -> Instant = Instant::now,
) {
    val list: Flow<Saved<List<TaskSummary>>?> = documents.observe(LIST).map { it?.read(LIST_SERIALIZER) }

    fun task(id: String): Flow<Saved<Task>?> = documents.observe(taskName(id)).map { it?.read(Task.serializer()) }

    suspend fun refreshList() {
        val tasks = api.list()
        save(LIST, LIST_SERIALIZER, tasks)
        documents.deleteOthers(TASK, tasks.map { taskName(it.id) })
        documents.deleteOthers(BUNDLE, tasks.map { bundleName(it.id) })
    }

    suspend fun refreshTask(id: String): Task = api.detail(id).also { save(taskName(id), Task.serializer(), it) }

    suspend fun reserve(taskId: String, idempotencyKey: String) {
        api.reserve(taskId, idempotencyKey)
        refreshTask(taskId)
    }

    suspend fun release(taskId: String, reservation: Reservation) {
        api.release(reservation.id)
        documents.delete(bundleName(taskId))
        refreshTask(taskId)
    }

    suspend fun consent(task: Task, consentDocumentId: String, scenesDocumentId: String) {
        val updated = api.consent(task.id, task.bindingVersion, consentDocumentId, scenesDocumentId)
        save(taskName(task.id), Task.serializer(), updated)
    }

    suspend fun legalDocument(reference: LegalReference): LegalDocument? = api.legalDocument(reference)

    /** Only a bundle that passes every check is kept. */
    @Throws(BundleRefusedException::class)
    suspend fun bundle(reservation: Reservation, deviceId: String): TaskBundle {
        val name = bundleName(reservation.taskId)
        documents.get(name)?.let { stored ->
            try {
                return verifier.open(stored.json, reservation, deviceId, now())
            } catch (_: BundleRefusedException) {
                documents.delete(name)
            }
        }
        val json = api.bundle(reservation.taskId)
        return verifier.open(json, reservation, deviceId, now())
            .also { documents.save(CachedDocument(name, json, now().toEpochMilli())) }
    }

    private suspend fun <T> save(name: String, serializer: KSerializer<T>, value: T) =
        documents.save(name, serializer, value, now())

    private companion object {
        const val LIST = "tasks"
        val LIST_SERIALIZER = ListSerializer(TaskSummary.serializer())
        const val TASK = "task:"
        const val BUNDLE = "bundle:"
        fun taskName(id: String) = TASK + id
        fun bundleName(id: String) = BUNDLE + id
    }
}
