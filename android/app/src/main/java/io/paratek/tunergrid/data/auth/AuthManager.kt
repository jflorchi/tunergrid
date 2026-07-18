package io.paratek.tunergrid.data.auth

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import io.paratek.tunergrid.data.remote.DispatcharrClient
import io.paratek.tunergrid.data.remote.DispatcharrException
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/**
 * Owns auth state and the token lifecycle. Port of `AuthManager`
 * (`Shared/Core/Networking/AuthManager.swift`): stores secrets via [TokenStore],
 * and on a 401 refreshes the access token, falling back to a full
 * re-authentication with the stored username/password.
 *
 * The proactive JWT-`exp` pre-refresh from the Apple app is intentionally
 * omitted for the MVP — the 401 → refresh path covers correctness.
 */
class AuthManager(private val tokenStore: TokenStore) {

    var isAuthenticated by mutableStateOf(false)
        private set

    var serverUrl by mutableStateOf<HttpUrl?>(null)
        private set

    init {
        val storedServer = tokenStore.serverUrl?.toHttpUrlOrNull()
        if (storedServer != null &&
            tokenStore.accessToken != null &&
            tokenStore.refreshToken != null
        ) {
            serverUrl = storedServer
            isAuthenticated = true
        }
    }

    val accessToken: String? get() = tokenStore.accessToken

    fun signIn(
        serverUrl: HttpUrl,
        accessToken: String,
        refreshToken: String,
        username: String? = null,
        password: String? = null,
    ) {
        tokenStore.accessToken = accessToken
        tokenStore.refreshToken = refreshToken
        if (username != null && password != null) {
            tokenStore.username = username
            tokenStore.password = password
        }
        tokenStore.serverUrl = serverUrl.toString()
        this.serverUrl = serverUrl
        isAuthenticated = true
    }

    fun signOut() {
        tokenStore.clear()
        serverUrl = null
        isAuthenticated = false
    }

    /** Returns a fresh access token, refreshing or re-authenticating as needed. */
    suspend fun refreshAccessToken(client: DispatcharrClient): String {
        val server = serverUrl ?: throw DispatcharrException.Unauthorized(null)
        val refresh = tokenStore.refreshToken ?: return reauthenticate(client, server)

        return try {
            val tokens = client.refreshAccessToken(server, refresh)
            tokenStore.accessToken = tokens.access
            tokens.refresh?.let { tokenStore.refreshToken = it }
            tokens.access
        } catch (e: DispatcharrException.Unauthorized) {
            reauthenticate(client, server)
        }
    }

    private suspend fun reauthenticate(client: DispatcharrClient, server: HttpUrl): String {
        val username = tokenStore.username
        val password = tokenStore.password
        if (username == null || password == null) {
            signOut()
            throw DispatcharrException.Unauthorized("Your session expired. Please sign in again.")
        }
        return try {
            val tokens = client.authenticate(server, username, password)
            signIn(server, tokens.access, tokens.refresh ?: "", username, password)
            tokens.access
        } catch (e: DispatcharrException.Unauthorized) {
            signOut()
            throw DispatcharrException.Unauthorized(
                "Your saved credentials are no longer valid. Please sign in again.",
            )
        }
    }
}
