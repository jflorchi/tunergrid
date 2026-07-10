import Foundation
import GoogleCast

@Observable
@MainActor
final class ChromecastManager: NSObject {
    private(set) var isCasting = false
    private(set) var deviceName: String?
    private(set) var errorMessage: String?
    var onStateChange: ((Bool, String?) -> Void)?
    var onLoadError: ((String) -> Void)?

    private var lastPlayerState: GCKMediaPlayerState = .unknown
    private var lastIdleReason: GCKMediaPlayerIdleReason = .none
    private var playbackWatchdogTask: Task<Void, Never>?
    private var endSessionTask: Task<Void, Never>?
    private weak var observedRemoteMediaClient: GCKRemoteMediaClient?
    private static var hasConfiguredCastContext = false

    override init() {
        super.init()
        GCKLogger.sharedInstance().delegate = self
        GCKLogger.sharedInstance().loggingEnabled = true
        if !Self.hasConfiguredCastContext {
            let criteria = GCKDiscoveryCriteria(applicationID: kGCKDefaultMediaReceiverApplicationID)
            let options = GCKCastOptions(discoveryCriteria: criteria)
            GCKCastContext.setSharedInstanceWith(options)
            Self.hasConfiguredCastContext = true
        }
        GCKCastContext.sharedInstance().sessionManager.add(self)
    }

    func cast(channel: Channel, streamURL: URL) {
        let castURL = Self.castCompatibleURL(from: streamURL)

        guard Self.isReachableByReceiver(castURL) else {
            let message = "Chromecast cannot play a stream URL that points to this iPhone or simulator. Use a Dispatcharr server URL that the Chromecast can reach on your network."
            errorMessage = message
            onLoadError?(message)
            return
        }

        guard let remoteMediaClient = GCKCastContext.sharedInstance().sessionManager.currentCastSession?.remoteMediaClient else {
            return
        }

        observedRemoteMediaClient?.remove(self)
        remoteMediaClient.add(self)
        observedRemoteMediaClient = remoteMediaClient
        lastPlayerState = .unknown
        lastIdleReason = .none

        let metadata = GCKMediaMetadata(metadataType: .generic)
        metadata.setString(channel.name, forKey: kGCKMetadataKeyTitle)
        NSLog("TunerGrid Cast loading channel=%@ id=%d url=%@", channel.name, channel.id, castURL.absoluteString)

        // Local playback uses the raw TS proxy through VLC. Cast receivers are
        // stricter, so ask Dispatcharr to remux the live output as fragmented
        // MP4 and tell the receiver the MIME type explicitly.
        let infoBuilder = GCKMediaInformationBuilder(contentURL: castURL)
        infoBuilder.streamType = .live
        infoBuilder.contentType = "video/mp4"
        infoBuilder.metadata = metadata

        let loadRequestBuilder = GCKMediaLoadRequestDataBuilder()
        loadRequestBuilder.mediaInformation = infoBuilder.build()
        loadRequestBuilder.autoplay = true

        errorMessage = nil
        let request = remoteMediaClient.loadMedia(with: loadRequestBuilder.build())
        request.delegate = self

        // Some receivers do not report `.playing` promptly for live streams,
        // even when playback has started. Keep this as diagnostics only; real
        // user-facing failures come from the Cast request or an idle/error
        // media status.
        let deviceLabel = deviceName ?? "the receiver"
        playbackWatchdogTask?.cancel()
        playbackWatchdogTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            guard let self, !Task.isCancelled, self.isCasting, self.lastPlayerState != .playing else { return }
            NSLog(
                "TunerGrid Cast did not observe playing state device=%@ state=%@ idleReason=%@",
                deviceLabel,
                Self.describe(self.lastPlayerState),
                Self.describe(self.lastIdleReason)
            )
        }
    }

    func stopCasting() {
        let sessionManager = GCKCastContext.sharedInstance().sessionManager
        guard sessionManager.hasConnectedCastSession() else {
            NSLog("TunerGrid Cast stop requested without a connected Cast session")
            return
        }

        markReceiverPlaybackStopping()
        endSessionTask?.cancel()
        let didStartEnding = sessionManager.endSessionAndStopCasting(true)
        NSLog("TunerGrid Cast endSessionAndStopCasting started=%@", didStartEnding ? "true" : "false")
    }

    private func markReceiverPlaybackStopping() {
        playbackWatchdogTask?.cancel()
        lastPlayerState = .idle
        lastIdleReason = .cancelled
    }

    private static func isReachableByReceiver(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        return host != "localhost"
            && host != "127.0.0.1"
            && host != "::1"
            && !host.hasSuffix(".localhost")
    }

    private static func castCompatibleURL(from streamURL: URL) -> URL {
        guard var components = URLComponents(url: streamURL, resolvingAgainstBaseURL: false) else {
            return streamURL
        }

        var queryItems = components.queryItems ?? []
        queryItems.removeAll { $0.name == "output" || $0.name == "output_format" }
        queryItems.append(URLQueryItem(name: "output_format", value: "fmp4"))
        components.queryItems = queryItems
        return components.url ?? streamURL
    }

    private static func describe(_ state: GCKMediaPlayerState) -> String {
        switch state {
        case .unknown: "unknown"
        case .idle: "idle"
        case .playing: "playing"
        case .paused: "paused"
        case .buffering: "buffering"
        case .loading: "loading"
        @unknown default: "unrecognized(\(state.rawValue))"
        }
    }

    private static func describe(_ reason: GCKMediaPlayerIdleReason) -> String {
        switch reason {
        case .none: "none"
        case .finished: "finished"
        case .cancelled: "cancelled"
        case .interrupted: "interrupted"
        case .error: "error"
        @unknown default: "unrecognized(\(reason.rawValue))"
        }
    }
}

