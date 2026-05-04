import Foundation

struct DispatcharrClient: Sendable {
    let session: any HTTPClient

    init(session: any HTTPClient = URLSession.shared) {
        self.session = session
    }

    // MARK: - Auth

    func authenticate(serverURL: URL, username: String, password: String) async throws -> (access: String, refresh: String) {
        guard let url = Endpoint.token.url(baseURL: serverURL) else {
            throw DispatcharrError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["username": username, "password": password])

        let (data, response) = try await perform(request)
        try validate(data: data, response: response)

        struct TokenResponse: Decodable {
            let access: String
            let refresh: String
        }
        let tokens = try makeDecoder().decode(TokenResponse.self, from: data)
        return (tokens.access, tokens.refresh)
    }

    func refreshAccessToken(serverURL: URL, refreshToken: String) async throws -> (access: String, refresh: String?) {
        guard let url = Endpoint.tokenRefresh.url(baseURL: serverURL) else {
            throw DispatcharrError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["refresh": refreshToken])

        let (data, response) = try await perform(request)
        try validate(data: data, response: response)

        struct RefreshResponse: Decodable {
            let access: String
            let refresh: String?
        }

        let tokens = try makeDecoder().decode(RefreshResponse.self, from: data)
        return (tokens.access, tokens.refresh)
    }

    // MARK: - Channels

    func fetchChannels(serverURL: URL, token: String) async throws -> [Channel] {
        try await getList(endpoint: .channels, serverURL: serverURL, token: token)
    }

    func fetchEPGData(serverURL: URL, token: String) async throws -> [EPGData] {
        try await getList(endpoint: .epgData, serverURL: serverURL, token: token)
    }

    // MARK: - EPG

    /// Sends UUIDs of the requested channels; returns currently-airing programs.
    /// Programs contain a `tvgID` to match against `Channel.tvgID` for association.
    func fetchCurrentPrograms(channelUUIDs: [String], serverURL: URL, token: String) async throws -> [EPGProgram] {
        guard let url = Endpoint.epgCurrentPrograms.url(baseURL: serverURL) else {
            throw DispatcharrError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(["channel_uuids": channelUUIDs])

        let (data, response) = try await perform(request)
        try validate(data: data, response: response)
        do {
            return try makeDecoder().decode([EPGProgram].self, from: data)
        } catch {
            throw DispatcharrError.decodingFailure(error)
        }
    }

    func fetchEPGGrid(serverURL: URL, token: String) async throws -> [EPGProgram] {
        try await fetchEPGGrid(startTime: nil, endTime: nil, serverURL: serverURL, token: token)
    }

    func fetchEPGGrid(startTime: Date?, endTime: Date?, serverURL: URL, token: String) async throws -> [EPGProgram] {
        guard var components = Endpoint.epgGrid.url(baseURL: serverURL).flatMap({
            URLComponents(url: $0, resolvingAgainstBaseURL: false)
        }) else {
            throw DispatcharrError.invalidURL
        }

        var queryItems = components.queryItems ?? []
        if let startTime {
            queryItems.append(URLQueryItem(name: "start_time", value: Self.iso8601String(from: startTime)))
        }
        if let endTime {
            queryItems.append(URLQueryItem(name: "end_time", value: Self.iso8601String(from: endTime)))
        }
        components.queryItems = queryItems.isEmpty ? nil : queryItems

        guard let url = components.url else { throw DispatcharrError.invalidURL }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await perform(request)
        try validate(data: data, response: response)
        return try decodeEPGPrograms(from: data)
    }

    // MARK: - Stream URLs

    func tsStreamURL(channel: Channel, serverURL: URL) -> URL? {
        Endpoint.tsStream(channelUUID: channel.uuid).url(baseURL: serverURL)
    }

    // MARK: - Private

    private func getList<T: Decodable>(endpoint: Endpoint, serverURL: URL, token: String) async throws -> [T] {
        let data = try await fetch(endpoint: endpoint, serverURL: serverURL, token: token)
        let dec = makeDecoder()
        if let flat = try? dec.decode([T].self, from: data) { return flat }
        do {
            return try dec.decode(PaginatedResponse<T>.self, from: data).results
        } catch {
            throw DispatcharrError.decodingFailure(error)
        }
    }

    private func decodeEPGPrograms(from data: Data) throws -> [EPGProgram] {
        let dec = makeDecoder()
        if let flat = try? dec.decode([EPGProgram].self, from: data) { return flat }
        if let dataEnvelope = try? dec.decode(DataEnvelope<EPGProgram>.self, from: data) {
            return dataEnvelope.data
        }
        do {
            return try dec.decode(PaginatedResponse<EPGProgram>.self, from: data).results
        } catch {
            throw DispatcharrError.decodingFailure(error)
        }
    }

    private func fetch(endpoint: Endpoint, serverURL: URL, token: String) async throws -> Data {
        guard let url = endpoint.url(baseURL: serverURL) else { throw DispatcharrError.invalidURL }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await perform(request)
        try validate(data: data, response: response)
        return data
    }

    private func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch let error as DispatcharrError {
            throw error
        } catch {
            throw DispatcharrError.networkFailure(error)
        }
    }

    private func validate(data: Data, response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { return }
        switch http.statusCode {
        case 200..<300: return
        case 401: throw DispatcharrError.unauthorized(Self.responseMessage(from: data))
        default: throw DispatcharrError.serverError(http.statusCode)
        }
    }

    private static func responseMessage(from data: Data) -> String? {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for key in ["detail", "error", "message"] {
                if let value = object[key] as? String, !value.isEmpty {
                    return value
                }
            }
            if let messages = object["non_field_errors"] as? [String] {
                return messages.joined(separator: "\n")
            }
        }

        let text = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return text?.isEmpty == false ? text : nil
    }

    private func makeDecoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)

            if let date = Self.iso8601Date(from: value) {
                return date
            }

            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid ISO 8601 date: \(value)"
            )
        }
        return d
    }

    private static func iso8601String(from date: Date) -> String {
        threadISO8601Formatter(
            key: "io.paratek.tunergrid.iso8601.standard",
            options: [.withInternetDateTime]
        )
        .string(from: date)
    }

    private static func iso8601Date(from value: String) -> Date? {
        if let date = threadISO8601Formatter(
            key: "io.paratek.tunergrid.iso8601.fractional",
            options: [.withInternetDateTime, .withFractionalSeconds]
        )
        .date(from: value) {
            return date
        }

        return threadISO8601Formatter(
            key: "io.paratek.tunergrid.iso8601.standard",
            options: [.withInternetDateTime]
        )
        .date(from: value)
    }

    private static func threadISO8601Formatter(
        key: String,
        options: ISO8601DateFormatter.Options
    ) -> ISO8601DateFormatter {
        let dictionary = Thread.current.threadDictionary
        if let formatter = dictionary[key] as? ISO8601DateFormatter {
            return formatter
        }

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = options
        dictionary[key] = formatter
        return formatter
    }
}

// MARK: - DRF pagination envelope

private struct PaginatedResponse<T: Decodable>: Decodable {
    let count: Int
    let results: [T]
}

private struct DataEnvelope<T: Decodable>: Decodable {
    let data: [T]
}
