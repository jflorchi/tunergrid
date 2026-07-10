import SwiftUI
import UIKit

// MARK: - Playback

private struct PlaybackRequest: Identifiable {
    let channelIndex: Int
    let channel: Channel
    var id: Int { channel.id }
}

private struct ProgramFocusTarget: Hashable {
    let channelID: Channel.ID
    let slotID: TimeInterval
}

@MainActor
private enum ChannelLogoCache {
    private static let memCache: NSCache<NSURL, UIImage> = {
        let c = NSCache<NSURL, UIImage>()
        c.totalCostLimit = 50 * 1024 * 1024
        c.countLimit = 300
        return c
    }()
    private static var inFlight: [NSURL: Task<UIImage?, Never>] = [:]

    // MARK: - Disk cache (nonisolated so it can be used from detached tasks)

    private nonisolated static let diskDir: URL = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        // v2: v1 entries written by older builds can contain raw server bytes,
        // which the device's hardware decoder rejects ("-17102" log spam).
        let dir = caches.appending(path: "ChannelLogos-v2", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: caches.appending(path: "ChannelLogos", directoryHint: .isDirectory))
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private nonisolated static func diskFile(for url: URL) -> URL {
        // FNV-1a 64-bit hash — stable across launches unlike Swift's hashValue
        var h: UInt64 = 14_695_981_039_346_656_037
        for byte in url.absoluteString.utf8 {
            h ^= UInt64(byte)
            h = h &* 1_099_511_628_211
        }
        return diskDir.appending(path: String(format: "%016llx.png", h))
    }

    private nonisolated static let diskTTL: TimeInterval = 7 * 24 * 3600

    private nonisolated static func readDisk(url: URL) -> Data? {
        let file = diskFile(for: url)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
              let modified = attrs[.modificationDate] as? Date,
              Date().timeIntervalSince(modified) < diskTTL else { return nil }
        return try? Data(contentsOf: file)
    }

    private nonisolated static func writeDisk(data: Data, url: URL) {
        try? data.write(to: diskFile(for: url), options: .atomic)
    }

    // Decode failure means a corrupt or legacy-format entry: evict it so the
    // caller falls through to a fresh network fetch. Never return an image
    // that hasn't been fully decoded — lazy decode at render time is what
    // produces the hardware decoder's "-17102" errors on device.
    private nonisolated static func decodedDiskImage(url: URL) -> UIImage? {
        guard let data = readDisk(url: url) else { return nil }
        guard let raw = UIImage(data: data), let decoded = raw.preparingForDisplay() else {
            try? FileManager.default.removeItem(at: diskFile(for: url))
            return nil
        }
        return decoded
    }

    // MARK: - Public API

    static func cachedImage(for url: URL) -> UIImage? {
        memCache.object(forKey: url as NSURL)
    }

    static func image(for url: URL, token: String?) async -> UIImage? {
        if let image = cachedImage(for: url) { return image }

        let key = url as NSURL
        if let task = inFlight[key] { return await task.value }

        let task = Task<UIImage?, Never> {
            // 1. Disk cache — read + decode in one hop off main; stored files
            // are already thumbnail-sized, so no re-thumbnailing needed.
            if let cached = await Task.detached(priority: .userInitiated, operation: {
                decodedDiskImage(url: url)
            }).value {
                return cached
            }

            // 2. Network fetch
            var request = URLRequest(url: url)
            if let token, !token.isEmpty {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  Self.isSuccessful(response),
                  !Task.isCancelled,
                  let raw = UIImage(data: data) else { return nil }

            // Undecodable server image: show the monogram rather than caching
            // a lazily-decoded original that spams decoder errors at render.
            guard let thumb = await Task.detached(priority: .userInitiated, operation: {
                raw.preparingThumbnail(of: CGSize(width: 320, height: 164))
            }).value else { return nil }

            // 3. Persist to disk (encode + write off main, fire-and-forget)
            Task.detached(priority: .utility) {
                if let pngData = thumb.pngData() {
                    writeDisk(data: pngData, url: url)
                }
            }

            return thumb
        }
        inFlight[key] = task

        let image = await task.value
        inFlight[key] = nil
        if let image {
            let cost = Int(image.size.width * image.scale * image.size.height * image.scale) * 4
            memCache.setObject(image, forKey: key, cost: cost)
        }
        return image
    }

    static func prefetch(_ urls: [URL], token: String?) {
        for url in urls where cachedImage(for: url) == nil {
            Task { _ = await image(for: url, token: token) }
        }
    }

    // Bulk-load disk-cached logos in a single background hop. Per-cell tasks
    // each pay a main-actor round trip, which starves logo loads for seconds
    // while the guide build occupies the main thread at launch.
    static func warmFromDisk(_ urls: [URL]) async {
        let missing = urls.filter { cachedImage(for: $0) == nil }
        guard !missing.isEmpty else { return }
        let loaded = await Task.detached(priority: .userInitiated) { () -> [(URL, UIImage)] in
            missing.compactMap { url in
                decodedDiskImage(url: url).map { (url, $0) }
            }
        }.value
        for (url, image) in loaded {
            let cost = Int(image.size.width * image.scale * image.size.height * image.scale) * 4
            memCache.setObject(image, forKey: url as NSURL, cost: cost)
        }
    }

    private static func isSuccessful(_ response: URLResponse) -> Bool {
        guard let statusCode = (response as? HTTPURLResponse)?.statusCode else { return true }
        return 200..<300 ~= statusCode
    }
}

// MARK: - EPGGuideView

struct EPGGuideView: View {
    let refreshID: UUID

