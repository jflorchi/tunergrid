import Foundation
@testable import TunerGrid

/// Per-instance mock — no shared static state, safe for parallel tests.
final class MockHTTPClient: HTTPClient, @unchecked Sendable {
    typealias Handler = (URLRequest) throws -> (Data, URLResponse)

    private let handler: Handler

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try handler(request)
    }
}

extension MockHTTPClient {
    static func responding(statusCode: Int = 200, json: String, to baseURL: URL) -> MockHTTPClient {
        MockHTTPClient { _ in
            let response = HTTPURLResponse(
                url: baseURL,
                statusCode: statusCode,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            return (Data(json.utf8), response)
        }
    }

    static func failing(with error: Error) -> MockHTTPClient {
        MockHTTPClient { _ in throw error }
    }

    static func routing(to baseURL: URL, _ routes: [String: (Int, String)]) -> MockHTTPClient {
        MockHTTPClient { request in
            let path = request.url?.path ?? ""
            let (status, json) = routes.first(where: { path.contains($0.key) })?.value ?? (200, "[]")
            let response = HTTPURLResponse(
                url: baseURL,
                statusCode: status,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            return (Data(json.utf8), response)
        }
    }
}
