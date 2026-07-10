import GoogleCast
import SwiftUI
import UIKit
import MobileVLCKit

struct IOSPlayerView: UIViewControllerRepresentable {
    let channel: Channel
    let streamURL: URL
    let castManager: ChromecastManager
    let close: () -> Void

    func makeUIViewController(context: Context) -> IOSPlayerViewController {
        let viewController = IOSPlayerViewController(channel: channel, streamURL: streamURL, castManager: castManager, close: close)
        viewController.modalPresentationStyle = .fullScreen
        viewController.modalPresentationCapturesStatusBarAppearance = true
        return viewController
    }

    func updateUIViewController(_ viewController: IOSPlayerViewController, context: Context) {
        viewController.update(channel: channel, streamURL: streamURL)
    }
}

final class IOSPlayerViewController: UIViewController {
    private let mediaPlayer = VLCMediaPlayer()
    private let videoView = UIView()
    private let tapCatcherView = UIView()
    private let controlsOverlay = UIView()
    private let channelNumberLabel = UILabel()
    private let channelNameLabel = UILabel()
    private let closeButton = UIButton(type: .system)
    private let retryButton = UIButton(type: .system)
    private let activityIndicator = UIActivityIndicatorView(style: .large)
    private let messageLabel = UILabel()
    private let streamInfoHUD = IOSStreamInfoHUDView()
    private let remotePlaybackCard = IOSRemotePlaybackCardView()
    private let castButton = GCKUICastButton(frame: .zero)
    private var controlsHideTask: Task<Void, Never>?
    private var streamInfoDisplayTask: Task<Void, Never>?
    private let close: () -> Void
    private let castManager: ChromecastManager

    private var channel: Channel
    private var streamURL: URL
    private var playbackGeneration = 0
    private var hasStartedPlayback = false
    private var hasStartedInitialPlayback = false
    private var startupErrorAttempts = 0
    private var startupErrorRetryTask: Task<Void, Never>?
    private var startupWatchdogTask: Task<Void, Never>?
    private var streamProbeTask: Task<Void, Never>?
    private var loggedStartupStates = Set<Int>()

    init(channel: Channel, streamURL: URL, castManager: ChromecastManager, close: @escaping () -> Void) {
        self.channel = channel
        self.streamURL = streamURL
        self.castManager = castManager
        self.close = close
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var prefersStatusBarHidden: Bool { true }

    override var prefersHomeIndicatorAutoHidden: Bool { true }

    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }

