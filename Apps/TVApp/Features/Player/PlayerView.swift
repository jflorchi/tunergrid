import SwiftUI
@preconcurrency import TVVLCKit
import UIKit

@MainActor
private final class SharedPlayerSession {
    static let shared = SharedPlayerSession()

    let mediaPlayer = VLCMediaPlayer()
    let videoView = UIView()
    let stopQueue = DispatchQueue(label: "io.paratek.tunergrid.tvplayer.stop", qos: .userInitiated)
    var videoConstraints: [NSLayoutConstraint] = []
    var currentChannelID: Int?
    var currentURL: URL?
    var pendingStopWorkItem: DispatchWorkItem?
    var isGuideReturnPending = false
    var isStoppingForGuideReturn = false
    var hasScheduledGuideReturnStop = false
    private var guideReturnStartedAt: TimeInterval?

    private init() {
        videoView.backgroundColor = .black
    }

    func resetForPlayback(channelID: Int, url: URL) {
        pendingStopWorkItem?.cancel()
        pendingStopWorkItem = nil
        isGuideReturnPending = false
        isStoppingForGuideReturn = false
        hasScheduledGuideReturnStop = false
        currentChannelID = channelID
        currentURL = url
        videoView.isHidden = false
        PlaybackAudioSession.activate()
        mediaPlayer.audio?.isMuted = false
        mediaPlayer.audio?.volume = 100
    }

    func markGuideReturnPending() {
        guard !hasScheduledGuideReturnStop else { return }
        pendingStopWorkItem?.cancel()
        pendingStopWorkItem = nil
        isGuideReturnPending = true
    }

    func markGuideReturnRequested(_ event: StaticString) {
        guideReturnStartedAt = ProcessInfo.processInfo.systemUptime
        logGuideReturnEvent(event)
    }

    func logGuideReturnEvent(_ event: StaticString) {
        let elapsed: Double
        if let guideReturnStartedAt {
            elapsed = ProcessInfo.processInfo.systemUptime - guideReturnStartedAt
        } else {
            elapsed = -1
        }
        NSLog("TunerGrid tvOS guide return %@ elapsed=%.3fs", String(describing: event), elapsed)
    }

    func beginGuideReturn() {
        guard !isStoppingForGuideReturn else { return }
        isStoppingForGuideReturn = true
        currentChannelID = nil
        currentURL = nil
        mediaPlayer.delegate = nil      // clear before pause so .paused state won't auto-resume
        silenceAudioOutput()
        mediaPlayer.pause()             // halt pipeline immediately; stop() can take seconds
        mediaPlayer.drawable = nil
        videoView.isHidden = true
        PlaybackAudioSession.deactivate()
    }

    func completeGuideReturn(stopDelay: TimeInterval = 0) {
        guard !hasScheduledGuideReturnStop else { return }
        hasScheduledGuideReturnStop = true
        beginGuideReturn()

        let stopWorkItem = DispatchWorkItem {
            self.stopPlaybackOnBackgroundQueue()
        }
        pendingStopWorkItem?.cancel()
        pendingStopWorkItem = stopWorkItem
        // Schedule off main: the guide rebuild can stall main for seconds on
        // device, which would delay the stop and keep the stream alive.
        if stopDelay > 0 {
            stopQueue.asyncAfter(deadline: .now() + stopDelay, execute: stopWorkItem)
        } else {
            stopQueue.async(execute: stopWorkItem)
        }
    }

    func scheduleGuideReturnStop(stopDelay: TimeInterval = 0) {
        guard !hasScheduledGuideReturnStop else { return }
        hasScheduledGuideReturnStop = true
        beginGuideReturn()  // mute + hide immediately; don't wait for the stop delay

        let stopWorkItem = DispatchWorkItem {
            self.stopPlaybackOnBackgroundQueue()
        }
        pendingStopWorkItem?.cancel()
        pendingStopWorkItem = stopWorkItem
        if stopDelay > 0 {
            stopQueue.asyncAfter(deadline: .now() + stopDelay, execute: stopWorkItem)
        } else {
            stopQueue.async(execute: stopWorkItem)
        }
    }

    func prepareForGuideReturn(stopDelay: TimeInterval = 0) {
        completeGuideReturn(stopDelay: stopDelay)
    }

