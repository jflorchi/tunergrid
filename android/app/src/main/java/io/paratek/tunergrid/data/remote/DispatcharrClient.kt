package io.paratek.tunergrid.data.remote

import io.paratek.tunergrid.data.model.Channel
import io.paratek.tunergrid.data.model.EpgData
import io.paratek.tunergrid.data.model.EpgProgram
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.add
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import okhttp3.HttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import java.io.IOException
import java.time.Instant
import java.time.format.DateTimeFormatter

/**
 * Talks to a Dispatcharr server. A near-direct port of `DispatcharrClient` in
 * the Apple app (`Shared/Core/Networking/DispatcharrClient.swift`): same
 * endpoints, same DRF pagination / `{data:[…]}` envelope tolerance, same error
 * mapping.
 */
class DispatcharrClient(
    private val httpClient: OkHttpClient = OkHttpClient(),
) {
    private val json = Json {
        ignoreUnknownKeys = true
        isLenient = true
    }
    private val jsonMediaType = "application/json".toMediaType()

    data class Tokens(val access: String, val refresh: String?)

    // MARK: - Auth

    suspend fun authenticate(serverUrl: HttpUrl, username: String, password: String): Tokens {
        val body = buildJsonObject {
            put("username", username)
            put("password", password)
        }
        val response = post(resolve(serverUrl, "api/accounts/token/"), body, token = null)
        val obj = decodeObject(response)
        val access = obj["access"]?.jsonPrimitive?.content
            ?: throw DispatcharrException.DecodingFailure(IllegalStateException("Missing access token"))
        return Tokens(access, obj["refresh"]?.jsonPrimitive?.content)
    }

    suspend fun refreshAccessToken(serverUrl: HttpUrl, refreshToken: String): Tokens {
        val body = buildJsonObject { put("refresh", refreshToken) }
        val response = post(resolve(serverUrl, "api/accounts/token/refresh/"), body, token = null)
        val obj = decodeObject(response)
        val access = obj["access"]?.jsonPrimitive?.content
            ?: throw DispatcharrException.DecodingFailure(IllegalStateException("Missing access token"))
        return Tokens(access, obj["refresh"]?.jsonPrimitive?.content)
    }

    // MARK: - Channels & EPG

    suspend fun fetchChannels(serverUrl: HttpUrl, token: String): List<Channel> =
        decodeList(get(resolve(serverUrl, "api/channels/channels/"), token))

    suspend fun fetchEpgData(serverUrl: HttpUrl, token: String): List<EpgData> =
        decodeList(get(resolve(serverUrl, "api/epg/epgdata/"), token))

    /** POST /api/epg/current-programs/ — fallback when the grid endpoint fails. */
    suspend fun fetchCurrentPrograms(
        channelUuids: List<String>,
        serverUrl: HttpUrl,
        token: String,
    ): List<EpgProgram> {
        val body = buildJsonObject {
            putJsonArray("channel_uuids") {
                channelUuids.forEach { add(it) }
            }
        }
        return decodeList(post(resolve(serverUrl, "api/epg/current-programs/"), body, token))
    }

    /** GET /api/epg/grid/?start_time=…&end_time=… — the main program grid. */
    suspend fun fetchEpgGrid(
        startTime: Instant?,
        endTime: Instant?,
        serverUrl: HttpUrl,
        token: String,
    ): List<EpgProgram> {
        val url = resolve(serverUrl, "api/epg/grid/").newBuilder().apply {
            startTime?.let { addQueryParameter("start_time", iso8601(it)) }
            endTime?.let { addQueryParameter("end_time", iso8601(it)) }
        }.build()
        return decodeList(get(url, token))
    }

    // MARK: - Stream & logo URLs

    fun tsStreamUrl(channelUuid: String, serverUrl: HttpUrl): HttpUrl =
        serverUrl.newBuilder().addPathSegments("proxy/ts/stream/$channelUuid").build()

    fun logoUrl(logoId: Int, serverUrl: HttpUrl): HttpUrl =
        resolve(serverUrl, "api/channels/logos/$logoId/cache/")

    // MARK: - HTTP plumbing

    private fun resolve(base: HttpUrl, path: String): HttpUrl =
        base.newBuilder().addPathSegments(path).build()

    private suspend fun get(url: HttpUrl, token: String?): String {
        val request = Request.Builder().url(url).apply {
            if (!token.isNullOrEmpty()) header("Authorization", "Bearer $token")
        }.build()
        return call(request)
    }

    private suspend fun post(url: HttpUrl, body: JsonObject, token: String?): String {
        val request = Request.Builder()
            .url(url)
            .post(json.encodeToString(JsonObject.serializer(), body).toRequestBody(jsonMediaType))
            .apply { if (!token.isNullOrEmpty()) header("Authorization", "Bearer $token") }
            .build()
        return call(request)
    }

    private suspend fun call(request: Request): String = withContext(Dispatchers.IO) {
        val response: Response = try {
            httpClient.newCall(request).execute()
        } catch (e: IOException) {
            throw DispatcharrException.NetworkFailure(e)
        }
        response.use {
            val bodyText = it.body?.string().orEmpty()
            validate(it.code, bodyText)
            bodyText
        }
    }

    private fun validate(code: Int, body: String) {
        when {
            code in 200..299 -> return
            code == 401 -> throw DispatcharrException.Unauthorized(responseMessage(body))
            else -> throw DispatcharrException.ServerError(code)
        }
    }

    private fun responseMessage(body: String): String? {
        val obj = runCatching { json.parseToJsonElement(body) as? JsonObject }.getOrNull() ?: return null
        for (key in listOf("detail", "error", "message")) {
            val value = obj[key]?.jsonPrimitive?.content
            if (!value.isNullOrEmpty()) return value
        }
        (obj["non_field_errors"] as? JsonArray)?.let { arr ->
            val joined = arr.mapNotNull { it.jsonPrimitive.content }.joinToString("\n")
            if (joined.isNotEmpty()) return joined
        }
        return null
    }

    private fun decodeObject(body: String): JsonObject = try {
        json.parseToJsonElement(body) as JsonObject
    } catch (e: Exception) {
        throw DispatcharrException.DecodingFailure(e)
    }

    private inline fun <reified T> decodeList(body: String): List<T> =
        json.decodeListEnvelope(body)

    private fun iso8601(instant: Instant): String = DateTimeFormatter.ISO_INSTANT.format(instant)
}