    @Environment(AuthManager.self) private var authManager
    @State private var guideModel = EPGGuideViewModel()
    @State private var now                = Date()
    @State private var playback:          PlaybackRequest?
    @State private var focusedChannelID:   Channel.ID?
    @State private var dismissedChannelID: Channel.ID?
    @State private var lastWatchedChannel: Channel?
    @State private var restoreFocusTarget: ProgramFocusTarget?
    @State private var visibleGuideRowBounds: Range<Int> = 0..<0
    @State private var guideFocusTime: Date?
    @State private var preservingVerticalFocusTime = false
    @State private var isGuideSettling = true
    @FocusState private var focusedProgramTarget: ProgramFocusTarget?

    private let client = DispatcharrClient()
    private let ticker = Timer.publish(every: 30, on: .main, in: .common).autoconnect()
    // Mounted rows × 14 slots each is the dominant cost of the initial build
    // and every focus-engine update on device — keep the window tight.
    private let guideRowWindowSize = 12
    private let guideRowWindowEdgeBuffer = 4

    private var windowStart: Date {
        EPGSchedule.windowStart(for: now)
    }
    private var windowEnd: Date {
        windowStart.addingTimeInterval(Double(TV.totalSlots) * 30 * 60)
    }
    private var guideContentWidth: CGFloat {
        CGFloat(TV.totalSlots) * TV.slotW
    }
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                TV.bg.ignoresSafeArea()
                if guideModel.isLoading && guideModel.channels.isEmpty {
                    LoadingView()
                } else if let error = guideModel.errorMessage, guideModel.channels.isEmpty {
                    ErrorView(message: error) { Task { await load() } }
                } else {
                    // Stays mounted while the player is up: rebuilding the guide
                    // from scratch stalls the main thread for seconds on device,
                    // which keeps the last video frame and audio alive on dismiss.
                    guideLayout
                        .opacity(playback == nil ? 1 : 0)
                        .disabled(playback != nil)
                }
                if let playback {
                    fullScreenPlayer(for: playback, in: proxy.size)
                }
                // Covers the guide while the initial build + focus pass stall
                // the main thread; the spinner animates on the render server,
                // so it keeps moving even while main is blocked.
                if isGuideSettling {
                    ZStack {
                        TV.bg.ignoresSafeArea()
                        LoadingView()
                    }
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea()
        .task { await load() }
        .onReceive(ticker) { tick in
            guard playback == nil else { return }
            now = tick
        }
        .onChange(of: windowStart) { _, _ in
            Task { await load() }
        }
        .onChange(of: refreshID) { _, _ in
            Task { await load() }
        }
        .onChange(of: focusedProgramTarget) { _, target in
            handleProgramFocusChange(target)
        }
        .onChange(of: guideModel.guideRows.isEmpty) { _, isEmpty in
            // Focus as soon as rows render (possibly from the disk cache) —
            // load() doesn't return until the network refresh completes, and
            // the remote feels dead until something is focused.
            guard !isEmpty else { return }
            ensureVisibleGuideWindow(channelID: focusedChannelID ?? lastWatchedChannel?.id, force: true)
            setInitialGuideFocusIfNeeded(rows: guideModel.guideRows)
            settleLoadingOverlay()
        }
        .onChange(of: guideModel.isLoading) { _, isLoading in
            // No rows are coming (error / empty server): don't strand the overlay.
            if !isLoading, guideModel.guideRows.isEmpty {
                isGuideSettling = false
            }
        }
        .onChange(of: playback?.id) { _, id in
            if id == nil {
                PlayerView.logGuideReturnEvent("guide observed playback nil")
                now = Date()
            }
        }
    }

