package io.paratek.tunergrid.data.model

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** Mirrors `Channel` in the Apple app (`Shared/Core/Models/Channel.swift`). */
@Serializable
data class Channel(
    val id: Int,
    val name: String,
    @SerialName("channel_number") val channelNumber: Double? = null,
    val uuid: String,
    @SerialName("logo_id") val logoId: Int? = null,
    @SerialName("tvg_id") val tvgId: String? = null,
    @SerialName("epg_data_id") val epgDataId: Int? = null,
    @SerialName("is_adult") val isAdult: Boolean = false,
    val streams: List<Int> = emptyList(),
)
