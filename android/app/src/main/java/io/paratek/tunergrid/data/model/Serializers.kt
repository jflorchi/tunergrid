package io.paratek.tunergrid.data.model

import kotlinx.serialization.KSerializer
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.jsonPrimitive
import java.time.Instant
import java.time.LocalDateTime
import java.time.OffsetDateTime
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter

/**
 * The API returns program `id` as either an Int or a String depending on the
 * source. Mirrors `EPGProgram.init(from:)` in the Swift app, which coerces both
 * to String.
 */
object FlexibleIdSerializer : KSerializer<String> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("FlexibleId", PrimitiveKind.STRING)

    override fun deserialize(decoder: Decoder): String {
        val element = (decoder as JsonDecoder).decodeJsonElement()
        return element.jsonPrimitive.content
    }

    override fun serialize(encoder: Encoder, value: String) {
        encoder.encodeString(value)
    }
}

/**
 * Parses ISO-8601 timestamps that may or may not carry fractional seconds and
 * may or may not carry an explicit offset. Mirrors the dual-formatter decode in
 * `DispatcharrClient.makeDecoder()`.
 */
object InstantIso8601Serializer : KSerializer<Instant> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("Iso8601Instant", PrimitiveKind.STRING)

    override fun deserialize(decoder: Decoder): Instant {
        val raw = (decoder as JsonDecoder).decodeJsonElement().jsonPrimitive.content
        return parse(raw)
    }

    override fun serialize(encoder: Encoder, value: Instant) {
        encoder.encodeString(DateTimeFormatter.ISO_INSTANT.format(value))
    }

    fun parse(raw: String): Instant {
        // Handles fractional seconds and offsets, including trailing "Z".
        runCatching { return OffsetDateTime.parse(raw).toInstant() }
        runCatching { return Instant.from(DateTimeFormatter.ISO_INSTANT.parse(raw)) }
        // Last resort: an offset-less local timestamp — assume UTC.
        return LocalDateTime.parse(raw, DateTimeFormatter.ISO_LOCAL_DATE_TIME)
            .toInstant(ZoneOffset.UTC)
    }
}