    override func viewDidLoad() {
        super.viewDidLoad()
        configureView()
        configureOverlay()
        configureStatusViews()
        configureRemotePlayback()
        showControlsTemporarily()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !hasStartedInitialPlayback else { return }
        hasStartedInitialPlayback = true
        if castManager.isCasting {
            handleCastStateChange(isCasting: true, deviceName: castManager.deviceName)
        } else {
            startPlayback()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        cancelStartupErrorRetry()
        cancelStartupWatchdog()
        cancelStreamProbe()
        cancelControlsHide()
        cancelStreamInfoDisplay()
        castManager.onStateChange = nil
        castManager.onLoadError = nil
        stopPlayback()
    }

    func update(channel: Channel, streamURL: URL) {
        guard self.channel.id != channel.id || self.streamURL != streamURL else { return }
        self.channel = channel
        self.streamURL = streamURL
        updateChannelLabels()
        showControlsTemporarily()
        if castManager.isCasting {
            handleCastStateChange(isCasting: true, deviceName: castManager.deviceName)
        } else {
            startPlayback()
        }
    }

    private func configureRemotePlayback() {
        castManager.onStateChange = { [weak self] isCasting, deviceName in
            self?.handleCastStateChange(isCasting: isCasting, deviceName: deviceName)
        }
        castManager.onLoadError = { [weak self] message in
            guard let self else { return }
            remotePlaybackCard.configure(
                icon: "exclamationmark.triangle.fill",
                title: "Couldn't Cast Channel",
                subtitle: message,
                actionTitle: self.castManager.isCasting ? "Stop Casting" : nil,
                action: self.castManager.isCasting ? { [weak self] in
                    self?.stopCastingFromCard(deviceName: self?.castManager.deviceName)
                } : nil
            )
        }
    }

    private func handleCastStateChange(isCasting: Bool, deviceName: String?) {
        if isCasting {
            stopPlayback()
            castManager.cast(channel: channel, streamURL: streamURL)
            remotePlaybackCard.configure(
                icon: "tv.badge.wifi.fill",
                title: "Casting to \(deviceName ?? "Device")",
                subtitle: channel.name,
                actionTitle: "Stop Casting",
                action: { [weak self] in
                    self?.stopCastingFromCard(deviceName: deviceName)
                }
            )
            remotePlaybackCard.isHidden = false
            cancelControlsHide()
            setControlsVisible(true)
        } else {
            remotePlaybackCard.isHidden = true
            startPlayback()
        }
    }

    private func stopCastingFromCard(deviceName: String?) {
        remotePlaybackCard.configure(
            icon: "tv.slash.fill",
            title: "Stopping Cast",
            subtitle: deviceName,
            actionTitle: nil,
            action: nil
        )
        castManager.stopCasting()
    }

    private func configureView() {
        view.backgroundColor = .black
        view.isOpaque = true
        view.insetsLayoutMarginsFromSafeArea = false
        edgesForExtendedLayout = [.top, .bottom, .left, .right]
        extendedLayoutIncludesOpaqueBars = true

        videoView.translatesAutoresizingMaskIntoConstraints = false
        videoView.backgroundColor = .black
        videoView.isOpaque = true
        videoView.insetsLayoutMarginsFromSafeArea = false
        view.addSubview(videoView)

        tapCatcherView.translatesAutoresizingMaskIntoConstraints = false
        tapCatcherView.backgroundColor = .clear
        view.addSubview(tapCatcherView)

        NSLayoutConstraint.activate([
            videoView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            videoView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            videoView.topAnchor.constraint(equalTo: view.topAnchor),
            videoView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tapCatcherView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tapCatcherView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tapCatcherView.topAnchor.constraint(equalTo: view.topAnchor),
            tapCatcherView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        mediaPlayer.drawable = videoView
        mediaPlayer.delegate = self

        addToggleRecognizer(to: view)
        addToggleRecognizer(to: videoView)
        addToggleRecognizer(to: tapCatcherView)
    }

    private func configureOverlay() {
        controlsOverlay.translatesAutoresizingMaskIntoConstraints = false
        controlsOverlay.alpha = 0
        controlsOverlay.backgroundColor = .clear
        view.addSubview(controlsOverlay)
        addToggleRecognizer(to: controlsOverlay)

        let topScrim = makeScrimView(startPoint: CGPoint(x: 0.5, y: 0), endPoint: CGPoint(x: 0.5, y: 1))
        let bottomScrim = makeScrimView(startPoint: CGPoint(x: 0.5, y: 1), endPoint: CGPoint(x: 0.5, y: 0))
        controlsOverlay.addSubview(topScrim)
        controlsOverlay.addSubview(bottomScrim)

        let topBar = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterialDark))
        topBar.translatesAutoresizingMaskIntoConstraints = false
        topBar.layer.cornerRadius = 14
        topBar.clipsToBounds = true
        controlsOverlay.addSubview(topBar)

        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        closeButton.tintColor = .white
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        closeButton.accessibilityLabel = "Close Player"

        castButton.translatesAutoresizingMaskIntoConstraints = false
        castButton.tintColor = .white

        topBar.contentView.addSubview(castButton)
        topBar.contentView.addSubview(closeButton)

        let channelCard = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterialDark))
        channelCard.translatesAutoresizingMaskIntoConstraints = false
        channelCard.layer.cornerRadius = 18
        channelCard.clipsToBounds = true
        controlsOverlay.addSubview(channelCard)

        channelNumberLabel.translatesAutoresizingMaskIntoConstraints = false
        channelNumberLabel.textColor = UIColor(red: 0.176, green: 0.831, blue: 0.749, alpha: 1)
        channelNumberLabel.font = .systemFont(ofSize: 18, weight: .heavy)
        channelNumberLabel.adjustsFontForContentSizeCategory = true
        channelNumberLabel.setContentHuggingPriority(.required, for: .horizontal)

        let divider = UIView()
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.backgroundColor = UIColor(red: 0.176, green: 0.831, blue: 0.749, alpha: 0.8)

        channelNameLabel.translatesAutoresizingMaskIntoConstraints = false
        channelNameLabel.textColor = .white
        channelNameLabel.font = .preferredFont(forTextStyle: .title3)
        channelNameLabel.adjustsFontForContentSizeCategory = true
        channelNameLabel.numberOfLines = 2

