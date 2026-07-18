package io.paratek.tunergrid.ui.guide

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import io.paratek.tunergrid.data.auth.AuthManager
import io.paratek.tunergrid.data.remote.DispatcharrClient
import io.paratek.tunergrid.data.remote.DispatcharrException
import io.paratek.tunergrid.domain.EpgSchedule
import io.paratek.tunergrid.domain.GuideSnapshot
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import java.time.Instant

/**
 * Loads and builds the guide. Port of the orchestration in `EPGGuideViewModel`:
 * fetches channels, EPG-source data, and the grid concurrently, falls back to
 * current-programs if the grid fails, and refreshes the token once on a 401.
 *
 * The disk snapshot cache (stale-while-revalidate) is deferred for the MVP.
 */
class GuideViewModel(
    private val client: DispatcharrClient,
    private val authManager: AuthManager,
) {
    var snapshot by mutableStateOf(GuideSnapshot.EMPTY)
        private set
    var isLoading by mutableStateOf(false)
        private set
    var errorMessage by mutableStateOf<String?>(null)
        private set

    private var generation = 0

    suspend fun load(windowStart: Instant, windowEnd: Instant) {
        val server = authManager.serverUrl ?: return
        val token = authManager.accessToken ?: return

        generation++
        val gen = generation
        isLoading = true
        errorMessage = null

        try {
            fetch(token, windowStart, windowEnd, gen)
        } catch (e: DispatcharrException.Unauthorized) {
            try {
                val fresh = authManager.refreshAccessToken(client)
                fetch(fresh, windowStart, windowEnd, gen)
            } catch (e2: Exception) {
                if (gen == generation) errorMessage = e2.message
            }
        } catch (e: Exception) {
            if (gen == generation) errorMessage = e.message
        } finally {
            if (gen == generation) isLoading = false
        }
    }

    private suspend fun fetch(token: String, windowStart: Instant, windowEnd: Instant, gen: Int) {
        val server = authManager.serverUrl ?: return
        coroutineScope {
            // runCatching keeps grid/epgData failures from cancelling the scope;
            // channels is awaited directly so a 401 there bubbles up to load().
            val epgDataDeferred = async {
                runCatching { client.fetchEpgData(server, token) }.getOrDefault(emptyList())
            }
            val gridDeferred = async {
                runCatching { client.fetchEpgGrid(windowStart, windowEnd, server, token) }
            }

            val channels = client.fetchChannels(server, token)
                .sortedWith(EpgSchedule.channelComparator)
            val epgDataById = epgDataDeferred.await().associateBy { it.id }

            val programs = gridDeferred.await().getOrElse {
                val uuids = channels.map { it.uuid }.filter { it.isNotEmpty() }
                if (uuids.isEmpty()) emptyList()
                else client.fetchCurrentPrograms(uuids, server, token)
            }

            if (gen != generation) return@coroutineScope
            snapshot = GuideSnapshot.build(channels, programs, epgDataById, windowStart, windowEnd)
        }
    }
}
