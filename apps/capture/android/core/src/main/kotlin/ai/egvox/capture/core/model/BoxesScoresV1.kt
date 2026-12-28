package ai.egvox.capture.core.model

/** Output format `boxes_scores_v1` of MODEL_BUNDLE.md §5: N boxes of the model input, and N rows with one score per class. */
object BoxesScoresV1 {
    const val NAME = "boxes_scores_v1"

    /** The best class of each box. [width] and [height] are those of the upright frame that was sampled. */
    fun decode(boxes: FloatArray, scores: FloatArray, model: DetectionModel, width: Int, height: Int): List<DetectedObject> {
        val count = boxes.size / 4
        if (count == 0) return emptyList()
        require(boxes.size % 4 == 0 && scores.size % count == 0) { "The model output has another shape" }
        val columns = scores.size / count
        val known = model.classes.filter { it.index < columns }
        val picture = picture(model.input, width, height)
        return (0 until count).mapNotNull { n ->
            val best = known.maxByOrNull { scores[n * columns + it.index] } ?: return@mapNotNull null
            val (left, top, right, bottom) = List(4) { boxes[n * 4 + it] }
            DetectedObject(
                best.key, scores[n * columns + best.index],
                Box(
                    along(left, picture.left, picture.right), along(top, picture.top, picture.bottom),
                    along(right, picture.left, picture.right), along(bottom, picture.top, picture.bottom),
                ),
            )
        }
    }

    /** The part of the model input that shows the frame; the rest is padding. */
    private fun picture(input: DetectionModel.Input, width: Int, height: Int): Box {
        if (input.resize == DetectionModel.Resize.STRETCH) return Box(0f, 0f, 1f, 1f)
        val scale = minOf(input.width.toFloat() / width, input.height.toFloat() / height)
        val x = (1 - width * scale / input.width) / 2
        val y = (1 - height * scale / input.height) / 2
        return Box(x, y, 1 - x, 1 - y)
    }

    private fun along(value: Float, from: Float, to: Float) = ((value - from) / (to - from)).coerceIn(0f, 1f)
}
