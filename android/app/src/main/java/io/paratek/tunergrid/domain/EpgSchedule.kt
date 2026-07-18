package io.paratek.tunergrid.domain

import io.paratek.tunergrid.data.model.Channel
import io.paratek.tunergrid.data.model.EpgData
import io.paratek.tunergrid.data.model.EpgProgram
import java.time.Instant

/** A contiguous cell in a channel row — either a program or a "No info" gap. */
data class ProgramSlot(
    val title: String,
    val description: String?,
    val start: Instant,
    val end: Instant,
    val isGap: Boolean,
) {
    /** Stable within a row; used as a focus/identity key. */
    val id: Long get() = start.toEpochMilli()

    val midpoint: Instant
        get() = start.plusMillis((end.toEpochMilli() - start.toEpochMilli()) / 2)

    val durationMinutes: Long
        get() = (end.toEpochMilli() - start.toEpochMilli()) / 60_000
}

/**
 * Time-grid math, ported from `EPGSchedule.swift`. The window is a fixed number
 * of half-hour slots starting at the current 30-minute bucket; [makeSlots] fills
 * the gaps between/around programs so every row is contiguous.
 */
object EpgSchedule {
    const val TOTAL_SLOTS = 14
    const val SLOT_MINUTES = 30L
    private const val BUCKET_SECONDS = SLOT_MINUTES * 60

    fun windowStart(now: Instant): Instant {
        val snapped = Math.floorDiv(now.epochSecond, BUCKET_SECONDS) * BUCKET_SECONDS
        return Instant.ofEpochSecond(snapped)
    }

    fun windowEnd(windowStart: Instant): Instant =
        windowStart.plusSeconds(TOTAL_SLOTS * BUCKET_SECONDS)

    fun makeSlots(programs: List<EpgProgram>, windowStart: Instant, windowEnd: Instant): List<ProgramSlot> {
        val result = mutableListOf<ProgramSlot>()
        var cursor = windowStart
        val sorted = programs
            .filter { it.endTime > windowStart && it.startTime < windowEnd }
            .sortedBy { it.startTime }

        for (program in sorted) {
            val start = maxOf(program.startTime, cursor, windowStart)
            val end = minOf(program.endTime, windowEnd)
            if (start >= end) continue

            if (start > cursor) {
                result += ProgramSlot("No info", null, cursor, start, isGap = true)
            }
            result += ProgramSlot(
                title = program.title,
                description = programDescription(program),
                start = start,
                end = end,
                isGap = false,
            )
            cursor = maxOf(cursor, end)
        }

        if (cursor < windowEnd) {
            result += ProgramSlot("No info", null, cursor, windowEnd, isGap = true)
        }
        return result
    }

    fun normalizedKey(value: String): String = value.trim().lowercase()

    /** Keys a channel can be matched to programs by: its tvg_id, its EPG-source tvg_id, then its uuid. */
    fun epgKeys(channel: Channel, epgData: EpgData? = null): List<String> {
        val keys = mutableListOf<String>()
        channel.tvgId?.let { normalizedKey(it).takeIf(String::isNotEmpty)?.let(keys::add) }
        epgData?.tvgId?.let { normalizedKey(it).takeIf(String::isNotEmpty)?.let(keys::add) }
        normalizedKey(channel.uuid).takeIf(String::isNotEmpty)?.let(keys::add)
        return keys.distinct()
    }

    private fun programDescription(program: EpgProgram): String? =
        listOfNotNull(program.description, program.subTitle)
            .map { it.trim() }
            .firstOrNull { it.isNotEmpty() }

    /** Channel ordering: by channel number (nulls last), then localized-ish name. */
    val channelComparator: Comparator<Channel> = Comparator { lhs, rhs ->
        val l = lhs.channelNumber
        val r = rhs.channelNumber
        when {
            l != null && r != null && l != r -> l.compareTo(r)
            l != null && r == null -> -1
            l == null && r != null -> 1
            else -> lhs.name.compareTo(rhs.name, ignoreCase = true)
        }
    }
}
