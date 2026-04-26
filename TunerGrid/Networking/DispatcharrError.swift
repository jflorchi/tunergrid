import Foundation

enum DispatcharrError: LocalizedError, Equatable {
    case invalidURL
    case unauthorized(String?)
    case serverError(Int)
    case decodingFailure(Error)
    case networkFailure(Error)
    case keychainFailure(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid server URL."
        case .unauthorized(let message):
            if let message, !message.isEmpty {
                return "Authentication failed.\n\(message)"
            }
            return "Authentication failed. Check your credentials."
        case .serverError(let code):
            return "Server error (\(code))."
        case .decodingFailure:
            return "Unexpected response from server."
        case .networkFailure(let error):
            return error.localizedDescription
        case .keychainFailure(let message):
            return message
        }
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case (.invalidURL, .invalidURL): return true
        case (.unauthorized, .unauthorized): return true
        case (.serverError(let a), .serverError(let b)): return a == b
        case (.decodingFailure, .decodingFailure): return true
        case (.networkFailure, .networkFailure): return true
        case (.keychainFailure, .keychainFailure): return true
        default: return false
        }
    }
}
