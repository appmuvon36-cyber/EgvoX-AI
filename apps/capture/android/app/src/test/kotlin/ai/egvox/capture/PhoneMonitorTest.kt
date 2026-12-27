package ai.egvox.capture

import ai.egvox.capture.core.task.ThermalState
import ai.egvox.capture.device.PhoneMonitor
import org.junit.Assert.assertEquals
import org.junit.Test

class PhoneMonitorTest {
    @Test
    fun `seven Android heat levels map to the four of the contract`() {
        val levels = (0..6).map(PhoneMonitor::thermalState)
        assertEquals(
            listOf(ThermalState.NOMINAL, ThermalState.FAIR, ThermalState.FAIR, ThermalState.SERIOUS) +
                List(3) { ThermalState.CRITICAL },
            levels,
        )
        assertEquals(null, PhoneMonitor.thermalState(99))
    }
}
