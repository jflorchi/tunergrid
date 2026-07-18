package io.paratek.tunergrid.ui

import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/** Time labels mirroring `EPGTimeFormatting` (pattern "h:mma"). */
object TimeFormatting {
    private val zone: ZoneId get() = ZoneId.systemDefault()
    private val hmma = DateTimeFormatter.ofPattern("h:mma", Locale.US)
    private val clock = DateTimeFormatter.ofPattern("h:mm a", Locale.US)

    /** e.g. "6:00PM" — used for the timeline header. */
    fun header(instant: Instant): String = hmma.format(instant.atZone(zone))

    /** e.g. "6:00pm - 6:30pm" — used on tiles and the detail pane. */
    fun range(start: Instant, end: Instant): String =
        "${hmma.format(start.atZone(zone)).lowercase()} - ${hmma.format(end.atZone(zone)).lowercase()}"

    /** e.g. "6:00 PM" — used for the top-bar clock. */
    fun clock(instant: Instant): String = clock.format(instant.atZone(zone))
}
