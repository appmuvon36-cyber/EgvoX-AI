package ai.egvox.capture.record

import ai.egvox.capture.core.record.SidecarLine
import ai.egvox.capture.core.record.SidecarLine.MotionSensor
import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Handler
import kotlinx.serialization.json.JsonArray

/**
 * Acceleration and rotation at 100 Hz, in the phone's portrait axes. [emit] and [turned] run on [handler]; [turned] gets
 * every sample of the gyroscope at once, as it goes into the sidecar.
 */
class MotionRecorder(
    context: Context,
    private val handler: Handler,
    private val turned: (timeUs: Long, x: Long, y: Long, z: Long) -> Unit,
    private val emit: (SidecarLine.Imu) -> Unit,
) : SensorEventListener {
    private val sensors = context.getSystemService(SensorManager::class.java)
    /** Time of the first sample in each batch. */
    private val began = mutableMapOf<MotionSensor, Long>()
    private val batches = MotionSensor.entries.associateWith { mutableListOf<JsonArray>() }

    /** Zero of the recording clock. Samples from before it are not kept. */
    private var zeroUs = Long.MAX_VALUE

    fun start(zeroUs: Long) {
        this.zeroUs = zeroUs
        for (type in listOf(Sensor.TYPE_ACCELEROMETER, Sensor.TYPE_GYROSCOPE)) {
            sensors.getDefaultSensor(type)?.let { sensors.registerListener(this, it, SAMPLE_US, handler) }
        }
    }

    fun stop() {
        sensors.unregisterListener(this)
        batches.keys.forEach(::flush)
    }

    override fun onSensorChanged(event: SensorEvent) {
        val sensor = if (event.sensor.type == Sensor.TYPE_GYROSCOPE) MotionSensor.GYROSCOPE else MotionSensor.ACCELEROMETER
        val timeUs = event.timestamp / 1_000 - zeroUs
        if (timeUs < 0) return
        val (x, y, z) = event.values.map { Math.round(it * MICRO) }
        if (sensor == MotionSensor.GYROSCOPE) turned(timeUs, x, y, z)
        val batch = batches.getValue(sensor)
        if (batch.isEmpty()) began[sensor] = timeUs
        batch += SidecarLine.sample(timeUs, x, y, z)
        // Also by time: a slow sensor would otherwise lose many seconds when the app is killed.
        if (batch.size == BATCH || timeUs - began.getValue(sensor) >= BATCH_US) flush(sensor)
    }

    private fun flush(sensor: MotionSensor) {
        val batch = batches.getValue(sensor)
        if (batch.isNotEmpty()) emit(SidecarLine.Imu(sensor, batch.toList()))
        batch.clear()
    }

    override fun onAccuracyChanged(sensor: Sensor, accuracy: Int) = Unit

    private companion object {
        const val SAMPLE_US = 10_000
        const val MICRO = 1_000_000.0
        const val BATCH = 200
        const val BATCH_US = 2_000_000
    }
}