    private func silenceAudioOutput() {
        mediaPlayer.audio?.isMuted = true
        mediaPlayer.audio?.volume = 0
        if mediaPlayer.media != nil {
            mediaPlayer.currentAudioTrackIndex = -1
        }
    }

    private func stopPlaybackOnBackgroundQueue() {
        let player = mediaPlayer
        stopQueue.async { [weak self] in
            guard let self else { return }
            DispatchQueue.main.async {
                self.logGuideReturnEvent("vlc stop begin")
            }
            player.audio?.isMuted = true
            player.audio?.volume = 0
            if player.media != nil {
                player.currentAudioTrackIndex = -1
            }
            player.stop()
            player.media = nil
            DispatchQueue.main.async {
                self.pendingStopWorkItem = nil
                self.logGuideReturnEvent("vlc stop complete")
            }
        }
    }
}

struct PlayerView: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss

    let channels:      [Channel]
    let initialIndex:  Int
    let urlForChannel: (Channel) -> URL?
    let onChannelChange: ((Channel) -> Void)?
    let onDismiss:     ((Channel) -> Void)?
    let onBackToGuide: ((Channel) -> Void)?
    let interceptMenuForGuide: Bool
    let preservePlaybackOnDismiss: Bool
    let allowsChannelNavigation: Bool
    let showsStreamInfoHUD: Bool

    init(
        channels: [Channel],
        initialIndex: Int,
        urlForChannel: @escaping (Channel) -> URL?,
        onChannelChange: ((Channel) -> Void)? = nil,
        onDismiss: ((Channel) -> Void)? = nil,
        onBackToGuide: ((Channel) -> Void)? = nil,
        interceptMenuForGuide: Bool = false,
        preservePlaybackOnDismiss: Bool = false,
        allowsChannelNavigation: Bool = true,
        showsStreamInfoHUD: Bool = true
    ) {
        self.channels        = channels
        self.initialIndex    = initialIndex
        self.urlForChannel   = urlForChannel
        self.onChannelChange = onChannelChange
        self.onDismiss       = onDismiss
        self.onBackToGuide   = onBackToGuide
        self.interceptMenuForGuide = interceptMenuForGuide
        self.preservePlaybackOnDismiss = preservePlaybackOnDismiss
        self.allowsChannelNavigation = allowsChannelNavigation
        self.showsStreamInfoHUD = showsStreamInfoHUD
    }

    // Single-URL convenience init for VOD / non-channel playback
    init(url: URL) {
        let stub = Channel(id: -1, name: "", channelNumber: nil, uuid: "",
                           logoID: nil, tvgID: nil, isAdult: false, streams: [])
        self.channels        = [stub]
        self.initialIndex    = 0
        self.urlForChannel   = { _ in url }
        self.onChannelChange = nil
        self.onDismiss       = nil
        self.onBackToGuide   = nil
        self.interceptMenuForGuide = false
        self.preservePlaybackOnDismiss = false
        self.allowsChannelNavigation = true
        self.showsStreamInfoHUD = true
    }

    func makeUIViewController(context: Context) -> VLCPlayerViewController {
        let onChannelChange = self.onChannelChange
        let onDismiss       = self.onDismiss
        let onBackToGuide   = self.onBackToGuide
        let interceptMenuForGuide = self.interceptMenuForGuide
        let preservePlaybackOnDismiss = self.preservePlaybackOnDismiss
        let allowsChannelNavigation = self.allowsChannelNavigation
        let showsStreamInfoHUD = self.showsStreamInfoHUD
        let dismiss         = self.dismiss
        return VLCPlayerViewController(
            channels:        channels,
            initialIndex:    initialIndex,
            urlForChannel:   urlForChannel,
            onChannelChange: onChannelChange,
            onBackToGuide: onBackToGuide,
            interceptMenuForGuide: interceptMenuForGuide,
            preservePlaybackOnDismiss: preservePlaybackOnDismiss,
            allowsChannelNavigation: allowsChannelNavigation,
            showsStreamInfoHUD: showsStreamInfoHUD,
            dismissPlayer: { channel in
                onDismiss?(channel)
                dismiss()
            }
        )
    }

    func updateUIViewController(_ uiViewController: VLCPlayerViewController, context: Context) {
        uiViewController.updateConfiguration(
            channels: channels,
            initialIndex: initialIndex,
            urlForChannel: urlForChannel,
            onChannelChange: onChannelChange,
            onBackToGuide: onBackToGuide,
            interceptMenuForGuide: interceptMenuForGuide,
            preservePlaybackOnDismiss: preservePlaybackOnDismiss,
            allowsChannelNavigation: allowsChannelNavigation,
            showsStreamInfoHUD: showsStreamInfoHUD
        )
    }

    @MainActor
    static func markGuideReturnPending() {
        SharedPlayerSession.shared.markGuideReturnPending()
    }

    @MainActor
    static func markGuideReturnRequested(_ event: StaticString) {
        SharedPlayerSession.shared.markGuideReturnRequested(event)
    }

    @MainActor
    static func logGuideReturnEvent(_ event: StaticString) {
        SharedPlayerSession.shared.logGuideReturnEvent(event)
    }

    @MainActor
    static func beginGuideReturn() {
        SharedPlayerSession.shared.beginGuideReturn()
    }

    @MainActor
    static func completeGuideReturn() {
        SharedPlayerSession.shared.completeGuideReturn()
    }

    @MainActor
    static func prepareForGuideReturn() {
        SharedPlayerSession.shared.prepareForGuideReturn()
    }

}