    private func fullScreenPlayer(for req: PlaybackRequest, in size: CGSize) -> some View {
        let serverURL = authManager.serverURL
        return PlayerView(
            channels:      guideModel.channels,
            initialIndex:  req.channelIndex,
            urlForChannel: { ch in
                guard let serverURL else { return nil }
                return client.tsStreamURL(channel: ch, serverURL: serverURL)
            },
            onChannelChange: { channel in
                lastWatchedChannel = channel
                if let idx = guideModel.channels.firstIndex(where: { $0.id == channel.id }),
                   playback?.channel.id != channel.id {
                    playback = PlaybackRequest(channelIndex: idx, channel: channel)
                }
            },
            onDismiss: { channel in
                lastWatchedChannel = channel
            },
            onBackToGuide: { channel in
                returnToGuide(from: channel)
            },
            interceptMenuForGuide: true,
            preservePlaybackOnDismiss: false,
            allowsChannelNavigation: true
        )
        .frame(width: size.width, height: size.height)
        .background(.black)
        .ignoresSafeArea()
    }

    // MARK: - Guide layout

    private var guideLayout: some View {
        GeometryReader { proxy in
            let topHeight = max(proxy.size.height * 0.38, 1)
            let guideHeight = max(proxy.size.height - topHeight, 1)
            VStack(spacing: 0) {
                topPane(height: topHeight)
                guideContent(in: CGSize(width: proxy.size.width, height: guideHeight))
            }
        }
        .ignoresSafeArea()
    }

    private func guideContent(in size: CGSize) -> some View {
        let visibleRows = visibleGuideRows
        let topSpacerHeight = guideTopSpacerHeight(for: visibleRows)
        let bottomSpacerHeight = guideBottomSpacerHeight(for: visibleRows)

        return VStack(spacing: 0) {
            ScrollViewReader { vertProxy in
                ScrollView(.vertical, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 0) {
                        VStack(spacing: 0) {
                            Color.clear.frame(width: TV.railW, height: TV.timeH)
                            if topSpacerHeight > 0 {
                                Color.clear.frame(height: topSpacerHeight)
                            }
                            ForEach(visibleRows) { row in
                                ChannelRailCell(channel: row.channel, focused: focusedChannelID == row.channel.id)
                                    .equatable()
                                    .frame(width: TV.railW, height: TV.rowH)
                                    .id(row.channel.id)
                                TV.line2.frame(height: 1)
                            }
                            if bottomSpacerHeight > 0 {
                                Color.clear.frame(height: bottomSpacerHeight)
                            }
                        }
                        .frame(width: TV.railW)

                        ScrollView(.horizontal, showsIndicators: false) {
                            VStack(spacing: 0) {
                                timelineHeader
                                if topSpacerHeight > 0 {
                                    Color.clear.frame(height: topSpacerHeight)
                                }
                                ForEach(visibleRows) { row in
                                    EPGProgramRow(
                                        channelID: row.channel.id,
                                        slots: row.slots,
                                        now: now,
                                        onTune: { tune(row.channel) },
                                        isRowFocused: focusedChannelID == row.channel.id,
                                        focusedProgramTarget: $focusedProgramTarget
                                    )
                                    .equatable()
                                    TV.line2.frame(height: 1)
                                }
                                if bottomSpacerHeight > 0 {
                                    Color.clear.frame(height: bottomSpacerHeight)
                                }
                            }
                            .frame(width: guideContentWidth, alignment: .leading)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, TV.guideBottomPadding)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .onChange(of: dismissedChannelID) { _, id in
                    guard let id else { return }
                    vertProxy.scrollTo(id, anchor: .center)
                    let target = restoreFocusTarget
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        focusedProgramTarget = target
                        restoreFocusTarget = nil
                    }
                    dismissedChannelID = nil
                }
            }
        }
        .frame(
            width: max(size.width - TV.screenInset * 2, 1),
            height: max(size.height - TV.verticalInset, 1)
        )
        .padding(.horizontal, TV.screenInset)
        .padding(.bottom, TV.verticalInset)
        .clipped()
        .task(id: visibleRows.startIndex) {
            prefetchLogos(for: visibleRows)
        }
    }

