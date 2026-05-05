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

private struct ChannelGuideRow: Identifiable, Sendable {
    let channel: Channel
    let slots: [ProgramSlot]

    var id: Channel.ID { channel.id }
}

private struct GuideSnapshot: Sendable {
    let channels: [Channel]
    let byTvgID: [String: [EPGProgram]]
    let epgDataByID: [Int: EPGData]
    let rows: [ChannelGuideRow]
    let rowsByID: [Channel.ID: ChannelGuideRow]
}

@MainActor
private enum ChannelLogoCache {
    private static let cache = NSCache<NSURL, UIImage>()
    private static var inFlight: [NSURL: Task<UIImage?, Never>] = [:]

    static func cachedImage(for url: URL) -> UIImage? {
        cache.object(forKey: url as NSURL)
    }

    static func image(for url: URL) async -> UIImage? {
        if let image = cachedImage(for: url) {
            return image
        }

        let key = url as NSURL
        if let task = inFlight[key] {
            return await task.value
        }

        let task = Task<UIImage?, Never> {
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  Self.isSuccessful(response),
                  !Task.isCancelled,
                  let image = UIImage(data: data) else {
                return nil
            }

            return image.preparingThumbnail(of: CGSize(width: 320, height: 164)) ?? image
        }
        inFlight[key] = task

        let image = await task.value
        inFlight[key] = nil

        if let image {
            cache.setObject(image, forKey: key)
        }
        return image
    }

    static func prefetch(_ urls: [URL]) {
        for url in urls where cachedImage(for: url) == nil {
            Task {
                _ = await image(for: url)
            }
        }
    }

    private static func isSuccessful(_ response: URLResponse) -> Bool {
        guard let statusCode = (response as? HTTPURLResponse)?.statusCode else { return true }
        return 200..<300 ~= statusCode
    }
}

@MainActor
@Observable
private final class EPGGuideViewModel {
    private(set) var channels: [Channel] = []
    private(set) var byTvgID: [String: [EPGProgram]] = [:]
    private(set) var epgDataByID: [Int: EPGData] = [:]
    private(set) var guideRows: [ChannelGuideRow] = []
    private(set) var guideRowsByID: [Channel.ID: ChannelGuideRow] = [:]
    private(set) var isLoading = false
    private(set) var errorMessage: String?

    private let client = DispatcharrClient()
    private var loadGeneration = 0