// MARK: - VLCPlayerViewController

final class VLCPlayerViewController: UIViewController {
    private let loadingIndicator  = TunerGridLoadingView()
    private let messageLabel      = UILabel()
    private let sharedSession     = SharedPlayerSession.shared
    private let hud               = ChannelHUDView()
    private let streamInfoHUD     = StreamInfoHUDView()

    private var channels:      [Channel]
    private var currentIndex:  Int
    private var urlForChannel: (Channel) -> URL?
    private var onChannelChange: (Channel) -> Void
    private var onBackToGuide: ((Channel) -> Void)?
    private var interceptMenuForGuide: Bool
    private var preservePlaybackOnDismiss: Bool
    private var allowsChannelNavigation: Bool
    private var showsStreamInfoHUD: Bool
    private let dismissPlayer: (Channel) -> Void

    private var hasStartedPlayback     = false
    private var didNotifyDismiss       = false
    private var suppressDismissCallback = false
    private var didStopForDismiss      = false
    private var playbackGeneration     = 0
    private var startupErrorAttempts   = 0
    private var startupErrorRetryTask: Task<Void, Never>?

    private var mediaPlayer: VLCMediaPlayer { sharedSession.mediaPlayer }
    private var videoView: UIView { sharedSession.videoView }

    init(
        channels:        [Channel],
        initialIndex:    Int,
        urlForChannel:   @escaping (Channel) -> URL?,
        onChannelChange: ((Channel) -> Void)?,
        onBackToGuide: ((Channel) -> Void)?,
        interceptMenuForGuide: Bool,
        preservePlaybackOnDismiss: Bool,
        allowsChannelNavigation: Bool,
        showsStreamInfoHUD: Bool,
        dismissPlayer: @escaping (Channel) -> Void
    ) {
        self.channels        = channels
        self.currentIndex    = channels.indices.contains(initialIndex) ? initialIndex : 0
        self.urlForChannel   = urlForChannel
        self.onChannelChange = onChannelChange ?? { _ in }
        self.onBackToGuide = onBackToGuide
        self.interceptMenuForGuide = interceptMenuForGuide
        self.preservePlaybackOnDismiss = preservePlaybackOnDismiss
        self.allowsChannelNavigation = allowsChannelNavigation
        self.showsStreamInfoHUD = showsStreamInfoHUD
        self.dismissPlayer   = dismissPlayer
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var canBecomeFirstResponder: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        configureVideoView()
        configureOverlay()
        configureHUD()

        PlaybackAudioSession.startMonitoring { [weak self] in
            self?.restoreAudioOutput()
        }

        mediaPlayer.delegate = self
        attachDrawable()
        tuneToCurrentChannel(showHUD: false)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        sharedSession.logGuideReturnEvent("player viewWillDisappear")
        cancelStartupErrorRetry()
        let shouldPreservePlayback = preservePlaybackOnDismiss
        if shouldPreservePlayback {
            notifyDismissIfNeeded()
        } else if sharedSession.isGuideReturnPending {
            deferGuideReturnDismiss()
        } else {
            stopPlaybackForDismiss()
            notifyDismissIfNeeded()
        }
    }

