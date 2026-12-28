package ai.egvox.capture.data

import ai.egvox.capture.core.qa.Milestone
import ai.egvox.capture.core.qa.QaApi
import ai.egvox.capture.core.qa.ReasonCode
import ai.egvox.capture.core.qa.RecordingDetail
import ai.egvox.capture.core.upload.RecordingApi
import ai.egvox.capture.core.upload.ServerRecording
import java.time.Instant
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map
import kotlinx.serialization.builtins.ListSerializer

/** What one submission to QA holds, and where it may go. All recordings of a Work Order go [together] when it pays milestones. */
data class Batch(val milestones: List<Milestone>, val recordings: List<Item>, val together: Boolean) {
    data class Item(val mediaFileId: String, val taskTitle: String?, val recordedAt: Instant, val durationMs: Long?)
}

/** Recordings on the server with an encrypted offline copy for reading. Commands go straight to the server and never wait here. */
class RecordingRepository(
    private val api: RecordingApi,
    private val qa: QaApi,
    private val documents: CachedDocumentDao,
    private val now: () -> Instant = Instant::now,
) {
    val list: Flow<List<ServerRecording>?> = documents.observe(LIST).map { it?.read(LIST_SERIALIZER)?.value }

    /** Null until the server has named them once. */
    val reasons: Flow<Map<String, ReasonCode>?> =
        documents.observe(REASONS).map { saved -> saved?.read(REASONS_SERIALIZER)?.value?.associateBy { it.code } }

    fun recording(id: String): Flow<RecordingDetail?> =
        documents.observe(RECORDING + id).map { it?.read(RecordingDetail.serializer())?.value }

    suspend fun refreshList(): List<ServerRecording> {
        val recordings = api.list()
        documents.save(LIST, LIST_SERIALIZER, recordings, now())
        documents.deleteOthers(RECORDING, recordings.map { RECORDING + it.id })
        return recordings
    }

    suspend fun refresh(id: String): RecordingDetail {
        val detail = qa.recording(id)
        documents.save(RECORDING + id, RecordingDetail.serializer(), detail, now())
        if (detail.reasonCodes.isNotEmpty() || detail.qa.decision?.reasonCodes?.isNotEmpty() == true) {
            documents.save(REASONS, REASONS_SERIALIZER, qa.reasonCodes(), now())
        }
        return detail
    }

    /**
     * One recording has one entry in the ledger, so it goes alone unless the Work Order pays milestones. It comes first. Files of
     * the Marketplace are left out, because this app did not record them.
     */
    suspend fun batch(detail: RecordingDetail): Batch {
        val work = qa.workOrder(detail.workOrderId)
        val recorded = refreshList().mapNotNull { recording -> recording.mediaFileId?.let { it to recording } }.toMap()
        val items = work.eligibleFiles.mapNotNull { file ->
            recorded[file.mediaFileId]?.let { Batch.Item(file.mediaFileId, it.taskTitle, Instant.parse(it.createdAt), file.durationMs) }
        }
        val (own, others) = items.partition { it.mediaFileId == detail.mediaFileId }
        val recordings = if (work.paysMilestones) (own + others).take(QaApi.MAX_FILES) else own
        return Batch(work.openMilestones, recordings, work.paysMilestones)
    }

    suspend fun submit(detail: RecordingDetail, milestoneId: String, mediaFileIds: List<String>, key: String) =
        qa.submit(detail.workOrderId, milestoneId, mediaFileIds, key)

    suspend fun withdraw(review: RecordingDetail.Review) = qa.withdraw(review.id)

    suspend fun dispute(review: RecordingDetail.Review, category: String, claim: String, key: String) =
        qa.dispute(review, category, claim, key)

    private companion object {
        const val LIST = "recordings"
        const val REASONS = "reason-codes"
        const val RECORDING = "recording:"
        val LIST_SERIALIZER = ListSerializer(ServerRecording.serializer())
        val REASONS_SERIALIZER = ListSerializer(ReasonCode.serializer())
    }
}
