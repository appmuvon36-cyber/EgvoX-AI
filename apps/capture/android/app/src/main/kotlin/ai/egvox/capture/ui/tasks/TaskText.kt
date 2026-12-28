package ai.egvox.capture.ui.tasks

import ai.egvox.capture.R
import ai.egvox.capture.AppLanguage
import ai.egvox.capture.core.task.Category
import ai.egvox.capture.core.task.Reward
import ai.egvox.capture.ui.formatMinutes
import ai.egvox.capture.ui.formatVolume
import androidx.annotation.StringRes
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.produceState
import androidx.compose.ui.res.stringResource
import java.time.Instant
import kotlinx.coroutines.delay

fun Category.label(): String = if (AppLanguage.current() == AppLanguage.INDONESIAN) labelId else labelEn

@Composable
fun durationText(minMs: Long, maxMs: Long): String =
    if (minMs == maxMs) {
        stringResource(R.string.task_duration_exact, formatMinutes(maxMs))
    } else {
        stringResource(R.string.task_duration_range, formatMinutes(minMs), formatMinutes(maxMs))
    }

/** A mounting this version does not know is described by the task's own instructions. */
@StringRes
fun mountingLabel(mounting: String): Int = when (mounting) {
    "head" -> R.string.task_equipment_headstrap
    "chest" -> R.string.task_mount_chest
    "glasses" -> R.string.task_mount_glasses
    "handheld" -> R.string.task_mount_handheld
    else -> R.string.task_mount_other
}

@Composable
fun mountingText(mounting: List<String>): String =
    mounting.map { mountingLabel(it) }.distinct().map { stringResource(it) }.joinToString(", ")

/** The agreed basis and volume as they stand in the Work Order. No price per unit is worked out here. */
@Composable
fun rewardBasis(reward: Reward): String =
    stringResource(R.string.task_reward_basis, priceBasisText(reward.priceBasis) ?: reward.priceBasis, formatVolume(reward.volumeMilli))

/** The name of a price basis, or null when this app does not know it. */
@Composable
fun priceBasisText(priceBasis: String): String? {
    val basis = when (priceBasis) {
        "fixed" -> R.string.reward_basis_fixed
        "hourly" -> R.string.reward_basis_hourly
        "accepted_video_hour" -> R.string.reward_basis_accepted_video_hour
        "session" -> R.string.reward_basis_session
        "task" -> R.string.reward_basis_task
        "frame" -> R.string.reward_basis_frame
        "clip" -> R.string.reward_basis_clip
        "annotation_unit" -> R.string.reward_basis_annotation_unit
        "qa_unit" -> R.string.reward_basis_qa_unit
        "project" -> R.string.reward_basis_project
        "milestone" -> R.string.reward_basis_milestone
        else -> null
    }
    return basis?.let { stringResource(it) }
}

/** The phone's clock, once per second while the screen is visible. */
@Composable
fun rememberNow(): State<Instant> = produceState(Instant.now()) {
    while (true) {
        value = Instant.now()
        delay(1_000 - System.currentTimeMillis() % 1_000)
    }
}

/** Asks the server once when a reservation's time is up. The app never decides by itself what became of it. */
@Composable
fun RefreshOnExpiry(reservationId: String?, expired: Boolean, refresh: () -> Unit) {
    LaunchedEffect(reservationId, expired) { if (expired) refresh() }
}
