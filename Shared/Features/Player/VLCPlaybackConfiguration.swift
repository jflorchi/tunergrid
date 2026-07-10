import Foundation

enum VLCPlaybackConfiguration {
    static func mediaOptions() -> [String: Any] {
        [
            "network-caching": 1500,
            "clock-jitter": 0,
            "clock-synchro": 0,
            "http-reconnect": 1,
            "http-continuous": 1
        ]
    }

    static let maxStartupErrorRetries = 2
    static let startupTimeoutNanoseconds: UInt64 = 8_000_000_000
    static let streamProbeTimeout: TimeInterval = 6
}
