import SwiftUI

// MARK: - Playback

private struct PlaybackRequest: Identifiable {
    let channelIndex: Int
    let channel: Channel
    var id: Int { channel.id }
}

private struct ActivePlayback: Identifiable {
    let channelIndex: Int
    var id: Int { channelIndex }
}

private struct ProgramFocusTarget: Hashable {
    let channelID: Channel.ID
    let slotID: TimeInterval
}

// MARK: - EPGGuideView

struct EPGGuideView: View {
    @Environment(AuthManager.self) private var authManager
    @State private var channels:          [Channel]              = []
    @State private var byTvgID:           [String: [EPGProgram]] = [:]
    @State private var epgDataByID:       [Int: EPGData]         = [:]
    @State private var isLoading          = false
    @State private var errorMessage:      String?
    @State private var now                = Date()
    @State private var playback:          PlaybackRequest?
    @State private var activePlayback:    ActivePlayback?
    @State private var isMiniPlayerVisible = false
    @State private var pendingMiniPlayerChannel: Channel?
    @State private var isPromotingMiniPlayerToFullScreen = false
    @State private var focusedChannelID:   Channel.ID?
    @State private var dismissedChannelID: Channel.ID?
    @State private var lastWatchedChannel: Channel?
    @State private var restoreFocusTarget: ProgramFocusTarget?
    @State private var guideFocusTime: Date?
    @State private var preservingVerticalFocusTime = false
    @FocusState private var focusedProgramTarget: ProgramFocusTarget?
    @FocusState private var isFullScreenPlayerFocused: Bool

