package ai.egvox.capture.upload

import ai.egvox.capture.CaptureApplication
import android.content.Context
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import java.util.concurrent.TimeUnit
import kotlin.time.Duration.Companion.minutes
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Keeps the app alive in the background while [Uploads] works. The system ends such work after ten minutes, so it asks
 * to come back shortly before; the upload then goes on from the last chunk. Its record holds no data about the person.
 */
class UploadWorker(context: Context, parameters: WorkerParameters) : CoroutineWorker(context, parameters) {
    override suspend fun doWork(): Result {
        val container = (applicationContext as? CaptureApplication)?.container ?: return Result.success()
        return if (withTimeoutOrNull(9.minutes) { container.finishUploads() } != null) Result.success() else Result.retry()
    }

    companion object {
        private const val NAME = "uploads"

        fun schedule(context: Context, overMobile: Boolean) {
            val network = if (overMobile) NetworkType.CONNECTED else NetworkType.UNMETERED
            val request = OneTimeWorkRequestBuilder<UploadWorker>()
                .setConstraints(Constraints.Builder().setRequiredNetworkType(network).build())
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 1, TimeUnit.MINUTES)
                .build()
            WorkManager.getInstance(context).enqueueUniqueWork(NAME, ExistingWorkPolicy.REPLACE, request)
        }

        fun cancel(context: Context) {
            WorkManager.getInstance(context).cancelUniqueWork(NAME)
        }
    }
}