        let channelStack = UIStackView(arrangedSubviews: [channelNumberLabel, divider, channelNameLabel])
        channelStack.translatesAutoresizingMaskIntoConstraints = false
        channelStack.axis = .horizontal
        channelStack.alignment = .center
        channelStack.spacing = 14
        channelCard.contentView.addSubview(channelStack)

        streamInfoHUD.translatesAutoresizingMaskIntoConstraints = false
        streamInfoHUD.alpha = 0
        controlsOverlay.addSubview(streamInfoHUD)

        updateChannelLabels()

        NSLayoutConstraint.activate([
            controlsOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            controlsOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            controlsOverlay.topAnchor.constraint(equalTo: view.topAnchor),
            controlsOverlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            topScrim.leadingAnchor.constraint(equalTo: controlsOverlay.leadingAnchor),
            topScrim.trailingAnchor.constraint(equalTo: controlsOverlay.trailingAnchor),
            topScrim.topAnchor.constraint(equalTo: controlsOverlay.topAnchor),
            topScrim.heightAnchor.constraint(equalTo: controlsOverlay.heightAnchor, multiplier: 0.32),

            bottomScrim.leadingAnchor.constraint(equalTo: controlsOverlay.leadingAnchor),
            bottomScrim.trailingAnchor.constraint(equalTo: controlsOverlay.trailingAnchor),
            bottomScrim.bottomAnchor.constraint(equalTo: controlsOverlay.bottomAnchor),
            bottomScrim.heightAnchor.constraint(equalTo: controlsOverlay.heightAnchor, multiplier: 0.36),

            topBar.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 14),
            topBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -14),
            topBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),

            castButton.leadingAnchor.constraint(equalTo: topBar.contentView.leadingAnchor, constant: 14),
            castButton.topAnchor.constraint(equalTo: topBar.contentView.topAnchor, constant: 10),
            castButton.bottomAnchor.constraint(equalTo: topBar.contentView.bottomAnchor, constant: -10),
            castButton.widthAnchor.constraint(equalToConstant: 28),
            castButton.heightAnchor.constraint(equalToConstant: 28),

            closeButton.leadingAnchor.constraint(equalTo: castButton.trailingAnchor, constant: 12),
            closeButton.trailingAnchor.constraint(equalTo: topBar.contentView.trailingAnchor, constant: -8),
            closeButton.centerYAnchor.constraint(equalTo: castButton.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 40),
            closeButton.heightAnchor.constraint(equalToConstant: 40),

            channelCard.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            channelCard.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            channelCard.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -18),

            channelStack.leadingAnchor.constraint(equalTo: channelCard.contentView.leadingAnchor, constant: 16),
            channelStack.trailingAnchor.constraint(equalTo: channelCard.contentView.trailingAnchor, constant: -16),
            channelStack.topAnchor.constraint(equalTo: channelCard.contentView.topAnchor, constant: 14),
            channelStack.bottomAnchor.constraint(equalTo: channelCard.contentView.bottomAnchor, constant: -14),
            divider.widthAnchor.constraint(equalToConstant: 2),
            divider.heightAnchor.constraint(equalTo: channelStack.heightAnchor, multiplier: 0.55),

            streamInfoHUD.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            streamInfoHUD.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 12)
        ])
    }

    private func addToggleRecognizer(to targetView: UIView) {
        let tapRecognizer = UITapGestureRecognizer(target: self, action: #selector(toggleControls))
        tapRecognizer.cancelsTouchesInView = false
        targetView.addGestureRecognizer(tapRecognizer)
    }

    private func configureStatusViews() {
        activityIndicator.translatesAutoresizingMaskIntoConstraints = false
        activityIndicator.color = .white
        activityIndicator.hidesWhenStopped = true

        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        messageLabel.textColor = .white
        messageLabel.font = .preferredFont(forTextStyle: .headline)
        messageLabel.adjustsFontForContentSizeCategory = true
        messageLabel.numberOfLines = 0
        messageLabel.textAlignment = .center
        messageLabel.isHidden = true

        retryButton.translatesAutoresizingMaskIntoConstraints = false
        retryButton.configuration = .filled()
        retryButton.configuration?.title = "Retry"
        retryButton.configuration?.image = UIImage(systemName: "arrow.clockwise")
        retryButton.configuration?.imagePadding = 8
        retryButton.tintColor = UIColor(red: 0.176, green: 0.831, blue: 0.749, alpha: 1)
        retryButton.isHidden = true
        retryButton.addTarget(self, action: #selector(retryTapped), for: .touchUpInside)

        remotePlaybackCard.translatesAutoresizingMaskIntoConstraints = false
        remotePlaybackCard.isHidden = true

        view.addSubview(activityIndicator)
        view.addSubview(messageLabel)
        view.addSubview(retryButton)
        view.addSubview(remotePlaybackCard)

        NSLayoutConstraint.activate([
            remotePlaybackCard.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            remotePlaybackCard.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            remotePlaybackCard.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, multiplier: 0.78),
            remotePlaybackCard.widthAnchor.constraint(greaterThanOrEqualToConstant: 230),

            activityIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            activityIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            messageLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 28),
            messageLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -28),
            messageLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            messageLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            retryButton.topAnchor.constraint(equalTo: messageLabel.bottomAnchor, constant: 18),
            retryButton.centerXAnchor.constraint(equalTo: view.centerXAnchor)
        ])
    }

    private func startPlayback() {
        playbackGeneration += 1
        startupErrorAttempts = 0
        hasStartedPlayback = false
        loggedStartupStates.removeAll()
        cancelStartupErrorRetry()
        cancelStartupWatchdog()
        cancelStreamProbe()
        startPlaybackAttempt(url: streamURL, generation: playbackGeneration)
    }

    private func startPlaybackAttempt(url: URL, generation: Int) {
        showLoading()
        NSLog(
            "TunerGrid iOS player preflighting stream attempt=%d channel=%@ id=%d url=%@",
            startupErrorAttempts + 1,
            channel.name,
            channel.id,
            url.absoluteString
        )

        streamProbeTask?.cancel()
        streamProbeTask = Task { [weak self] in
            let result = await Self.probe(url)
            await MainActor.run { [weak self] in
                guard let self,
                      !Task.isCancelled,
                      generation == self.playbackGeneration,
                      !self.hasStartedPlayback else { return }

                switch result {
                case let .success(statusCode, elapsed):
                    NSLog(
                        "TunerGrid iOS stream preflight response status=%d elapsed=%.2fs channel=%@ id=%d",
                        statusCode,
                        elapsed,
                        self.channel.name,
                        self.channel.id
                    )
                    guard statusCode < 400 else {
                        self.showMessage("Stream unavailable (HTTP \(statusCode)).")
                        return
                    }
                    self.openMediaAfterPreflight(url, generation: generation)
                case let .failure(error, elapsed):
                    NSLog(
                        "TunerGrid iOS stream preflight failed elapsed=%.2fs channel=%@ id=%d error=%@",
                        elapsed,
                        self.channel.name,
                        self.channel.id,
                        String(describing: error)
                    )
                    self.openMediaAfterPreflight(url, generation: generation)
                }
            }
        }
    }

    private func openMediaAfterPreflight(_ url: URL, generation: Int) {
        loggedStartupStates.removeAll()
        scheduleStartupWatchdog(url: url, generation: generation)
        NSLog(
            "TunerGrid iOS player opening stream attempt=%d channel=%@ id=%d url=%@",
            startupErrorAttempts + 1,
            channel.name,
            channel.id,
            url.absoluteString
        )
        openMedia(url)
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

    private func stopPlayback() {
        playbackGeneration += 1
        loggedStartupStates.removeAll()
        cancelStartupErrorRetry()
        cancelStartupWatchdog()
        cancelStreamProbe()
        mediaPlayer.stop()
        mediaPlayer.media = nil
    }

    private func showLoading() {
        messageLabel.isHidden = true
        retryButton.isHidden = true
        activityIndicator.startAnimating()
    }

    private func hideStatus(showStreamInfo: Bool = false) {
        activityIndicator.stopAnimating()
        messageLabel.isHidden = true
        retryButton.isHidden = true
        if showStreamInfo {
            scheduleStreamInfoDisplay(attempt: 0)
        }
    }

    private func showMessage(_ message: String) {
        activityIndicator.stopAnimating()
        messageLabel.text = message
        messageLabel.isHidden = false
        retryButton.isHidden = false
        showControlsTemporarily()
    }

    private func scheduleStartupErrorRetry() {
        cancelStartupWatchdog()
        guard !hasStartedPlayback,
              startupErrorAttempts < VLCPlaybackConfiguration.maxStartupErrorRetries else {
            showMessage("Unable to play this stream.")
            return
        }

        startupErrorAttempts += 1
        let generation = playbackGeneration
        let url = streamURL
        let delay = UInt64(startupErrorAttempts) * 1_000_000_000
        NSLog(
            "TunerGrid iOS player scheduling startup retry=%d delay=%llus channel=%@ id=%d",
            startupErrorAttempts,
            delay / 1_000_000_000,
            channel.name,
            channel.id
        )
        showLoading()

        startupErrorRetryTask?.cancel()
        startupErrorRetryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            await MainActor.run { [weak self] in
                guard let self,
                      !Task.isCancelled,
                      generation == self.playbackGeneration,
                      !self.hasStartedPlayback else { return }
                self.startPlaybackAttempt(url: url, generation: generation)
            }
        }
    }

    private func scheduleStartupWatchdog(url: URL, generation: Int) {
        cancelStartupWatchdog()
        startupWatchdogTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: VLCPlaybackConfiguration.startupTimeoutNanoseconds)
            await MainActor.run { [weak self] in
                guard let self,
                      !Task.isCancelled,
                      generation == self.playbackGeneration,
                      !self.hasStartedPlayback else { return }

                NSLog(
                    "TunerGrid iOS player startup stalled state=%@ channel=%@ id=%d url=%@",
                    String(describing: self.mediaPlayer.state),
                    self.channel.name,
                    self.channel.id,
                    url.absoluteString
                )
                self.probeStream(url, generation: generation, reason: "startup-stall")
                self.mediaPlayer.stop()
                self.mediaPlayer.media = nil
                self.scheduleStartupErrorRetry()
            }
        }
    }

    private func cancelStartupWatchdog() {
        startupWatchdogTask?.cancel()
        startupWatchdogTask = nil
    }

    private func cancelStartupErrorRetry() {
        startupErrorRetryTask?.cancel()
        startupErrorRetryTask = nil
    }

    private func probeStream(_ url: URL, generation: Int, reason: String) {
        streamProbeTask?.cancel()
        streamProbeTask = Task { [weak self] in
            let result = await Self.probe(url)
            switch result {
            case let .success(statusCode, elapsed):
                await MainActor.run { [weak self] in
                    guard let self,
                          generation == self.playbackGeneration else { return }
                    NSLog(
                        "TunerGrid iOS stream probe response reason=%@ status=%d elapsed=%.2fs channel=%@ id=%d",
                        reason,
                        statusCode,
                        elapsed,
                        self.channel.name,
                        self.channel.id
                    )
                }
            case let .failure(error, elapsed):
                await MainActor.run { [weak self] in
                    guard let self,
                          generation == self.playbackGeneration else { return }
                    NSLog(
                        "TunerGrid iOS stream probe failed reason=%@ elapsed=%.2fs channel=%@ id=%d error=%@",
                        reason,
                        elapsed,
                        self.channel.name,
                        self.channel.id,
                        String(describing: error)
                    )
                }
            }
        }
    }

    private static func probe(_ url: URL) async -> StreamProbeResult {
        var request = URLRequest(url: url)
        request.timeoutInterval = VLCPlaybackConfiguration.streamProbeTimeout
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        request.setValue("TunerGrid-iOS", forHTTPHeaderField: "User-Agent")

        let startedAt = Date()
        do {
            let (_, response) = try await URLSession.shared.bytes(for: request)
            let elapsed = Date().timeIntervalSince(startedAt)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
            return .success(statusCode: statusCode, elapsed: elapsed)
        } catch {
            let elapsed = Date().timeIntervalSince(startedAt)
            return .failure(error: error, elapsed: elapsed)
        }
    }

    private func cancelStreamProbe() {
        streamProbeTask?.cancel()
        streamProbeTask = nil
    }

    private func scheduleStreamInfoDisplay(attempt: Int) {
        streamInfoDisplayTask?.cancel()
        streamInfoDisplayTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled else { return }
                if self.displayStreamInfo() || attempt >= 3 { return }
                self.scheduleStreamInfoDisplay(attempt: attempt + 1)
            }
        }
    }

    @discardableResult
    private func displayStreamInfo() -> Bool {
        let size = mediaPlayer.videoSize
        guard size.width > 0 else { return false }
        let resolution = StreamMetadataFormatter.resolutionLabel(for: size)
        let fps = StreamMetadataFormatter.fpsString(from: mediaPlayer.media)
        streamInfoHUD.show(resolution: resolution, fps: fps)
        showControlsTemporarily()
        return true
    }

    private func cancelStreamInfoDisplay() {
        streamInfoDisplayTask?.cancel()
        streamInfoDisplayTask = nil
    }

    private func restoreAudioOutput() {
        mediaPlayer.audio?.isMuted = false
        mediaPlayer.audio?.volume = 100
    }

    private func updateChannelLabels() {
        channelNameLabel.text = channel.name
        if let number = channel.channelNumber {
            channelNumberLabel.text = "CH \(IOSChannelNumberFormatting.label(number))"
            channelNumberLabel.isHidden = false
        } else {
            channelNumberLabel.isHidden = true
        }
    }

    private func makeScrimView(startPoint: CGPoint, endPoint: CGPoint) -> IOSGradientView {
        let view = IOSGradientView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.isUserInteractionEnabled = false
        view.gradientLayer.startPoint = startPoint
        view.gradientLayer.endPoint = endPoint
        view.gradientLayer.colors = [
            UIColor.black.withAlphaComponent(0.72).cgColor,
            UIColor.black.withAlphaComponent(0).cgColor
        ]
        return view
    }

    private func showControlsTemporarily() {
        setControlsVisible(true)
        controlsHideTask?.cancel()
        controlsHideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled, self.messageLabel.isHidden else { return }
                self.setControlsVisible(false)
            }
        }
    }

    private func setControlsVisible(_ visible: Bool) {
        UIView.animate(withDuration: 0.18) {
            self.controlsOverlay.alpha = visible ? 1 : 0
        }
    }

    private func cancelControlsHide() {
        controlsHideTask?.cancel()
        controlsHideTask = nil
    }

    @objc private func toggleControls() {
        if controlsOverlay.alpha > 0.5 {
            cancelControlsHide()
            setControlsVisible(false)
        } else {
            showControlsTemporarily()
        }
    }

    @objc private func closeTapped() {
        close()
    }

    @objc private func retryTapped() {
        startPlayback()
    }
}