    private let client = DispatcharrClient()
    private let ticker = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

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
                if isLoading && channels.isEmpty {
                    LoadingView()
                } else if let error = errorMessage, channels.isEmpty {
                    ErrorView(message: error) { Task { await load() } }
                } else {
                    guideLayout
                }
                if let playback {
                    fullScreenPlayer(for: playback, in: proxy.size)
                        .zIndex(10)
                        .transition(fullScreenToMiniTransition(in: proxy.size))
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
                }
            }
            .animation(.snappy(duration: 0.42, extraBounce: 0), value: playback?.id)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea()
        .task { await load() }
        .onReceive(ticker) { now = $0 }
        .onChange(of: windowStart) { _, _ in
            Task { await load() }
        }
        .onChange(of: focusedProgramTarget) { _, target in
            handleProgramFocusChange(target)
        }
        .onChange(of: playback?.id) { _, id in
            isFullScreenPlayerFocused = id != nil
        }
        .onExitCommand {
            if playback != nil {
                dismissFullScreenToMiniPlayer()
            } else if isMiniPlayerVisible {
                clearPlayback()
            }
        }
    }

    private func fullScreenPlayer(for req: PlaybackRequest, in size: CGSize) -> some View {
        let serverURL = authManager.serverURL
        return PlayerView(
            channels:      channels,
            initialIndex:  req.channelIndex,
            urlForChannel: { ch in
                guard let serverURL else { return nil }
                return client.tsStreamURL(channel: ch, serverURL: serverURL)
            },
            onChannelChange: { channel in
                DispatchQueue.main.async {
                    isPromotingMiniPlayerToFullScreen = false
                    lastWatchedChannel = channel
                    if let idx = channels.firstIndex(where: { $0.id == channel.id }),
                       playback?.channel.id != channel.id {
                        activePlayback = ActivePlayback(channelIndex: idx)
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
                    lastWatchedChannel = channel
                    withAnimation(.snappy(duration: 0.42, extraBounce: 0)) {
                        showMiniPlayer(for: channel)
                        playback = nil
                    }
                }
            },
            onChannelNavigationRequest: nil,
            interceptMenuForGuide: true,
            preservePlaybackOnDismiss: false,
            allowsChannelNavigation: true
        )
        .frame(width: size.width, height: size.height)
        .background(.black)
        .ignoresSafeArea()
    }

    private func fullScreenToMiniTransition(in size: CGSize) -> AnyTransition {
        let miniWidth: CGFloat = 560
        let miniHeight: CGFloat = 315
        let scale = min(miniWidth / max(size.width, 1), miniHeight / max(size.height, 1))
        return .asymmetric(
            insertion: .opacity,
            removal: .scale(scale: scale, anchor: .topTrailing)
                .combined(with: .opacity)
        )
    }

    // MARK: - Guide layout

    private var guideLayout: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                topPane(height: max(proxy.size.height / 3, 1))
                guideContent(in: CGSize(width: proxy.size.width, height: max((proxy.size.height * 2) / 3, 1)))
            }
        }
        .ignoresSafeArea()
    }

    private func guideContent(in size: CGSize) -> some View {
        VStack(spacing: 0) {
            ScrollViewReader { vertProxy in
                ScrollView(.vertical, showsIndicators: false) {
                    HStack(spacing: 0) {
                        VStack(spacing: 0) {
                            Color.clear.frame(width: TV.railW, height: TV.timeH)
                            ForEach(channels) { ch in
                                ChannelRailCell(channel: ch, focused: focusedChannelID == ch.id)
                                    .frame(width: TV.railW, height: TV.rowH)
                                    .id(ch.id)
                                TV.line2.frame(height: 1)
                            }
                        }
                        .frame(width: TV.railW)

                        ScrollView(.horizontal, showsIndicators: false) {
                            VStack(spacing: 0) {
                                timelineHeader
                                VStack(spacing: 0) {
                                    ForEach(channels) { ch in
                                        EPGProgramRow(
                                            channelID: ch.id,
                                            slots: EPGSchedule.makeSlots(
                                                programs(for: ch),
                                                from: windowStart, to: windowEnd
                                            ),
                                            now: now,
                                            onTune: { tune(ch) },
                                            focusedChannelID: focusedChannelID,
                                            focusedProgramTarget: $focusedProgramTarget
                                        )
                                        TV.line2.frame(height: 1)
                                    }
                                }
                            }
                            .frame(width: guideContentWidth, alignment: .leading)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .onChange(of: dismissedChannelID) { _, id in
                    guard let id else { return }
                    withAnimation { vertProxy.scrollTo(id, anchor: .center) }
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
    }

    private func topPane(height: CGFloat) -> some View {
        let contentHeight: CGFloat = 315
        return HStack(alignment: .top, spacing: 16) {
            epgDetailPane
                .frame(maxWidth: .infinity, minHeight: contentHeight, maxHeight: contentHeight, alignment: .topLeading)
            if isMiniPlayerVisible, activePlayback != nil {
                miniPlayerPane
                    .frame(width: 560, height: contentHeight)
                    .transition(.asymmetric(
                        insertion: .move(edge: .trailing).combined(with: .opacity),
                        removal: .move(edge: .trailing)
                            .combined(with: .scale(scale: 0.92, anchor: .topTrailing))
                            .combined(with: .opacity)
                    ))
            }
        }
        .animation(.snappy(duration: 0.28, extraBounce: 0), value: isMiniPlayerVisible)
        .animation(.snappy(duration: 0.28, extraBounce: 0), value: activePlayback?.id)
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .padding(.horizontal, TV.screenInset)
        .padding(.top, TV.verticalInset)
        .padding(.bottom, 16)
    }

    private var epgDetailPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            topBar
            Text(currentFocusedSlot?.title ?? "No Program Selected")
                .font(.system(size: 38, weight: .bold))
                .foregroundStyle(TV.ink)
                .lineLimit(2)
            Text(currentFocusedTimeRange)
                .font(.system(size: 18, design: .monospaced))
                .foregroundStyle(TV.ink3)
            Text(currentFocusedDescription)
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(TV.ink2)
                .lineSpacing(6)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(36)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private var miniPlayerPane: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16)
                .fill(TV.panel)
            if isMiniPlayerVisible, let activePlayback {
                let serverURL = authManager.serverURL
                PlayerView(
                    channels: channels,
                    initialIndex: activePlayback.channelIndex,
                    urlForChannel: { ch in
                        guard let serverURL else { return nil }
                        return client.tsStreamURL(channel: ch, serverURL: serverURL)
                    },
                    onChannelChange: { channel in
                        DispatchQueue.main.async {
                            lastWatchedChannel = channel
                        }
                    },
                    onDismiss: { channel in
                        DispatchQueue.main.async {
                            guard !isPromotingMiniPlayerToFullScreen, playback == nil else {
                                isPromotingMiniPlayerToFullScreen = false
                                return
                            }
                            lastWatchedChannel = channel
                            clearPlayback()
                        }
                    },
                    onBackToGuide: { _ in
                        DispatchQueue.main.async {
                            guard !isPromotingMiniPlayerToFullScreen, playback == nil else {
                                isPromotingMiniPlayerToFullScreen = false
                                return
                            }
                            clearPlayback()
                        }
                    },
                    onChannelNavigationRequest: { delta in
                        DispatchQueue.main.async {
                            openFullScreenFromMiniPlayer(by: delta)
                        }
                    },
                    interceptMenuForGuide: false,
                    preservePlaybackOnDismiss: false,
                    allowsChannelNavigation: false
                )
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .padding(10)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private var topBar: some View {
        HStack {
            HStack(spacing: 12) {
                Image("AppLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 64, height: 64)
                (Text("Tuner").foregroundStyle(TV.ink)
                 + Text("Grid").foregroundStyle(TV.accent))
                    .font(.system(size: 36, weight: .bold))
            }
            Spacer()
            Text(now, style: .time)
                .font(.system(size: 24, design: .monospaced))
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
                        .font(.system(size: 18, design: .monospaced))
                        .foregroundStyle(TV.ink3)
                        .frame(width: TV.slotW * 2, height: TV.timeH, alignment: .leading)
                        .padding(.leading, 18)
                }
            }
        }
        .frame(minWidth: guideContentWidth, maxWidth: .infinity, alignment: .leading)
        .background(TV.bg)
    }

    // MARK: - Actions

    private func tune(_ channel: Channel) {
        guard let idx = channels.firstIndex(where: { $0.id == channel.id }) else { return }
        if isMiniPlayerVisible {
            isPromotingMiniPlayerToFullScreen = true
            PlayerView.preservePlaybackOnNextDisappear()
        }
        pendingMiniPlayerChannel = nil
        activePlayback = ActivePlayback(channelIndex: idx)
        isMiniPlayerVisible = false
        playback = PlaybackRequest(channelIndex: idx, channel: channel)
    }

    private func showMiniPlayer(for channel: Channel) {
        guard let idx = channels.firstIndex(where: { $0.id == channel.id }) else { return }
        withAnimation(.snappy(duration: 0.28, extraBounce: 0)) {
            activePlayback = ActivePlayback(channelIndex: idx)
            isMiniPlayerVisible = true
        }
        focusedChannelID = channel.id
        dismissedChannelID = channel.id
        restoreFocusTarget = focusTarget(for: channel)
    }

    private func clearPlayback() {
        withAnimation(.snappy(duration: 0.28, extraBounce: 0)) {
            playback = nil
            activePlayback = nil
            isMiniPlayerVisible = false
            pendingMiniPlayerChannel = nil
            isPromotingMiniPlayerToFullScreen = false
            isFullScreenPlayerFocused = false
        }
    }

    private func dismissFullScreenToMiniPlayer() {
        guard let channel = lastWatchedChannel ?? playback?.channel else { return }
        lastWatchedChannel = channel
        PlayerView.preservePlaybackOnNextDisappear()
        withAnimation(.snappy(duration: 0.42, extraBounce: 0)) {
            showMiniPlayer(for: channel)
            playback = nil
        }
    }

    private func openFullScreenFromMiniPlayer(by delta: Int) {
        guard !channels.isEmpty,
              let activePlayback else { return }
        let nextIndex = (activePlayback.channelIndex + delta + channels.count) % channels.count
        isPromotingMiniPlayerToFullScreen = true
        tune(channels[nextIndex])
    }

    private func changeFullScreenChannel(by delta: Int) {
        guard !channels.isEmpty,
              let playback else { return }
        let nextIndex = (playback.channelIndex + delta + channels.count) % channels.count
        let channel = channels[nextIndex]
        activePlayback = ActivePlayback(channelIndex: nextIndex)
        self.playback = PlaybackRequest(channelIndex: nextIndex, channel: channel)
        isFullScreenPlayerFocused = true
    }

    private var currentFocusedSlot: ProgramSlot? {
        guard let target = focusedProgramTarget,
              let channel = channels.first(where: { $0.id == target.channelID }) else { return nil }
        return EPGSchedule.makeSlots(programs(for: channel), from: windowStart, to: windowEnd)
            .first { $0.id == target.slotID }
    }

    private var currentFocusedTimeRange: String {
        guard let slot = currentFocusedSlot else { return "" }
        return EPGTimeFormatting.range(start: slot.start, end: slot.end)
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
        let slots = EPGSchedule.makeSlots(programs(for: channel), from: windowStart, to: windowEnd)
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
           let channel = channels.first(where: { $0.id == target.channelID }),
           let correctedTarget = focusTarget(for: channel, at: anchorTime),
           correctedTarget != target {
            preservingVerticalFocusTime = true
            focusedChannelID = target.channelID
            focusedProgramTarget = correctedTarget
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                preservingVerticalFocusTime = false
            }
            return
        }

        focusedChannelID = target.channelID
        guard previousChannelID == target.channelID,
              !preservingVerticalFocusTime,
              let slot = slot(for: target) else { return }
        guideFocusTime = slot.midpoint
    }

    private func slot(for target: ProgramFocusTarget) -> ProgramSlot? {
        guard let channel = channels.first(where: { $0.id == target.channelID }) else { return nil }
        return EPGSchedule.makeSlots(programs(for: channel), from: windowStart, to: windowEnd)
            .first { $0.id == target.slotID }
    }

    private func programs(for channel: Channel) -> [EPGProgram] {
        var programs: [EPGProgram] = []
        for key in EPGSchedule.epgKeys(for: channel, epgData: channel.epgDataID.flatMap { epgDataByID[$0] }) {
            programs.append(contentsOf: byTvgID[key] ?? [])
        }
        return programs.sorted { $0.startTime < $1.startTime }
    }

    // MARK: - Data loading

    private func load() async {
        guard let serverURL = authManager.serverURL,
              let token     = authManager.accessToken else { return }
        isLoading    = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            try await fetch(serverURL: serverURL, token: token)
        } catch DispatcharrError.unauthorized {
            do {
                let fresh = try await authManager.refreshAccessToken(using: client)
                try await fetch(serverURL: serverURL, token: fresh)
            } catch {
                errorMessage = (error as? DispatcharrError)?.errorDescription ?? error.localizedDescription
            }
        } catch {
            errorMessage = (error as? DispatcharrError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func fetch(serverURL: URL, token: String) async throws {
        channels = try await client.fetchChannels(serverURL: serverURL, token: token)
            .sorted(by: Self.channelSort)
        do {
            epgDataByID = Dictionary(
                uniqueKeysWithValues: try await client.fetchEPGData(serverURL: serverURL, token: token)
                    .map { ($0.id, $0) }
            )
        } catch let error as DispatcharrError {
            if case .unauthorized = error { throw error }
            epgDataByID = [:]
        } catch {
            epgDataByID = [:]
        }

        let pgms: [EPGProgram]
        do {
            pgms = try await client.fetchEPGGrid(
                startTime: windowStart,
                endTime: windowEnd,
                serverURL: serverURL,
                token: token
            )
        } catch {
            // Fall back to currently-airing programs if grid endpoint is unavailable
            let uuids = channels.map(\.uuid).filter { !$0.isEmpty }
            guard !uuids.isEmpty else { return }
            pgms = try await client.fetchCurrentPrograms(
                channelUUIDs: uuids, serverURL: serverURL, token: token
            )
        }

        byTvgID = Dictionary(
            grouping: pgms.compactMap { program -> EPGProgram? in
                guard let tvgID = program.tvgID,
                      !EPGSchedule.normalizedEPGKey(tvgID).isEmpty else { return nil }
                return program
            },
            by: { EPGSchedule.normalizedEPGKey($0.tvgID ?? "") }
        )
    }

    private static func channelSort(_ lhs: Channel, _ rhs: Channel) -> Bool {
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

// MARK: - Program row

private struct SuppressedFocusButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

private struct EPGProgramRow: View {
    let channelID: Channel.ID
    let slots:     [ProgramSlot]
    let now:       Date
    let onTune:    () -> Void
    let focusedChannelID: Channel.ID?
    let focusedProgramTarget: FocusState<ProgramFocusTarget?>.Binding

    private var isRowFocused: Bool { focusedChannelID == channelID }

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
        .animation(.easeInOut(duration: 0.12), value: isRowFocused)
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
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(
                    isCurrent ? Color(red: 0.84, green: 1.0, blue: 0.97)
                    : slot.isGap ? TV.ink3
                    : TV.ink
                )
                .lineLimit(1)
            if shouldShowDescription, let description = slot.description {
                Text(description)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(isCurrent ? TV.ink.opacity(0.86) : TV.ink2)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Text(timeRange)
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(TV.ink3)
                .lineLimit(1)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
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
        EPGTimeFormatting.range(start: slot.start, end: slot.end)
    }
}

// MARK: - Channel rail

private struct ChannelRailCell: View {
    let channel: Channel
    let focused: Bool
    @Environment(AuthManager.self) private var authManager

    var body: some View {
        VStack(alignment: .center, spacing: 6) {
            channelLogo
                .frame(width: 120, height: 64, alignment: .center)
            Text(channelLabel)
                .font(.system(size: 15, weight: .bold, design: .monospaced))
                .foregroundStyle(focused ? TV.ink : TV.ink3)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: TV.railW - 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .background(focused ? TV.panel2 : TV.bg)
        .overlay(alignment: .trailing) {
            TV.accent.opacity(focused ? 1.0 : 0.5).frame(width: focused ? 3 : 2)
        }
        .animation(.easeInOut(duration: 0.12), value: focused)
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
            AsyncImage(url: url) { phase in
                if case .success(let img) = phase {
                    img.resizable().scaledToFit()
                } else {
                    monogram
                }
            }
        } else {
            monogram
        }
    }

    private var monogram: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(monogramBg)
            Text(initials)
                .font(.system(size: 20, weight: .heavy, design: .rounded))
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
