import Testing
import Foundation
@testable import TunerGrid

// Channel-list logic is now tested through DispatcharrClientTests.
// Integration-level channel+EPG matching is covered here.

@Suite("Channel EPG Matching")
struct ChannelEPGMatchingTests {
    @Test("program is matched to channel via tvg_id")
    func programMatchedByTvgID() async throws {
        let channelJSON = #"""
        [{"id":1,"name":"BBC One","channel_number":1.0,"uuid":"aaaa","logo_id":null,"tvg_id":"bbc1","tvc_guide_stationid":null,"epg_data_id":null,"streams":[],"stream_profile_id":null,"user_level":0,"is_adult":false,"auto_created":false,"auto_created_by":null,"auto_created_by_name":""}]
        """#
        let programJSON = #"""
        [{"id":10,"title":"Six O'Clock News","sub_title":null,"description":null,"start_time":"2026-04-25T17:00:00Z","end_time":"2026-04-25T18:30:00Z","tvg_id":"bbc1"}]
        """#

        let mock = MockHTTPClient.routing(to: URL(string: "http://localhost:9191")!, [
            "channels/channels": (200, channelJSON),
            "current-programs": (200, programJSON)
        ])
        let client = DispatcharrClient(session: mock)
        let baseURL = URL(string: "http://localhost:9191")!

        let channels = try await client.fetchChannels(serverURL: baseURL, token: "tok")
        let programs = try await client.fetchCurrentPrograms(channelUUIDs: channels.map(\.uuid), serverURL: baseURL, token: "tok")
        let byTvgID = Dictionary(programs.compactMap { p -> (String, EPGProgram)? in
            guard let k = p.tvgID else { return nil }
            return (k, p)
        }, uniquingKeysWith: { f, _ in f })

        let channel = channels[0]
        let program = byTvgID[channel.tvgID ?? ""]
        #expect(program?.title == "Six O'Clock News")
    }

    @Test("channel without tvg_id has no program match")
    func noTvgIDNoMatch() {
        let byTvgID: [String: EPGProgram] = [:]
        let channel = Channel(id: 2, name: "Test", channelNumber: nil, uuid: "bbbb", logoID: nil, tvgID: nil, isAdult: false, streams: [])
        let result = channel.tvgID.flatMap { byTvgID[$0] }
        #expect(result == nil)
    }
}