extension ChromecastManager: GCKSessionManagerListener {
    nonisolated func sessionManager(_ sessionManager: GCKSessionManager, didStart session: GCKCastSession) {
        let name = session.device.friendlyName
        Task { @MainActor [weak self] in
            self?.isCasting = true
            self?.deviceName = name
            self?.onStateChange?(true, name)
        }
    }

    nonisolated func sessionManager(_ sessionManager: GCKSessionManager, didResumeSession session: GCKSession) {
        let name = (session as? GCKCastSession)?.device.friendlyName
        Task { @MainActor [weak self] in
            self?.isCasting = true
            self?.deviceName = name
            self?.onStateChange?(true, name)
        }
    }

    nonisolated func sessionManager(_ sessionManager: GCKSessionManager, didEnd session: GCKCastSession, withError error: Error?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isCasting = false
            self.deviceName = nil
            self.playbackWatchdogTask?.cancel()
            self.endSessionTask?.cancel()
            self.observedRemoteMediaClient?.remove(self)
            self.observedRemoteMediaClient = nil
            self.onStateChange?(false, nil)
        }
    }

    nonisolated func sessionManager(_ sessionManager: GCKSessionManager, didFailToStart session: GCKCastSession, withError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor [weak self] in
            self?.isCasting = false
            self?.deviceName = nil
            self?.errorMessage = message
            self?.onStateChange?(false, nil)
        }
    }
}

extension ChromecastManager: GCKRemoteMediaClientListener {
    nonisolated func remoteMediaClient(_ client: GCKRemoteMediaClient, didUpdate mediaStatus: GCKMediaStatus?) {
        let state = mediaStatus?.playerState ?? .unknown
        let idleReason = mediaStatus?.idleReason ?? .none
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.lastPlayerState = state
            self.lastIdleReason = idleReason
            if state == .playing {
                self.playbackWatchdogTask?.cancel()
                self.errorMessage = nil
            } else if state == .idle, idleReason == .error {
                self.playbackWatchdogTask?.cancel()
                let message = "The receiver reported a playback error. Chromecast may not support this channel's stream format, or it may not be able to fetch the Dispatcharr URL."
                self.errorMessage = message
                self.onLoadError?(message)
            }
        }
    }
}

extension ChromecastManager: GCKRequestDelegate {
    nonisolated func requestDidComplete(_ request: GCKRequest) {
        Task { @MainActor [weak self] in
            self?.errorMessage = nil
        }
    }

    nonisolated func request(_ request: GCKRequest, didFailWithError error: GCKError) {
        let message = error.localizedDescription
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard !self.isCasting || (self.lastPlayerState == .idle && self.lastIdleReason == .error) else {
                NSLog(
                    "TunerGrid Cast request failed while receiver may still be playing state=%@ idleReason=%@ error=%@",
                    Self.describe(self.lastPlayerState),
                    Self.describe(self.lastIdleReason),
                    message
                )
                return
            }
            self.errorMessage = message
            self.onLoadError?(message)
        }
    }
}

extension ChromecastManager: GCKLoggerDelegate {
    nonisolated func logMessage(_ message: String, at level: GCKLoggerLevel, fromFunction function: String, location: String) {
        NSLog("TunerGrid Cast [%@] %@", function, message)
    }
}