    func load(
        serverURL: URL?,
        token: String?,
        windowStart: Date,
        windowEnd: Date,
        authManager: AuthManager
    ) async {
        guard let serverURL, let token else { return }

        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        errorMessage = nil
        defer {
            if generation == loadGeneration {
                isLoading = false
            }
        }

        do {
            try await fetch(
                serverURL: serverURL,
                token: token,
                windowStart: windowStart,
                windowEnd: windowEnd,
                generation: generation
            )
        } catch DispatcharrError.unauthorized {
            do {
                let fresh = try await authManager.refreshAccessToken(using: client)
                try await fetch(
                    serverURL: serverURL,
                    token: fresh,
                    windowStart: windowStart,
                    windowEnd: windowEnd,
                    generation: generation
                )
            } catch {
                guard generation == loadGeneration else { return }
                errorMessage = (error as? DispatcharrError)?.errorDescription ?? error.localizedDescription
            }
        } catch {
            guard generation == loadGeneration else { return }
            errorMessage = (error as? DispatcharrError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func fetch(
        serverURL: URL,
        token: String,
        windowStart: Date,
        windowEnd: Date,
        generation: Int
    ) async throws {
        async let channelsTask = client.fetchChannels(serverURL: serverURL, token: token)
        async let epgDataTask = fetchEPGData(serverURL: serverURL, token: token)

        let fetchedChannels = try await channelsTask.sorted(by: Self.channelSort)
        let fetchedEPGDataByID = try await epgDataTask

        let programs: [EPGProgram]
        do {
            programs = try await client.fetchEPGGrid(
                startTime: windowStart,
                endTime: windowEnd,
                serverURL: serverURL,
                token: token
            )
        } catch {
            let uuids = fetchedChannels.map(\.uuid).filter { !$0.isEmpty }
            guard !uuids.isEmpty else {
                let snapshot = await Self.snapshot(
                    channels: fetchedChannels,
                    programs: [],
                    epgDataByID: fetchedEPGDataByID,
                    windowStart: windowStart,
                    windowEnd: windowEnd
                )
                apply(snapshot, generation: generation)
                return
            }

            programs = try await client.fetchCurrentPrograms(
                channelUUIDs: uuids,
                serverURL: serverURL,
                token: token
            )
        }

        let snapshot = await Self.snapshot(
            channels: fetchedChannels,
            programs: programs,
            epgDataByID: fetchedEPGDataByID,
            windowStart: windowStart,
            windowEnd: windowEnd
        )
        apply(snapshot, generation: generation)
    }

    private func fetchEPGData(serverURL: URL, token: String) async throws -> [Int: EPGData] {
        do {
            return Dictionary(
                uniqueKeysWithValues: try await client.fetchEPGData(serverURL: serverURL, token: token)
                    .map { ($0.id, $0) }
            )
        } catch let error as DispatcharrError {
            if case .unauthorized = error { throw error }
            return [:]
        } catch {
            return [:]
        }
    }

    private func apply(_ snapshot: GuideSnapshot, generation: Int) {
        guard generation == loadGeneration else { return }
        channels = snapshot.channels
        byTvgID = snapshot.byTvgID
        epgDataByID = snapshot.epgDataByID
        guideRows = snapshot.rows
        guideRowsByID = snapshot.rowsByID
    }

    private nonisolated static func snapshot(
        channels: [Channel],
        programs: [EPGProgram],
        epgDataByID: [Int: EPGData],
        windowStart: Date,
        windowEnd: Date
    ) async -> GuideSnapshot {
        await Task.detached(priority: .userInitiated) {
            let byTvgID = Dictionary(
                grouping: programs.compactMap { program -> EPGProgram? in
                    guard let tvgID = program.tvgID,
                          !EPGSchedule.normalizedEPGKey(tvgID).isEmpty else { return nil }
                    return program
                },
                by: { EPGSchedule.normalizedEPGKey($0.tvgID ?? "") }
            )

            let rows = channels.map { channel in
                ChannelGuideRow(
                    channel: channel,
                    slots: EPGSchedule.makeSlots(
                        Self.programs(for: channel, byTvgID: byTvgID, epgDataByID: epgDataByID),
                        from: windowStart,
                        to: windowEnd
                    )
                )
            }

            return GuideSnapshot(
                channels: channels,
                byTvgID: byTvgID,
                epgDataByID: epgDataByID,
                rows: rows,
                rowsByID: Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
            )
        }
        .value
    }

    private nonisolated static func programs(
        for channel: Channel,
        byTvgID: [String: [EPGProgram]],
        epgDataByID: [Int: EPGData]
    ) -> [EPGProgram] {
        var programs: [EPGProgram] = []
        for key in EPGSchedule.epgKeys(for: channel, epgData: channel.epgDataID.flatMap { epgDataByID[$0] }) {
            programs.append(contentsOf: byTvgID[key] ?? [])
        }
        return programs.sorted { $0.startTime < $1.startTime }
    }

    private nonisolated static func channelSort(_ lhs: Channel, _ rhs: Channel) -> Bool {
        switch (lhs.channelNumber, rhs.channelNumber) {
        case let (l?, r?) where l != r:
            return l < r
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        default:
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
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
    @FocusState private var focusedProgramTarget: ProgramFocusTarget?
    @FocusState private var isFullScreenPlayerFocused: Bool

    private let client = DispatcharrClient()
    private let ticker = Timer.publish(every: 30, on: .main, in: .common).autoconnect()
    private let guideRowWindowSize = 44
    private let guideRowWindowEdgeBuffer = 12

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
                if let playback {
                    fullScreenPlayer(for: playback, in: proxy.size)
                        .focusable(true)
                        .focused($isFullScreenPlayerFocused)
                        .onAppear {
                            isFullScreenPlayerFocused = true
                        }
                        .onMoveCommand { direction in
                            switch direction {
                            case .up:
                                changeFullScreenChannel(by: -1)
                            case .down:
                                changeFullScreenChannel(by: +1)
                            default:
                                break
                            }
                        }
                } else if guideModel.isLoading && guideModel.channels.isEmpty {
                    LoadingView()
                } else if let error = guideModel.errorMessage, guideModel.channels.isEmpty {
                    ErrorView(message: error) { Task { await load() } }
                } else {
                    guideLayout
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
        .onChange(of: playback?.id) { _, id in
            isFullScreenPlayerFocused = id != nil
        }
        .conditionalExitCommand(isEnabled: playback != nil) {
            if let channel = playback?.channel {
                returnToGuide(from: channel)
            } else {
                clearPlayback()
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
                DispatchQueue.main.async {
                    lastWatchedChannel = channel
                    if let idx = guideModel.channels.firstIndex(where: { $0.id == channel.id }),
                       playback?.channel.id != channel.id {
                        playback = PlaybackRequest(channelIndex: idx, channel: channel)
                    }
                }
            },
            onDismiss: { channel in
                DispatchQueue.main.async {
                    lastWatchedChannel = channel
                }
            },
            onBackToGuide: { channel in
                DispatchQueue.main.async {
                    returnToGuide(from: channel)
                }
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

    private func returnToGuide(from channel: Channel) {
        lastWatchedChannel = channel
        PlayerView.prepareForGuideReturn()
        clearPlayback()
        focusGuide(on: channel)
    }

    private func clearPlayback() {
        playback = nil
        isFullScreenPlayerFocused = false
    }

    private func changeFullScreenChannel(by delta: Int) {
        guard !guideModel.channels.isEmpty,
              let playback else { return }
        let nextIndex = (playback.channelIndex + delta + guideModel.channels.count) % guideModel.channels.count
        let channel = guideModel.channels[nextIndex]
        self.playback = PlaybackRequest(channelIndex: nextIndex, channel: channel)
        isFullScreenPlayerFocused = true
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
        ChannelLogoCache.prefetch(urls)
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

private extension View {
    @ViewBuilder
    func conditionalExitCommand(isEnabled: Bool, perform action: @escaping () -> Void) -> some View {
        if isEnabled {
            onExitCommand(perform: action)
        } else {
            self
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
            CachedChannelLogo(url: url, placeholder: AnyView(monogram))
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

    private var monogramBg: Color {
        let hash = channel.name.unicodeScalars.reduce(UInt64(5381)) {
            ($0 &<< 5) &+ $0 &+ UInt64($1.value)
        }
        return Color(hue: Double(hash % 360) / 360.0, saturation: 0.55, brightness: 0.45)
    }

    private var initials: String {
        let words = channel.name.uppercased().split(separator: " ")
        let letters = words.prefix(2).compactMap { $0.first }.map(String.init)
        return letters.count >= 2 ? letters.joined() : String(channel.name.prefix(3).uppercased())
    }
}

private struct CachedChannelLogo: View {
    let url: URL
    let placeholder: AnyView

    @State private var image: UIImage?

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
            image = await ChannelLogoCache.image(for: url)
        }
    }
}