    private func topPane(height: CGFloat) -> some View {
        let contentHeight: CGFloat = 372
        return epgDetailPane
            .frame(maxWidth: .infinity, minHeight: contentHeight, maxHeight: contentHeight, alignment: .topLeading)
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .padding(.horizontal, TV.screenInset)
        .padding(.top, TV.verticalInset)
        .padding(.bottom, 16)
    }

    private var epgDetailPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            topBar
            Text(currentFocusedSlot?.title ?? "No Program Selected")
                .font(.system(size: 48, weight: .bold))
                .foregroundStyle(TV.ink)
                .lineLimit(2)
            Text(currentFocusedTimeRange)
                .font(.system(size: 24, design: .monospaced))
                .foregroundStyle(TV.ink3)
            Text(currentFocusedDescription)
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(TV.ink2)
                .lineSpacing(8)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(44)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private var topBar: some View {
        HStack {
            HStack(spacing: 12) {
                Image("AppLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 78, height: 78)
                (Text("Tuner").foregroundStyle(TV.ink)
                 + Text("Grid").foregroundStyle(TV.accent))
                    .font(.system(size: 44, weight: .bold))
            }
            Spacer()
            Text(now, style: .time)
                .font(.system(size: 30, design: .monospaced))
                .foregroundStyle(TV.ink3)
        }
        .padding(.horizontal, 0)
        .frame(height: TV.topBarH)
    }

    private var timelineHeader: some View {
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(0 ..< TV.totalSlots / 2, id: \.self) { i in
                    Text(EPGTimeFormatting.headerFormatter.string(from: windowStart.addingTimeInterval(Double(i * 2) * 30 * 60)))
                        .font(.system(size: 24, design: .monospaced))
                        .foregroundStyle(TV.ink3)
                        .frame(width: TV.slotW * 2, height: TV.timeH, alignment: .leading)
                        .padding(.leading, 22)
                }
            }
        }
        .frame(minWidth: guideContentWidth, maxWidth: .infinity, alignment: .leading)
        .background(TV.bg)
    }

    // MARK: - Actions

    private func tune(_ channel: Channel) {
        guard let idx = guideModel.channels.firstIndex(where: { $0.id == channel.id }) else { return }
        playback = PlaybackRequest(channelIndex: idx, channel: channel)
    }

    private func focusGuide(on channel: Channel) {
        focusedChannelID = channel.id
        ensureVisibleGuideWindow(channelID: channel.id, force: true)
        restoreFocusTarget = focusTarget(for: channel)
        dismissedChannelID = nil
        DispatchQueue.main.async {
            dismissedChannelID = channel.id
        }
    }