    // MARK: - Remote input

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        for press in presses {
            switch press.type {
            case .menu:
                if interceptMenuForGuide,
                   channels.indices.contains(currentIndex) {
                    sharedSession.markGuideReturnRequested("menu press captured")
                    sharedSession.markGuideReturnPending()
                    // Stand down delegate callbacks now — in-flight state/time tasks
                    // would otherwise see .paused and resume playback unmuted.
                    deferGuideReturnDismiss()
                    sharedSession.scheduleGuideReturnStop()
                    suppressDismissCallback = true
                    cancelStartupErrorRetry()
                    onBackToGuide?(channels[currentIndex])
                    return
                }
                cancelStartupErrorRetry()
                stopPlaybackForDismiss()
                notifyDismissIfNeeded()
                return
            case .upArrow:
                guard allowsChannelNavigation else {
                    return
                }
                changeChannel(by: -1)
                return
            case .downArrow:
                guard allowsChannelNavigation else {
                    return
                }
                changeChannel(by: +1)
                return
            default:
                break
            }
        }
        super.pressesBegan(presses, with: event)
    }

    // MARK: - Channel navigation

    func updateConfiguration(
        channels: [Channel],
        initialIndex: Int,
        urlForChannel: @escaping (Channel) -> URL?,
        onChannelChange: ((Channel) -> Void)?,
        onBackToGuide: ((Channel) -> Void)?,
        interceptMenuForGuide: Bool,
        preservePlaybackOnDismiss: Bool,
        allowsChannelNavigation: Bool,
        showsStreamInfoHUD: Bool
    ) {
        let previousChannelID = self.channels.indices.contains(currentIndex) ? self.channels[currentIndex].id : nil

        self.channels = channels
        self.urlForChannel = urlForChannel
        self.onChannelChange = onChannelChange ?? { _ in }
        self.onBackToGuide = onBackToGuide
        self.interceptMenuForGuide = interceptMenuForGuide
        self.preservePlaybackOnDismiss = preservePlaybackOnDismiss
        self.allowsChannelNavigation = allowsChannelNavigation
        self.showsStreamInfoHUD = showsStreamInfoHUD

        let desiredIndex: Int?
        if channels.indices.contains(initialIndex),
           initialIndex != currentIndex {
            desiredIndex = initialIndex
        } else if let previousChannelID,
                  let retainedIndex = channels.firstIndex(where: { $0.id == previousChannelID }) {
            desiredIndex = retainedIndex
        } else if channels.indices.contains(initialIndex) {
            desiredIndex = initialIndex
        } else {
            desiredIndex = channels.indices.first
        }

        guard let desiredIndex else {
            currentIndex = 0
            return
        }

        if desiredIndex != currentIndex {
            currentIndex = desiredIndex
            tuneToCurrentChannel(showHUD: true)
        } else if channels.indices.contains(currentIndex),
                  let url = urlForChannel(channels[currentIndex]),
                  sharedSession.currentChannelID == channels[currentIndex].id,
                  sharedSession.currentURL != url {
            play(url: url, channelID: channels[currentIndex].id)
        }
    }

    private func changeChannel(by delta: Int) {
        guard !channels.isEmpty else { return }
        currentIndex = (currentIndex + delta + channels.count) % channels.count
        tuneToCurrentChannel(showHUD: true)
    }

    private func tuneToCurrentChannel(showHUD: Bool) {
        guard channels.indices.contains(currentIndex) else {
            showMessage("No playable stream URL available.")
            return
        }
        let ch = channels[currentIndex]
        guard let url = urlForChannel(ch) else {
            showMessage("No playable stream URL available.")
            return
        }
        NSLog("TunerGrid player tuning channel=%@ uuid=%@ url=%@", ch.name, ch.uuid, url.absoluteString)
        onChannelChange(ch)

        let sameChannel = sharedSession.currentChannelID == ch.id
        let sameURL = sharedSession.currentURL == url
        if sameChannel, sameURL, canResumeWithoutReopen {
            attachDrawable()
            if mediaPlayer.state == .paused { mediaPlayer.play() }
            hasStartedPlayback = true
            hideOverlay(showStreamInfo: false)
        } else {
            play(url: url, channelID: ch.id)
        }

        if showHUD { hud.show(channel: ch) }
    }

    // MARK: - Layout

    private func configureVideoView() {
        videoView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.deactivate(sharedSession.videoConstraints)
        if videoView.superview !== view {
            videoView.removeFromSuperview()
        }
        view.addSubview(videoView)
        sharedSession.videoConstraints = [
            videoView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            videoView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            videoView.topAnchor.constraint(equalTo: view.topAnchor),
            videoView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ]
        NSLayoutConstraint.activate(sharedSession.videoConstraints)
    }

    private func configureOverlay() {
        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false

        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        messageLabel.textColor = .white
        messageLabel.font = .systemFont(ofSize: 32, weight: .semibold)
        messageLabel.numberOfLines = 0
        messageLabel.textAlignment = .center
        messageLabel.isHidden = true

        view.addSubview(loadingIndicator)
        view.addSubview(messageLabel)
        NSLayoutConstraint.activate([
            loadingIndicator.widthAnchor.constraint(equalToConstant: 164),
            loadingIndicator.heightAnchor.constraint(equalToConstant: 164),
            loadingIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            messageLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 80),
            messageLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -80),
            messageLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            messageLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
    }

    private var canResumeWithoutReopen: Bool {
        guard mediaPlayer.media != nil else { return false }
        switch mediaPlayer.state {
        case .playing, .opening, .buffering, .paused:
            return true
        default:
            return false
        }
    }

    private func attachDrawable() {
        mediaPlayer.drawable = videoView
    }

    private func configureHUD() {
        hud.translatesAutoresizingMaskIntoConstraints = false
        hud.alpha = 0
        view.addSubview(hud)
        NSLayoutConstraint.activate([
            hud.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 96),
            hud.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -96),
        ])

        streamInfoHUD.translatesAutoresizingMaskIntoConstraints = false
        streamInfoHUD.alpha = 0
        view.addSubview(streamInfoHUD)
        NSLayoutConstraint.activate([
            streamInfoHUD.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -96),
            streamInfoHUD.topAnchor.constraint(equalTo: view.topAnchor, constant: 96),
        ])
    }

    // MARK: - Playback

    private func play(url: URL, channelID: Int) {
        playbackGeneration += 1
        startupErrorAttempts = 0
        didStopForDismiss = false
        cancelStartupErrorRetry()
        sharedSession.resetForPlayback(channelID: channelID, url: url)
        startPlayback(url: url)
    }

    private func startPlayback(url: URL) {
        let generation = playbackGeneration
        hasStartedPlayback = false
        showLoading()

        NSLog("TunerGrid player opening stream attempt=%d url=%@", startupErrorAttempts + 1, url.absoluteString)
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  generation == self.playbackGeneration else { return }
            self.openMedia(url)
        }
    }

    private func openMedia(_ url: URL) {
        if mediaPlayer.media != nil {
            mediaPlayer.stop()
            mediaPlayer.media = nil
        }
        mediaPlayer.delegate = self
        mediaPlayer.drawable = videoView
        PlaybackAudioSession.activate()
        restoreAudioOutput()
        let media = VLCMedia(url: url)
        media.addOptions(VLCPlaybackConfiguration.mediaOptions())
        mediaPlayer.media = media
        mediaPlayer.play()
        DispatchQueue.main.async { [weak self] in
            self?.restoreAudioOutput()
        }
    }

    private func showLoading() {
        messageLabel.isHidden = true
        loadingIndicator.startAnimating()
    }

    private func hideOverlay(showStreamInfo: Bool = false) {
        loadingIndicator.stopAnimating()
        messageLabel.isHidden = true
        if showStreamInfo, showsStreamInfoHUD {
            scheduleStreamInfoDisplay(attempt: 0)
        }
    }

    // Retries up to 3 times with 1 s spacing — track info for live streams can lag
    private func scheduleStreamInfoDisplay(attempt: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self else { return }
            if self.displayStreamInfo() || attempt >= 2 { return }
            self.scheduleStreamInfoDisplay(attempt: attempt + 1)
        }
    }

    @discardableResult
    private func displayStreamInfo() -> Bool {
        let size = mediaPlayer.videoSize
        guard size.width > 0 else { return false }
        let resolution = StreamMetadataFormatter.resolutionLabel(for: size)
        let fps = StreamMetadataFormatter.fpsString(from: mediaPlayer.media)
        streamInfoHUD.show(resolution: resolution, fps: fps)
        return true
    }

    private func showMessage(_ message: String) {
        loadingIndicator.stopAnimating()
        messageLabel.text = message
        messageLabel.isHidden = false
    }

    private func scheduleStartupErrorRetry() {
        guard !hasStartedPlayback,
              startupErrorAttempts < VLCPlaybackConfiguration.maxStartupErrorRetries,
              channels.indices.contains(currentIndex),
              let url = urlForChannel(channels[currentIndex]) else {
            NSLog("TunerGrid player stream failed; no retries remaining")
            showMessage("Unable to play this stream.")
            return
        }

        startupErrorAttempts += 1
        let generation = playbackGeneration
        let delay = UInt64(startupErrorAttempts) * 1_000_000_000
        NSLog("TunerGrid player scheduling startup retry=%d delay=%llus", startupErrorAttempts, delay / 1_000_000_000)
        showLoading()

        startupErrorRetryTask?.cancel()
        startupErrorRetryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            await MainActor.run { [weak self] in
                guard let self,
                      !Task.isCancelled,
                      generation == self.playbackGeneration,
                      !self.hasStartedPlayback else { return }
                self.startPlayback(url: url)
            }
        }
    }

    private func cancelStartupErrorRetry() {
        startupErrorRetryTask?.cancel()
        startupErrorRetryTask = nil
    }

    private func deferGuideReturnDismiss() {
        guard !didStopForDismiss else { return }
        didStopForDismiss = true
        playbackGeneration += 1
        startupErrorAttempts = 0
        loadingIndicator.stopAnimating()
    }

    private func stopPlaybackForDismiss() {
        guard !didStopForDismiss else { return }
        didStopForDismiss = true
        playbackGeneration += 1
        startupErrorAttempts = 0
        sharedSession.prepareForGuideReturn()
        loadingIndicator.stopAnimating()
    }

    private func restoreAudioOutput() {
        mediaPlayer.audio?.isMuted = false
        mediaPlayer.audio?.volume = 100
    }

    private func notifyDismissIfNeeded() {
        guard !suppressDismissCallback else { return }
        guard !didNotifyDismiss, channels.indices.contains(currentIndex) else { return }
        didNotifyDismiss = true
        dismissPlayer(channels[currentIndex])
    }
}

