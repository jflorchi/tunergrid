package io.paratek.tunergrid

import io.paratek.tunergrid.data.model.InstantIso8601Serializer
import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.Instant

class InstantParsingTest {

    @Test
    fun parsesNonFractionalWithZulu() {
        assertEquals(
            Instant.parse("2026-07-10T18:00:00Z"),
            InstantIso8601Serializer.parse("2026-07-10T18:00:00Z"),
        )
    }

    @Test
    fun parsesFractionalWithOffset() {
        assertEquals(
            Instant.parse("2026-07-10T18:00:00.123Z"),
            InstantIso8601Serializer.parse("2026-07-10T18:00:00.123+00:00"),
        )
    }

    @Test
    fun parsesOffsetTimestamp() {
        assertEquals(
            Instant.parse("2026-07-10T18:00:00Z"),
            InstantIso8601Serializer.parse("2026-07-10T13:00:00-05:00"),
        )
    }

    @Test
    fun parsesOffsetlessAsUtc() {
        assertEquals(
            Instant.parse("2026-07-10T18:00:00Z"),
            InstantIso8601Serializer.parse("2026-07-10T18:00:00"),
        )
    }
}
