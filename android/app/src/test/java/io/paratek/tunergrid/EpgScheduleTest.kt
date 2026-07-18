package io.paratek.tunergrid

import io.paratek.tunergrid.data.model.EpgProgram
import io.paratek.tunergrid.domain.EpgSchedule
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant

class EpgScheduleTest {

    private val windowStart = Instant.parse("2026-07-10T18:00:00Z")
    private val windowEnd = Instant.parse("2026-07-10T20:00:00Z")

    private fun program(id: String, start: String, end: String, tvg: String? = "cnn.us") =
        EpgProgram(
            id = id,
            title = "P$id",
            subTitle = null,
            description = null,
            startTime = Instant.parse(start),
            endTime = Instant.parse(end),
            tvgId = tvg,
        )

    @Test
    fun fillsLeadingTrailingAndMiddleGaps() {
        val programs = listOf(
            program("1", "2026-07-10T18:30:00Z", "2026-07-10T19:00:00Z"),
            program("2", "2026-07-10T19:30:00Z", "2026-07-10T20:00:00Z"),
        )
        val slots = EpgSchedule.makeSlots(programs, windowStart, windowEnd)

        // leading gap, prog1, middle gap, prog2 -> 4 contiguous slots covering the window
        assertEquals(4, slots.size)
        assertTrue(slots.first().isGap)
        assertFalse(slots[1].isGap)
        assertTrue(slots[2].isGap)
        assertFalse(slots[3].isGap)
        assertEquals(windowStart, slots.first().start)
        assertEquals(windowEnd, slots.last().end)
        // contiguity
        for (i in 1 until slots.size) {
            assertEquals(slots[i - 1].end, slots[i].start)
        }
    }

    @Test
    fun clipsProgramsToWindow() {
        val programs = listOf(
            program("1", "2026-07-10T17:00:00Z", "2026-07-10T18:45:00Z"),
        )
        val slots = EpgSchedule.makeSlots(programs, windowStart, windowEnd)
        assertEquals(windowStart, slots.first().start)
        assertFalse(slots.first().isGap)
    }

    @Test
    fun windowStartSnapsToHalfHourBucket() {
        val snapped = EpgSchedule.windowStart(Instant.parse("2026-07-10T18:47:11Z"))
        assertEquals(Instant.parse("2026-07-10T18:30:00Z"), snapped)
    }
}
