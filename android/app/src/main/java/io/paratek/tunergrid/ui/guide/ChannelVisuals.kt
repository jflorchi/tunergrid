package io.paratek.tunergrid.ui.guide

import androidx.compose.ui.graphics.Color
import io.paratek.tunergrid.data.model.Channel

/** Channel number/label + monogram helpers, ported from `EPGGuideView` / `ChannelFormatting`. */
object ChannelVisuals {

    fun numberLabel(number: Double): String =
        if (number == Math.floor(number)) number.toInt().toString()
        else String.format("%.1f", number)

    /** Short label shown on the rail: channel number if present, else a name prefix. */
    fun railLabel(channel: Channel): String =
        channel.channelNumber?.let { numberLabel(it) } ?: channel.name.take(6)

    fun initials(name: String): String {
        val words = name.uppercase().split(" ").filter { it.isNotEmpty() }
        val letters = words.take(2).mapNotNull { it.firstOrNull() }.joinToString("")
        return if (letters.length >= 2) letters else name.take(3).uppercase()
    }

    /** Deterministic monogram background (djb2 hash → hue), matching the Swift version. */
    fun monogramColor(name: String): Color {
        var hash = 5381L
        for (ch in name) {
            hash = (hash shl 5) + hash + ch.code.toLong()
        }
        val hue = (Math.floorMod(hash, 360L)).toFloat()
        return Color.hsv(hue, 0.55f, 0.45f)
    }
}