extension IOSPlayerViewController: VLCMediaPlayerDelegate {
    nonisolated func mediaPlayerStateChanged(_ aNotification: Notification) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            switch self.mediaPlayer.state {
            case .opening, .buffering:
                let stateValue = self.mediaPlayer.state.rawValue
                if !self.hasStartedPlayback, !self.loggedStartupStates.contains(stateValue) {
                    self.loggedStartupStates.insert(stateValue)
                    NSLog("TunerGrid iOS player state=%@ channel=%@ id=%d", String(describing: self.mediaPlayer.state), self.channel.name, self.channel.id)
                }
                self.restoreAudioOutput()
                if !self.hasStartedPlayback {
                    self.showLoading()
                }
            case .playing:
                if !self.hasStartedPlayback {
                    NSLog("TunerGrid iOS player playback started channel=%@ id=%d", self.channel.name, self.channel.id)
                }
                self.restoreAudioOutput()
                let isFirstPlay = !self.hasStartedPlayback
                self.hasStartedPlayback = true
                self.cancelStartupErrorRetry()
                self.cancelStartupWatchdog()
                self.cancelStreamProbe()
                self.hideStatus(showStreamInfo: isFirstPlay)
            case .paused:
                self.mediaPlayer.play()
            case .ended:
                self.showMessage("Playback ended")
            case .stopped:
                break
            case .error:
                self.cancelStartupWatchdog()
                NSLog("TunerGrid iOS player VLC error hasStartedPlayback=%@ channel=%@ id=%d url=%@", self.hasStartedPlayback ? "true" : "false", self.channel.name, self.channel.id, self.streamURL.absoluteString)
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
            guard let self, self.mediaPlayer.isPlaying else { return }
            self.restoreAudioOutput()
            let isFirstPlay = !self.hasStartedPlayback
            self.hasStartedPlayback = true
            self.cancelStartupErrorRetry()
            self.cancelStartupWatchdog()
            self.cancelStreamProbe()
            self.hideStatus(showStreamInfo: isFirstPlay)
        }
    }
}

