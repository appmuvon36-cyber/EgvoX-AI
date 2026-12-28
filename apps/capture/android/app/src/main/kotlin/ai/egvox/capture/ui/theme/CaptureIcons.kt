package ai.egvox.capture.ui.theme

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.addPathNodes
import androidx.compose.ui.unit.dp

/** Line icons on a 24 px grid with a 1.75 stroke, the same set as docs/capture/mockups. */
object CaptureIcons {
    val Home = line("home", "M4 11l8-7 8 7v8a1 1 0 0 1-1 1h-4v-6h-6v6H5a1 1 0 0 1-1-1z")
    val Tasks = line("tasks", "M8 6h13M8 12h13M8 18h13M3.5 6h.01M3.5 12h.01M3.5 18h.01")
    val Record = line("record", "M12 5a7 7 0 1 0 0 14a7 7 0 1 0 0-14z")
    val Production = line("production", "M12 3l9 5-9 5-9-5 9-5zM3 13l9 5 9-5")
    val Earnings = line("earnings", "M3 7h16a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2zM3 7l12-4v4M17 13.5h.01")
    val Account = line("account", "M12 4a4 4 0 1 0 0 8a4 4 0 1 0 0-8zM4 20c1-4 4-6 8-6s7 2 8 6")
    val Back = line("back", "M15 18L9 12l6-6", mirrored = true)
    val Forward = line("forward", "M9 6l6 6-6 6", mirrored = true)
    val Down = line("down", "M6 9l6 6 6-6")
    val Up = line("up", "M6 15l6-6 6 6")
    val Cross = line("cross", "M6 6l12 12M18 6L6 18")
    val Info = line("info", "M12 3a9 9 0 1 0 0 18a9 9 0 1 0 0-18zM12 11v5M12 8h.01")
    val Check = line("check", "M5 12l5 5 9-10")
    val Alert = line("alert", "M12 9v4M12 17h.01M10.3 3.9L2 18a2 2 0 0 0 1.7 3h16.6A2 2 0 0 0 22 18L13.7 3.9a2 2 0 0 0-3.4 0z")
    val Pending = line("pending", "M12 3a9 9 0 1 0 0 18a9 9 0 1 0 0-18zM12 7v5l3 2")
    val Phone = line("phone", "M8 3h8a1 1 0 0 1 1 1v16a1 1 0 0 1-1 1H8a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1zM11 18h2")

    val Battery = line("battery", "M4 8h13a1 1 0 0 1 1 1v6a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V9a1 1 0 0 1 1-1zM21 11v2")
    val Temperature = line("temperature", "M14 14.5V5a2 2 0 1 0-4 0v9.500a4 4 0 1 0 4 0z")
    val Storage = line("storage", "M12 3c4.400 0 8 1.300 8 3s-3.600 3-8 3-8-1.300-8-3 3.600-3 8-3zM4 6v12c0 1.700 3.600 3 8 3s8-1.300 8-3V6M4 12c0 1.700 3.600 3 8 3s8-1.300 8-3")
    val Play = line("play", "M7 5l12 7-12 7z")
    val Voice = line("voice", "M4 10v4h4l5 4V6L8 10H4zM16.5 9a4 4 0 0 1 0 6M19 6.5a8 8 0 0 1 0 11")
    val VoiceOff = line("voiceOff", "M4 10v4h4l5 4V6L8 10H4zM17 10l4 4M21 10l-4 4")
    val Pause = line("pause", "M8 5v14M16 5v14")

    private fun line(name: String, path: String, mirrored: Boolean = false): ImageVector =
        ImageVector.Builder(name, 24.dp, 24.dp, 24f, 24f, autoMirror = mirrored)
            .addPath(
                pathData = addPathNodes(path),
                stroke = SolidColor(Color.Black),
                strokeLineWidth = EgvoxTokens.Size.IconStroke.value,
                strokeLineCap = StrokeCap.Round,
                strokeLineJoin = StrokeJoin.Round,
            )
            .build()
}
