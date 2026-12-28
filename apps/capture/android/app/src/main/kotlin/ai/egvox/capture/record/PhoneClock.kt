package ai.egvox.capture.record

import ai.egvox.capture.core.record.Clock
import android.content.Context
import android.os.SystemClock
import android.provider.Settings
import java.time.Instant

class PhoneClock(private val context: Context) : Clock {
    override fun elapsedUs(): Long = SystemClock.elapsedRealtimeNanos() / 1_000
    override fun bootCount(): Int = Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, 0)
    override fun now(): Instant = Instant.now()
}
