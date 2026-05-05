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
        case let (.unauthorized(a), .unauthorized(b)): return a == b
        case (.serverError(let a), .serverError(let b)): return a == b
        case let (.decodingFailure(a), .decodingFailure(b)):
            return compareErrors(a, b)
        case let (.networkFailure(a), .networkFailure(b)):
            return compareErrors(a, b)
        case let (.keychainFailure(a), .keychainFailure(b)):
            return a == b
        default: return false
        }
    }

    private static func compareErrors(_ lhs: Error, _ rhs: Error) -> Bool {
        let lhsError = lhs as NSError
        let rhsError = rhs as NSError
        return lhsError.domain == rhsError.domain
            && lhsError.code == rhsError.code
            && lhsError.localizedDescription == rhsError.localizedDescription
    }
}