    // Hide the loading overlay only once the main thread proves responsive.
    // Probes are spaced 100 ms apart and must land on time three times in a
    // row: a single quick turn can slip through the gap between the layout
    // commit and the deferred focus-engine pass, hiding the overlay right
    // before the second stall hits.
    private func settleLoadingOverlay(quickStreak: Int = 0) {
        guard isGuideSettling else { return }
        let scheduled = CACurrentMediaTime()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            let lateness = CACurrentMediaTime() - scheduled - 0.1
            let streak = lateness < 0.08 ? quickStreak + 1 : 0
            if streak >= 3 {
                withAnimation(.easeOut(duration: 0.25)) {
                    isGuideSettling = false
                }
            } else {
                settleLoadingOverlay(quickStreak: streak)
            }
        }
    }

    private func returnToGuide(from channel: Channel) {
        PlayerView.logGuideReturnEvent("returnToGuide start")
        lastWatchedChannel = channel
        clearPlayback()
        PlayerView.logGuideReturnEvent("playback cleared")
        focusGuide(on: channel)
    }

    private func clearPlayback() {
        playback = nil
    }

    private var currentFocusedSlot: ProgramSlot? {
        guard let target = focusedProgramTarget else { return nil }
        return slot(for: target)
    }

    private var currentFocusedTimeRange: String {
        guard let slot = currentFocusedSlot else { return "" }
        return slot.timeRange
    }

    private var currentFocusedDescription: String {
        guard let slot = currentFocusedSlot,
              let description = slot.description,
              !description.isEmpty else {
            return "No description available"
        }
        return description
    }

    private func focusTarget(for channel: Channel) -> ProgramFocusTarget? {
        focusTarget(for: channel, at: now)
    }

    private func focusTarget(for channel: Channel, at time: Date) -> ProgramFocusTarget? {
        let slots = guideModel.guideRowsByID[channel.id]?.slots ?? []
        let slot = slots.first { $0.start <= time && time < $0.end }
            ?? slots.min { lhs, rhs in
                abs(lhs.midpoint.timeIntervalSince(time)) < abs(rhs.midpoint.timeIntervalSince(time))
            }
            ?? slots.first
        return slot.map { ProgramFocusTarget(channelID: channel.id, slotID: $0.id) }
    }

    private func handleProgramFocusChange(_ target: ProgramFocusTarget?) {
        guard let target else { return }
        let previousChannelID = focusedChannelID

        if previousChannelID != nil,
           previousChannelID != target.channelID,
           !preservingVerticalFocusTime,
           let anchorTime = guideFocusTime,
           let channel = guideModel.channels.first(where: { $0.id == target.channelID }),
           let correctedTarget = focusTarget(for: channel, at: anchorTime),
           correctedTarget != target {
            preservingVerticalFocusTime = true
            focusedChannelID = target.channelID
            ensureVisibleGuideWindow(channelID: target.channelID)
            focusedProgramTarget = correctedTarget
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                preservingVerticalFocusTime = false
            }
            return
        }

        focusedChannelID = target.channelID
        ensureVisibleGuideWindow(channelID: target.channelID)
        guard previousChannelID == target.channelID,
              !preservingVerticalFocusTime,
              let slot = slot(for: target) else { return }
        guideFocusTime = slot.midpoint
    }

    private func slot(for target: ProgramFocusTarget) -> ProgramSlot? {
        guideModel.guideRowsByID[target.channelID]?.slots.first { $0.id == target.slotID }
    }

    private var focusedGuideRowIndex: Int {
        if let focusedChannelID,
           let index = guideModel.guideRows.firstIndex(where: { $0.id == focusedChannelID }) {
            return index
        }
        if let lastWatchedChannel,
           let index = guideModel.guideRows.firstIndex(where: { $0.id == lastWatchedChannel.id }) {
            return index
        }
        return 0
    }

    private var visibleGuideRows: ArraySlice<ChannelGuideRow> {
        guideModel.guideRows[visibleGuideRowRange]
    }

    private var visibleGuideRowRange: Range<Int> {
        guard !guideModel.guideRows.isEmpty else { return 0..<0 }
        guard visibleGuideRowBounds.lowerBound >= 0,
              visibleGuideRowBounds.upperBound <= guideModel.guideRows.count,
              !visibleGuideRowBounds.isEmpty else {
            return guideRowBounds(around: focusedGuideRowIndex)
        }
        return visibleGuideRowBounds
    }

    private func guideTopSpacerHeight(for rows: ArraySlice<ChannelGuideRow>) -> CGFloat {
        CGFloat(rows.startIndex) * TV.guideRowStride
    }

    private func guideBottomSpacerHeight(for rows: ArraySlice<ChannelGuideRow>) -> CGFloat {
        CGFloat(guideModel.guideRows.count - rows.endIndex) * TV.guideRowStride
    }

    private func prefetchLogos(for rows: ArraySlice<ChannelGuideRow>) {
        guard let serverURL = authManager.serverURL else { return }
        let urls = rows.compactMap { Self.logoURL(for: $0.channel, serverURL: serverURL) }
        ChannelLogoCache.prefetch(urls, token: authManager.accessToken)
    }

    private func guideRowBounds(around index: Int) -> Range<Int> {
        guard !guideModel.guideRows.isEmpty else { return 0..<0 }
        let clampedIndex = index.clamped(to: 0...(guideModel.guideRows.count - 1))
        let rowCount = min(guideModel.guideRows.count, guideRowWindowSize)
        let lowerBound = min(max(clampedIndex - rowCount / 2, 0), guideModel.guideRows.count - rowCount)
        return lowerBound..<(lowerBound + rowCount)
    }

    private func ensureVisibleGuideWindow(channelID: Channel.ID?, force: Bool = false) {
        guard let channelID,
              let index = guideModel.guideRows.firstIndex(where: { $0.id == channelID }) else {
            ensureVisibleGuideWindow(around: focusedGuideRowIndex, force: force)
            return
        }
        ensureVisibleGuideWindow(around: index, force: force)
    }

    private func ensureVisibleGuideWindow(around index: Int, force: Bool = false) {
        guard !guideModel.guideRows.isEmpty else {
            visibleGuideRowBounds = 0..<0
            return
        }

        if !force,
           visibleGuideRowBounds.lowerBound >= 0,
           visibleGuideRowBounds.upperBound <= guideModel.guideRows.count,
           visibleGuideRowBounds.contains(index) {
            let rowsBeforeEdge = index - visibleGuideRowBounds.lowerBound
            let rowsAfterEdge = visibleGuideRowBounds.upperBound - index - 1
            if rowsBeforeEdge >= guideRowWindowEdgeBuffer,
               rowsAfterEdge >= guideRowWindowEdgeBuffer {
                return
            }
        }

        let bounds = guideRowBounds(around: index)
        if visibleGuideRowBounds != bounds {
            visibleGuideRowBounds = bounds
        }
    }

    private static func logoURL(for channel: Channel, serverURL: URL) -> URL? {
        guard let logoID = channel.logoID else { return nil }
        return serverURL.appending(path: "api/channels/logos/\(logoID)/cache/")
    }

    // MARK: - Data loading

    private func load() async {
        await guideModel.load(
            serverURL: authManager.serverURL,
            token: authManager.accessToken,
            windowStart: windowStart,
            windowEnd: windowEnd,
            authManager: authManager
        )
        ensureVisibleGuideWindow(channelID: focusedChannelID ?? lastWatchedChannel?.id, force: true)
        setInitialGuideFocusIfNeeded(rows: guideModel.guideRows)
        await warmVisibleLogos()
    }

    private func warmVisibleLogos() async {
        guard let serverURL = authManager.serverURL else { return }
        let urls = visibleGuideRows.compactMap { Self.logoURL(for: $0.channel, serverURL: serverURL) }
        await ChannelLogoCache.warmFromDisk(urls)
    }

    private func setInitialGuideFocusIfNeeded(rows: [ChannelGuideRow]) {
        guard focusedProgramTarget == nil,
              playback == nil,
              let firstRow = rows.first,
              let firstSlot = firstRow.slots.first else { return }

        let target = ProgramFocusTarget(channelID: firstRow.channel.id, slotID: firstSlot.id)
        focusedChannelID = firstRow.channel.id
        guideFocusTime = firstSlot.midpoint
        ensureVisibleGuideWindow(channelID: firstRow.channel.id, force: true)
        DispatchQueue.main.async {
            focusedProgramTarget = target
        }
    }

}

