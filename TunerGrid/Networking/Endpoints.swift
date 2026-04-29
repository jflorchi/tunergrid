import Foundation

enum Endpoint {
    case token
    case tokenRefresh
    case channels
    case epgData
    case epgCurrentPrograms
    case epgGrid
    case tsStream(channelUUID: String)

    func url(baseURL: URL) -> URL? {
        switch self {
        case .token:
            return baseURL.appending(path: "api/accounts/token/")
        case .tokenRefresh:
            return baseURL.appending(path: "api/accounts/token/refresh/")
        case .channels:
            return baseURL.appending(path: "api/channels/channels/")
        case .epgData:
            return baseURL.appending(path: "api/epg/epgdata/")
        case .epgCurrentPrograms:
            return baseURL.appending(path: "api/epg/current-programs/")
        case .epgGrid:
            return baseURL.appending(path: "api/epg/grid/")
        case .tsStream(let channelUUID):
            return baseURL.appending(path: "proxy/ts/stream/\(channelUUID)")
        }
    }
}
