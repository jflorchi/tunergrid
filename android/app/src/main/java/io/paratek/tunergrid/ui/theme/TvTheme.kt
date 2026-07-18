package io.paratek.tunergrid.ui.theme

import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.darkColorScheme

/** Design tokens ported from `Apps/TVApp/Common/TVStyle.swift`. */
object Tv {
    val Bg = Color(0xFF0D1218)
    val Panel = Color(0xFF1A2330)
    val Panel2 = Color(0xFF20293A)
    val Line2 = Color(0xFF1F2A3C)
    val Ink = Color(0xFFE8EEF7)
    val Ink2 = Color(0xFFAEB8C9)
    val Ink3 = Color(0xFF6B7790)
    val Accent = Color(0xFF2DD4BF)
    val Danger = Color(0xFFFF7373)

    // A 1080p Android TV renders at density 320 (2.0x) → a 960x540dp layout canvas,
    // exactly half of tvOS's 1920x1080pt. Vertical sizes are tuned so the guide shows
    // ~4.7 rows like the tvOS app; the top detail pane is capped (DetailPaneHeight)
    // instead of growing with content, which is what previously crowded out rows.
    val RowHeight: Dp = 54.dp
    /** Vertical gap between guide rows (kept identical in the rail + grid to stay aligned). */
    val RowGap: Dp = 2.dp
    val RailWidth: Dp = 90.dp
    val SlotWidth: Dp = 200.dp
    val TimeHeaderHeight: Dp = 36.dp
    /** Fixed height of the focused-program info pane above the grid. */
    val DetailPaneHeight: Dp = 149.dp
    val TopBarHeight: Dp = 88.dp
    const val TOTAL_SLOTS = io.paratek.tunergrid.domain.EpgSchedule.TOTAL_SLOTS

    /** Dp per minute for laying program tiles on the horizontal time axis. */
    val DpPerMinute: Float = SlotWidth.value / 30f
}

@Composable
fun TunerGridTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = darkColorScheme(
            primary = Tv.Accent,
            background = Tv.Bg,
            surface = Tv.Panel,
            onBackground = Tv.Ink,
            onSurface = Tv.Ink,
        ),
        content = content,
    )
}
