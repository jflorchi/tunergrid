package io.paratek.tunergrid.data.remote

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.jsonArray

/**
 * Decodes a list response that may arrive as a flat array, a DRF
 * `{count, results}` envelope, or a `{data:[…]}` envelope — matching the
 * tolerance in the Apple app's `DispatcharrClient.getList` / `decodeEPGPrograms`.
 */
internal inline fun <reified T> Json.decodeListEnvelope(body: String): List<T> = try {
    val element: JsonElement = parseToJsonElement(body)
    val array: JsonArray = when {
        element is JsonArray -> element
        element is JsonObject && element["results"] is JsonArray -> element["results"]!!.jsonArray
        element is JsonObject && element["data"] is JsonArray -> element["data"]!!.jsonArray
        else -> throw IllegalStateException("Unexpected list envelope")
    }
    decodeFromJsonElement<List<T>>(array)
} catch (e: Exception) {
    throw DispatcharrException.DecodingFailure(e)
}
