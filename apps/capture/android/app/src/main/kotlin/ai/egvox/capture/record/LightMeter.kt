package ai.egvox.capture.record

import ai.egvox.capture.core.model.LumaCount
import ai.egvox.capture.core.model.QualityCheck
import ai.egvox.capture.core.model.QualityResult
import ai.egvox.capture.core.model.QualityRules

/** Measures how dark and how bright the picture is, on the small copies of [ScreenFeed]. */
class LightMeter(private val rules: QualityRules, private val listener: SegmentListener) {
    fun measure(copy: PictureCopy) {
        val count = LumaCount.ofRgba(copy.rgba, copy.width, copy.height)
        rules.tooDark?.let { listener.checked(QualityResult(QualityCheck.TOO_DARK, count.tooDark(it), copy.timeUs)) }
        rules.tooBright?.let { listener.checked(QualityResult(QualityCheck.TOO_BRIGHT, count.tooBright(it), copy.timeUs)) }
    }
}
