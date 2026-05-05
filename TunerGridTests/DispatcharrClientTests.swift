import Testing
import Foundation
@testable import TunerGrid

@Suite("DispatcharrClient")
struct DispatcharrClientTests {
    let baseURL = URL(string: "http://localhost:9191")!
    let token = "test-access-token"

    // MARK: - authenticate

    @Test("authenticate returns access and refresh tokens on 200")
    func authenticateSuccess() async throws {
        let mock = MockHTTPClient.responding(json: #"{"access":"acc123","refresh":"ref456"}"#, to: baseURL)
        let client = DispatcharrClient(session: mock)
        let tokens = try await client.authenticate(serverURL: baseURL, username: "user", password: "pass")
        #expect(tokens.access == "acc123")
        #expect(tokens.refresh == "ref456")
    }

    @Test("authenticate throws .unauthorized on 401")
    func authenticateUnauthorized() async throws {
        let mock = MockHTTPClient.responding(statusCode: 401, json: #"{"detail":"No active account found."}"#, to: baseURL)
        let client = DispatcharrClient(session: mock)
        await #expect(throws: DispatcharrError.unauthorized("No active account found.")) {
            try await client.authenticate(serverURL: baseURL, username: "user", password: "bad")
        }
    }

    @Test("refreshAccessToken returns access token")
    func refreshAccessToken() async throws {
        let mock = MockHTTPClient.responding(json: #"{"access":"new-access"}"#, to: baseURL)
        let client = DispatcharrClient(session: mock)
        let tokens = try await client.refreshAccessToken(serverURL: baseURL, refreshToken: "refresh")
        #expect(tokens.access == "new-access")
        #expect(tokens.refresh == nil)
    }

    @Test("refreshAccessToken returns rotated refresh token")
    func refreshAccessTokenRotatedRefresh() async throws {
        let mock = MockHTTPClient.responding(json: #"{"access":"new-access","refresh":"new-refresh"}"#, to: baseURL)
        let client = DispatcharrClient(session: mock)
        let tokens = try await client.refreshAccessToken(serverURL: baseURL, refreshToken: "old-refresh")
        #expect(tokens.access == "new-access")
        #expect(tokens.refresh == "new-refresh")
    }

    // MARK: - fetchChannels

    @Test("fetchChannels decodes flat array")
    func fetchChannelsFlatArray() async throws {
        let json = #"""
        [
          {"id":1,"name":"BBC One","channel_number":1.0,"uuid":"aaaa","logo_id":null,"tvg_id":"bbc1","tvc_guide_stationid":null,"epg_data_id":null,"streams":[],"stream_profile_id":null,"user_level":0,"is_adult":false,"auto_created":false,"auto_created_by":null,"auto_created_by_name":""},
          {"id":2,"name":"ITV","channel_number":3.0,"uuid":"bbbb","logo_id":null,"tvg_id":"itv","tvc_guide_stationid":null,"epg_data_id":null,"streams":[],"stream_profile_id":null,"user_level":0,"is_adult":false,"auto_created":false,"auto_created_by":null,"auto_created_by_name":""}
        ]
        """#
        let mock = MockHTTPClient.responding(json: json, to: baseURL)
        let client = DispatcharrClient(session: mock)
        let channels = try await client.fetchChannels(serverURL: baseURL, token: token)
        #expect(channels.count == 2)
        #expect(channels[0].name == "BBC One")
        #expect(channels[0].tvgID == "bbc1")
        #expect(channels[0].epgDataID == nil)
    }

    @Test("fetchChannels decodes DRF paginated response")
    func fetchChannelsPaginated() async throws {
        let json = #"""
        {
          "count": 1,
          "next": null,
          "previous": null,
          "results": [
            {"id":5,"name":"Channel 4","channel_number":4.0,"uuid":"cccc","logo_id":null,"tvg_id":"c4","tvc_guide_stationid":null,"epg_data_id":null,"streams":[],"stream_profile_id":null,"user_level":0,"is_adult":false,"auto_created":false,"auto_created_by":null,"auto_created_by_name":""}
          ]
        }
        """#
        let mock = MockHTTPClient.responding(json: json, to: baseURL)
        let client = DispatcharrClient(session: mock)
        let channels = try await client.fetchChannels(serverURL: baseURL, token: token)
        #expect(channels.count == 1)
        #expect(channels[0].id == 5)
    }

    @Test("fetchChannels decodes persisted EPG data assignment")
    func fetchChannelsDecodesEPGDataID() async throws {
        let json = #"""
        [
          {"id":1,"name":"BBC One","channel_number":1.0,"uuid":"aaaa","logo_id":null,"tvg_id":null,"tvc_guide_stationid":null,"epg_data_id":99,"streams":[],"stream_profile_id":null,"user_level":0,"is_adult":false,"auto_created":false,"auto_created_by":null,"auto_created_by_name":""}
        ]
        """#
        let mock = MockHTTPClient.responding(json: json, to: baseURL)
        let client = DispatcharrClient(session: mock)
        let channels = try await client.fetchChannels(serverURL: baseURL, token: token)
        #expect(channels[0].epgDataID == 99)
        #expect(channels[0].tvgID == nil)
    }

    @Test("fetchEPGData decodes EPG records")
    func fetchEPGData() async throws {
        let json = #"""
        [
          {"id":99,"tvg_id":"bbc1","name":"BBC One","icon_url":"https://example.com/bbc.png","epg_source":1}
        ]
        """#
        let mock = MockHTTPClient.responding(json: json, to: baseURL)
        let client = DispatcharrClient(session: mock)
        let epgData = try await client.fetchEPGData(serverURL: baseURL, token: token)
        #expect(epgData.count == 1)
        #expect(epgData[0].id == 99)
        #expect(epgData[0].tvgID == "bbc1")
    }

    @Test("fetchChannels throws .serverError on 500")
    func fetchChannelsServerError() async throws {
        let mock = MockHTTPClient.responding(statusCode: 500, json: "{}", to: baseURL)
        let client = DispatcharrClient(session: mock)
        await #expect(throws: DispatcharrError.serverError(500)) {
            try await client.fetchChannels(serverURL: baseURL, token: token)
        }
    }

    // MARK: - fetchCurrentPrograms

    @Test("fetchCurrentPrograms sends POST with channel_uuids and decodes programs")
    func fetchCurrentPrograms() async throws {
        let json = #"""
        [
          {"id":10,"title":"News at Ten","sub_title":null,"description":null,"start_time":"2026-04-25T21:00:00Z","end_time":"2026-04-25T22:00:00Z","tvg_id":"itv"}
        ]
        """#
        var capturedRequest: URLRequest?
        let mock = MockHTTPClient { request in
            capturedRequest = request
            let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(json.utf8), resp)
        }
        let client = DispatcharrClient(session: mock)
        let programs = try await client.fetchCurrentPrograms(channelUUIDs: ["bbbb"], serverURL: baseURL, token: token)
        #expect(programs.count == 1)
        #expect(programs[0].title == "News at Ten")
        #expect(programs[0].tvgID == "itv")
        #expect(capturedRequest?.httpMethod == "POST")
        let body = try JSONSerialization.jsonObject(with: capturedRequest!.httpBody!) as? [String: [String]]
        #expect(body?["channel_uuids"] == ["bbbb"])
    }

    @Test("fetchEPGGrid sends time window and decodes data envelope")
    func fetchEPGGridWindow() async throws {
        let json = #"""
        {
          "data": [
            {"id":"dummy-standard-1-0","title":"BBC One","sub_title":null,"description":null,"start_time":"2026-04-25T21:00:00.000000Z","end_time":"2026-04-25T22:00:00.000000Z","tvg_id":"aaaa"}
          ]
        }
        """#
        var capturedRequest: URLRequest?
        let mock = MockHTTPClient { request in
            capturedRequest = request
            let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(json.utf8), resp)
        }
        let client = DispatcharrClient(session: mock)
        let start = Date(timeIntervalSince1970: 1_776_973_200)
        let end = Date(timeIntervalSince1970: 1_776_976_800)

        let programs = try await client.fetchEPGGrid(startTime: start, endTime: end, serverURL: baseURL, token: token)

        #expect(programs.count == 1)
        #expect(programs[0].id == "dummy-standard-1-0")
        #expect(programs[0].tvgID == "aaaa")
        #expect(capturedRequest?.url?.path == "/api/epg/grid")
        #expect(capturedRequest?.url?.query()?.contains("start_time=") == true)
        #expect(capturedRequest?.url?.query()?.contains("end_time=") == true)
    }

    // MARK: - stream URLs

    @Test("tsStreamURL produces correct URL without auth")
    func tsStreamURL() {
        let client = DispatcharrClient()
        let channel = Channel(id: 42, name: "Test", channelNumber: nil, uuid: "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee", logoID: nil, tvgID: nil, isAdult: false, streams: [])
        let url = client.tsStreamURL(channel: channel, serverURL: baseURL)
        #expect(url?.absoluteString == "http://localhost:9191/proxy/ts/stream/aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee")
        #expect(url?.query() == nil)
    }
}

@Suite("DispatcharrError")
struct DispatcharrErrorTests {
    @Test("unauthorized equality includes the message")
    func unauthorizedEqualityIncludesMessage() {
        #expect(
            DispatcharrError.unauthorized("No active account found.")
            == .unauthorized("No active account found.")
        )
        #expect(
            DispatcharrError.unauthorized("No active account found.")
            != .unauthorized(nil)
        )
        #expect(
            DispatcharrError.unauthorized("No active account found.")
            != .unauthorized("Different message")
        )
    }

    @Test("keychain equality includes the message")
    func keychainEqualityIncludesMessage() {
        #expect(
            DispatcharrError.keychainFailure("Unable to store credentials.")
            == .keychainFailure("Unable to store credentials.")
        )
        #expect(
            DispatcharrError.keychainFailure("Unable to store credentials.")
            != .keychainFailure("Different error")
        )
    }
}
