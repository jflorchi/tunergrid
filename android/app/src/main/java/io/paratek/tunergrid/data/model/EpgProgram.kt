package io.paratek.tunergrid.data.model

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import java.time.Instant

/**
 * A single EPG program. The API does not include a channel identifier — callers
 * match programs to channels by `tvgId` (see [io.paratek.tunergrid.domain.EpgSchedule]).
 * Mirrors `EPGProgram` in the Apple app.
 */
@Serializable
data class EpgProgram(
    @Serializable(with = FlexibleIdSerializer::class) val id: String,
    val title: String,
    @SerialName("sub_title") val subTitle: String? = null,
    val description: String? = null,
    @SerialName("start_time") @Serializable(with = InstantIso8601Serializer::class) val startTime: Instant,
    @SerialName("end_time") @Serializable(with = InstantIso8601Serializer::class) val endTime: Instant,
    @SerialName("tvg_id") val tvgId: String? = null,
)
