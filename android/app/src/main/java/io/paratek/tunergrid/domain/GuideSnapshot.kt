package io.paratek.tunergrid.domain

import io.paratek.tunergrid.data.model.Channel
import io.paratek.tunergrid.data.model.EpgData
import io.paratek.tunergrid.data.model.EpgProgram
import java.time.Instant

/** One channel row: the channel plus its contiguous slots for the window. */
data class ChannelGuideRow(
    val channel: Channel,
    val slots: List<ProgramSlot>,
) {
    val id: Int get() = channel.id
}

/** The built guide for a time window. Port of `GuideSnapshot` in the Apple app. */
data class GuideSnapshot(
    val channels: List<Channel>,
    val rows: List<ChannelGuideRow>,
    val rowsById: Map<Int, ChannelGuideRow>,
) {
    companion object {
        val EMPTY = GuideSnapshot(emptyList(), emptyList(), emptyMap())

        /**
         * Groups programs by normalized tvg_id, associates each channel to its
         * programs via [EpgSchedule.epgKeys], and builds contiguous slots.
         * Mirrors `EPGGuideViewModel.snapshot(...)`.
         */
        fun build(
            channels: List<Channel>,
            programs: List<EpgProgram>,
            epgDataById: Map<Int, EpgData>,
            windowStart: Instant,
            windowEnd: Instant,
        ): GuideSnapshot {
            val byTvgId: Map<String, List<EpgProgram>> = programs
                .filter { !it.tvgId.isNullOrBlank() && EpgSchedule.normalizedKey(it.tvgId!!).isNotEmpty() }
                .groupBy { EpgSchedule.normalizedKey(it.tvgId!!) }

            val rows = channels.map { channel ->
                val epgData = channel.epgDataId?.let { epgDataById[it] }
                val programsForChannel = EpgSchedule.epgKeys(channel, epgData)
                    .flatMap { byTvgId[it] ?: emptyList() }
                    .sortedBy { it.startTime }
                ChannelGuideRow(
                    channel = channel,
                    slots = EpgSchedule.makeSlots(programsForChannel, windowStart, windowEnd),
                )
            }

            return GuideSnapshot(
                channels = channels,
                rows = rows,
                rowsById = rows.associateBy { it.id },
            )
        }
    }
}
