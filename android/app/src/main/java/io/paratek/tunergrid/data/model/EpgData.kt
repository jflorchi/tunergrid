package io.paratek.tunergrid.data.model

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** EPG source metadata. Mirrors `EPGData` in the Apple app. */
@Serializable
data class EpgData(
    val id: Int,
    @SerialName("tvg_id") val tvgId: String? = null,
    val name: String? = null,
    @SerialName("icon_url") val iconUrl: String? = null,
)