// MARK: - Program row

private struct SuppressedFocusButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

private struct EPGProgramRow: View, Equatable {
    let channelID: Channel.ID
    let slots:     [ProgramSlot]
    let now:       Date
    let onTune:    () -> Void
    let isRowFocused: Bool
    let focusedProgramTarget: FocusState<ProgramFocusTarget?>.Binding

    nonisolated static func == (lhs: EPGProgramRow, rhs: EPGProgramRow) -> Bool {
        lhs.channelID == rhs.channelID
        && lhs.slots == rhs.slots
        && lhs.now == rhs.now
        && lhs.isRowFocused == rhs.isRowFocused
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(slots) { slot in
                let target = ProgramFocusTarget(channelID: channelID, slotID: slot.id)
                Button(action: onTune) {
                    EPGTile(slot: slot, now: now, rowFocused: isRowFocused)
                        .frame(width: max(slot.widthPx - 4, 80), height: TV.rowH - 8)
                }
                .buttonStyle(SuppressedFocusButtonStyle())
                .focused(focusedProgramTarget, equals: target)
            }
        }
        .padding(.vertical, 4)
        .frame(width: CGFloat(TV.totalSlots) * TV.slotW, alignment: .leading)
        .frame(height: TV.rowH)
    }
}

// MARK: - Program tile

private struct EPGTile: View {
    let slot:       ProgramSlot
    let now:        Date
    let rowFocused: Bool

    @Environment(\.isFocused) private var isTileFocused

    private var isCurrent: Bool {
        !slot.isGap && slot.start <= now && now < slot.end
    }

    private var elapsedFraction: CGFloat? {
        guard isCurrent else { return nil }
        let total = slot.end.timeIntervalSince(slot.start)
        guard total > 0 else { return nil }
        return CGFloat(now.timeIntervalSince(slot.start) / total).clamped(to: 0...1)
    }