private enum StreamProbeResult {
    case success(statusCode: Int, elapsed: TimeInterval)
    case failure(error: Error, elapsed: TimeInterval)
}

private final class IOSGradientView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }

    var gradientLayer: CAGradientLayer {
        layer as! CAGradientLayer
    }
}

private final class IOSStreamInfoHUDView: UIView {
    private let resolutionLabel = UILabel()
    private let fpsLabel = UILabel()
    private var hideTask: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)

        backgroundColor = UIColor.black.withAlphaComponent(0.62)
        layer.cornerRadius = 14
        layer.masksToBounds = true

        resolutionLabel.font = .systemFont(ofSize: 20, weight: .heavy)
        resolutionLabel.textColor = UIColor(red: 0.176, green: 0.831, blue: 0.749, alpha: 1)
        resolutionLabel.textAlignment = .center

        fpsLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        fpsLabel.textColor = UIColor.white.withAlphaComponent(0.75)
        fpsLabel.textAlignment = .center

        let stack = UIStackView(arrangedSubviews: [resolutionLabel, fpsLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(resolution: String, fps: String?) {
        resolutionLabel.text = resolution
        fpsLabel.text = fps
        fpsLabel.isHidden = fps == nil
        hideTask?.cancel()

        UIView.animate(withDuration: 0.18) {
            self.alpha = 1
        }

        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled else { return }
                UIView.animate(withDuration: 0.22) {
                    self.alpha = 0
                }
            }
        }
    }
}