// MARK: - VLCMediaPlayerDelegate

extension VLCPlayerViewController: VLCMediaPlayerDelegate {
    nonisolated func mediaPlayerStateChanged(_ aNotification: Notification) {
        Task { @MainActor [weak self] in
            guard let self, !self.didStopForDismiss else { return }
            switch self.mediaPlayer.state {
            case .opening, .buffering:
                self.restoreAudioOutput()
                if !self.hasStartedPlayback { self.showLoading() }
            case .playing:
                self.restoreAudioOutput()
                let isFirstPlay = !self.hasStartedPlayback
                if isFirstPlay {
                    NSLog("TunerGrid player playback started")
                }
                self.hasStartedPlayback = true
                self.cancelStartupErrorRetry()
                self.hideOverlay(showStreamInfo: isFirstPlay)
            case .paused:
                self.mediaPlayer.play()
            case .ended:
                self.showMessage("Playback ended")
            case .stopped:
                break
            case .error:
                NSLog("TunerGrid player VLC error hasStartedPlayback=%@", self.hasStartedPlayback ? "true" : "false")
                if self.hasStartedPlayback {
                    self.showMessage("Unable to play this stream.")
                } else {
                    self.scheduleStartupErrorRetry()
                }
            case .esAdded:
                break
            @unknown default:
                break
            }
        }
    }

    nonisolated func mediaPlayerTimeChanged(_ aNotification: Notification) {
        Task { @MainActor [weak self] in
            guard let self, !self.didStopForDismiss, self.mediaPlayer.isPlaying else { return }
            self.restoreAudioOutput()
            let isFirstPlay = !self.hasStartedPlayback
            self.hasStartedPlayback = true
            self.cancelStartupErrorRetry()
            self.hideOverlay(showStreamInfo: isFirstPlay)
        }
    }
}
