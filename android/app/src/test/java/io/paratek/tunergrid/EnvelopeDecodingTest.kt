package io.paratek.tunergrid

import io.paratek.tunergrid.data.model.Channel
import io.paratek.tunergrid.data.model.EpgProgram
import io.paratek.tunergrid.data.remote.decodeListEnvelope
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Test

class EnvelopeDecodingTest {

    private val json = Json { ignoreUnknownKeys = true; isLenient = true }

    @Test
    fun decodesFlatArray() {
        val body = """[{"id":1,"name":"CNN","uuid":"abc","is_adult":false,"streams":[]}]"""
        val channels = json.decodeListEnvelope<Channel>(body)
        assertEquals(1, channels.size)
        assertEquals("CNN", channels[0].name)
    }

    @Test
    fun decodesDrfResultsEnvelope() {
        val body = """{"count":1,"results":[{"id":2,"name":"ESPN","uuid":"def","is_adult":false,"streams":[3]}]}"""
        val channels = json.decodeListEnvelope<Channel>(body)
        assertEquals("ESPN", channels.single().name)
        assertEquals(listOf(3), channels.single().streams)
    }

    @Test
    fun decodesDataEnvelope() {
        val body = """{"data":[{"id":"p1","title":"News","start_time":"2026-07-10T18:00:00Z","end_time":"2026-07-10T18:30:00Z","tvg_id":"cnn.us"}]}"""
        val programs = json.decodeListEnvelope<EpgProgram>(body)
        assertEquals("News", programs.single().title)
    }

    @Test
    fun coercesIntegerProgramIdToString() {
        val body = """[{"id":42,"title":"Movie","start_time":"2026-07-10T18:00:00Z","end_time":"2026-07-10T20:00:00Z"}]"""
        val programs = json.decodeListEnvelope<EpgProgram>(body)
        assertEquals("42", programs.single().id)
    }

    @Test
    fun channelNumberAndOptionalFieldsTolerated() {
        val body = """[{"id":5,"name":"HBO","channel_number":5.1,"uuid":"h","logo_id":9,"tvg_id":"hbo","is_adult":false,"streams":[]}]"""
        val channel = json.decodeListEnvelope<Channel>(body).single()
        assertEquals(5.1, channel.channelNumber!!, 0.0001)
        assertEquals(9, channel.logoId)
    }
}