private final class IOSRemotePlaybackCardView: UIView {
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let actionButton = UIButton(type: .system)
    private var action: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)

        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterialDark))
        blur.translatesAutoresizingMaskIntoConstraints = false
        blur.layer.cornerRadius = 20
        blur.clipsToBounds = true
        addSubview(blur)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.tintColor = UIColor(red: 0.176, green: 0.831, blue: 0.749, alpha: 1)
        iconView.contentMode = .scaleAspectFit
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 36, weight: .medium)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.textColor = .white
        titleLabel.font = .preferredFont(forTextStyle: .title3).withWeight(.bold)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 1

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.textColor = UIColor.white.withAlphaComponent(0.7)
        subtitleLabel.font = .preferredFont(forTextStyle: .subheadline)
        subtitleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.textAlignment = .center
        subtitleLabel.numberOfLines = 2

        actionButton.translatesAutoresizingMaskIntoConstraints = false
        actionButton.configuration = .filled()
        actionButton.configuration?.image = UIImage(systemName: "stop.circle.fill")
        actionButton.configuration?.imagePadding = 8
        actionButton.tintColor = UIColor(red: 0.176, green: 0.831, blue: 0.749, alpha: 1)
        actionButton.isHidden = true
        actionButton.addTarget(self, action: #selector(actionTapped), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [iconView, titleLabel, subtitleLabel, actionButton])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 10
        blur.contentView.addSubview(stack)

        NSLayoutConstraint.activate([
            blur.leadingAnchor.constraint(equalTo: leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: trailingAnchor),
            blur.topAnchor.constraint(equalTo: topAnchor),
            blur.bottomAnchor.constraint(equalTo: bottomAnchor),

            iconView.widthAnchor.constraint(equalToConstant: 44),
            iconView.heightAnchor.constraint(equalToConstant: 44),

            stack.topAnchor.constraint(equalTo: blur.contentView.topAnchor, constant: 30),
            stack.bottomAnchor.constraint(equalTo: blur.contentView.bottomAnchor, constant: -30),
            stack.leadingAnchor.constraint(equalTo: blur.contentView.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: blur.contentView.trailingAnchor, constant: -28)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(icon: String, title: String, subtitle: String?, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        iconView.image = UIImage(systemName: icon)
        titleLabel.text = title
        subtitleLabel.text = subtitle
        subtitleLabel.isHidden = subtitle == nil
        self.action = action
        actionButton.configuration?.title = actionTitle
        actionButton.isHidden = actionTitle == nil
        actionButton.isEnabled = action != nil
    }

    @objc private func actionTapped() {
        action?()
    }
}

private extension UIFont {
    func withWeight(_ weight: UIFont.Weight) -> UIFont {
        let descriptor = fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]])
        return UIFont(descriptor: descriptor, size: pointSize)
    }
}

private enum IOSChannelNumberFormatting {
    static func label(_ number: Double) -> String {
        number == number.rounded() ? "\(Int(number))" : String(format: "%.1f", number)
    }
}