    private var tileBg: Color {
        if isCurrent { return TV.accent.opacity(isTileFocused ? 0.35 : rowFocused ? 0.28 : 0.18) }
        if slot.isGap { return isTileFocused ? TV.panel2 : TV.panel }
        return isTileFocused ? TV.panel2.opacity(1.4) : rowFocused ? TV.panel2 : TV.panel
    }

    private var shouldShowDescription: Bool {
        !slot.isGap && slot.widthPx >= 220 && slot.description != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(slot.title)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(
                    isCurrent ? Color(red: 0.84, green: 1.0, blue: 0.97)
                    : slot.isGap ? TV.ink3
                    : TV.ink
                )
                .lineLimit(1)
            if shouldShowDescription, let description = slot.description {
                Text(description)
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(isCurrent ? TV.ink.opacity(0.86) : TV.ink2)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Text(timeRange)
                .font(.system(size: 17, design: .monospaced))
                .foregroundStyle(TV.ink3)
                .lineLimit(1)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(tileBg)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(alignment: .bottom) {
            if isCurrent, let progress = elapsedFraction {
                GeometryReader { geo in
                    TV.accent.opacity(0.7)
                        .frame(width: geo.size.width * progress, height: 4)
                }
                .frame(height: 4)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(
                    isTileFocused ? TV.accent : (isCurrent && rowFocused ? TV.accent.opacity(0.5) : TV.line2),
                    lineWidth: isTileFocused ? 5 : 1
                )
        }
    }

    private var timeRange: String {
        slot.timeRange
    }
}

// MARK: - Channel rail

private struct ChannelRailCell: View, Equatable {
    let channel: Channel
    let focused: Bool
    @Environment(AuthManager.self) private var authManager

    nonisolated static func == (lhs: ChannelRailCell, rhs: ChannelRailCell) -> Bool {
        lhs.channel == rhs.channel && lhs.focused == rhs.focused
    }

    var body: some View {
        VStack(alignment: .center, spacing: 6) {
            channelLogo
                .frame(width: 160, height: 82, alignment: .center)
            Text(channelLabel)
                .font(.system(size: 22, weight: .bold, design: .monospaced))
                .foregroundStyle(focused ? TV.ink : TV.ink3)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: TV.railW - 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .background(focused ? TV.panel2 : TV.bg)
        .overlay(alignment: .trailing) {
            TV.accent.opacity(focused ? 1.0 : 0.5).frame(width: focused ? 3 : 2)
        }
    }

    private var channelLabel: String {
        if let num = channel.channelNumber {
            return ChannelFormatting.numberLabel(num)
        }
        return String(channel.name.prefix(6))
    }

    @ViewBuilder
    private var channelLogo: some View {
        if let serverURL = authManager.serverURL,
           let logoID    = channel.logoID {
            let url = serverURL.appending(path: "api/channels/logos/\(logoID)/cache/")
            CachedChannelLogo(url: url, token: authManager.accessToken, placeholder: AnyView(monogram))
        } else {
            monogram
        }
    }

    private var monogram: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(monogramBg)
            Text(initials)
                .font(.system(size: 28, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
        }
        .padding(4)
    }

    private var monogramBg: Color { channel.monogramColor }

    private var initials: String {
        let words = channel.name.uppercased().split(separator: " ")
        let letters = words.prefix(2).compactMap { $0.first }.map(String.init)
        return letters.count >= 2 ? letters.joined() : String(channel.name.prefix(3).uppercased())
    }
}

private extension Channel {
    var monogramColor: Color {
        let hash = name.unicodeScalars.reduce(UInt64(5381)) {
            ($0 &<< 5) &+ $0 &+ UInt64($1.value)
        }
        return Color(hue: Double(hash % 360) / 360.0, saturation: 0.55, brightness: 0.45)
    }
}

private struct CachedChannelLogo: View {
    let url: URL
    let token: String?
    let placeholder: AnyView

    @State private var image: UIImage?

    init(url: URL, token: String?, placeholder: AnyView) {
        self.url = url
        self.token = token
        self.placeholder = placeholder
        // Seed from the memory cache so warm logos render in the first frame
        // instead of popping in after an async round trip.
        _image = State(initialValue: ChannelLogoCache.cachedImage(for: url))
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                placeholder
            }
        }
        .task(id: url) {
            image = await ChannelLogoCache.image(for: url, token: token)
        }
    }
}
