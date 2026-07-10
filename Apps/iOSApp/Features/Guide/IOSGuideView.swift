import SwiftUI

struct IOSGuideView: View {
    let refreshID: UUID

    @Environment(AuthManager.self) private var authManager
    @Environment(ChromecastManager.self) private var castManager
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var guideModel = EPGGuideViewModel()
    @State private var now = Date()
    @State private var selectedChannelID: Channel.ID?
    @State private var playbackRequest: IOSPlaybackRequest?
    @State private var playbackErrorMessage: String?

    private let client = DispatcharrClient()

    private let ticker = Timer.publish(every: 30, on: .main, in: .common).autoconnect()
    private let slotCount = 14

    private var windowStart: Date {
        EPGSchedule.windowStart(for: now)
    }

    private var windowEnd: Date {
        windowStart.addingTimeInterval(Double(slotCount) * 30 * 60)
    }

    private var timeHeaderSlots: [IOSTimeHeaderSlot] {
        (0..<slotCount).map { offset in
            IOSTimeHeaderSlot(
                offset: offset,
                start: windowStart.addingTimeInterval(Double(offset) * 30 * 60)
            )
        }
    }

    var body: some View {
        NavigationStack {
            guideScreen
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        VStack(spacing: 1) {
                            (Text("Tuner").foregroundStyle(IOSGuideStyle.ink)
                             + Text("Grid").foregroundStyle(IOSGuideStyle.accent))
                            .font(.system(size: 19, weight: .heavy, design: .rounded))
                            Text("Live Guide")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(IOSGuideStyle.ink3)
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button("Refresh") {
                                Task { await load() }
                            }
                            Button("Sign Out", role: .destructive) {
                                authManager.signOut()
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .foregroundStyle(IOSGuideStyle.ink)
                        }
                    }
                }
                .toolbarBackground(IOSGuideStyle.bg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
        }
        .preferredColorScheme(.dark)
        .task { await load() }
        .onReceive(ticker) { tick in
            now = tick
        }
        .onChange(of: windowStart) { _, _ in
            Task { await load() }
        }
        .onChange(of: refreshID) { _, _ in
            Task { await load() }
        }
        .fullScreenCover(item: $playbackRequest, onDismiss: {
            playbackRequest = nil
        }) { request in
            ZStack {
                Color.black.ignoresSafeArea()
                IOSPlayerView(channel: request.channel, streamURL: request.streamURL, castManager: castManager) {
                    playbackRequest = nil
                }
                .ignoresSafeArea()
            }
            .background(Color.black.ignoresSafeArea())
            .ignoresSafeArea()
        }
    }

    private var guideScreen: some View {
        ZStack {
            IOSGuideStyle.bg.ignoresSafeArea()
            IOSGuideBackground()

            VStack(spacing: 0) {
                if guideModel.isLoading && guideModel.guideRows.isEmpty {
                    loadingState
                } else if let errorMessage = guideModel.errorMessage, guideModel.guideRows.isEmpty {
                    errorState(errorMessage)
                } else {
                    guideGrid
                }
            }
        }
        .alert("Unable to Play Channel", isPresented: playbackErrorPresented) {
            Button("OK", role: .cancel) {
                playbackErrorMessage = nil
            }
        } message: {
            Text(playbackErrorMessage ?? "No playable stream URL is available for this channel.")
        }
        .refreshable {
            await load()
        }
    }

    private var guideGrid: some View {
        ScrollView(.vertical) {
            HStack(alignment: .top, spacing: 0) {
                channelRail
                ScrollView(.horizontal, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 1) {
                        timeHeader
                        ForEach(guideModel.guideRows) { row in
                            IOSProgramRow(row: row, now: now) {
                                selectedChannelID = row.channel.id
                                play(row.channel)
                            }
                        }
                    }
                    .padding(.trailing, IOSGuideStyle.screenInset)
                }
            }
            .padding(.bottom, 32)
        }
        .scrollIndicators(.visible)
    }

    private var channelRail: some View {
        VStack(spacing: 1) {
            railHeader
            ForEach(guideModel.guideRows) { row in
                IOSChannelRailCell(
                    channel: row.channel,
                    selected: selectedChannelID == row.channel.id,
                    serverURL: authManager.serverURL,
                    token: authManager.accessToken
                ) {
                    selectedChannelID = row.channel.id
                    play(row.channel)
                }
            }
        }
        .padding(.trailing, 1)
    }

    private var railHeader: some View {
        Text("CH")
            .font(.system(size: 13, weight: .heavy, design: .monospaced))
            .foregroundStyle(IOSGuideStyle.accent)
            .frame(width: IOSGuideStyle.railWidth, height: IOSGuideStyle.timeHeaderHeight)
            .background(IOSGuideStyle.bg.opacity(0.96))
            .overlay(alignment: .trailing) {
                IOSGuideStyle.accent.opacity(0.7).frame(width: 2)
            }
    }

    private var timeHeader: some View {
        HStack(spacing: 1) {
            ForEach(timeHeaderSlots) { slot in
                Text(EPGTimeFormatting.headerFormatter.string(from: slot.start).lowercased())
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(slot.offset == 0 ? IOSGuideStyle.accent : IOSGuideStyle.ink3)
                    .frame(width: IOSGuideStyle.slotWidth, height: IOSGuideStyle.timeHeaderHeight, alignment: .leading)
                    .padding(.leading, 10)
                    .background(IOSGuideStyle.bg.opacity(0.96))
            }
        }
    }

    private var loadingState: some View {
        VStack(spacing: 14) {
            ProgressView()
                .tint(IOSGuideStyle.accent)
                .scaleEffect(1.2)
            Text("Loading guide")
                .font(.headline)
                .foregroundStyle(IOSGuideStyle.ink2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 42, weight: .semibold))
                .foregroundStyle(IOSGuideStyle.accent)
            Text("Guide Unavailable")
                .font(.title3.bold())
                .foregroundStyle(IOSGuideStyle.ink)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(IOSGuideStyle.ink2)
                .multilineTextAlignment(.center)
            Button {
                Task { await load() }
            } label: {
                Label("Try Again", systemImage: "arrow.clockwise")
                    .font(.headline)
            }
            .buttonStyle(.borderedProminent)
            .tint(IOSGuideStyle.accent)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(IOSGuideStyle.bg)
    }

    private var guideWidth: CGFloat {
        CGFloat(slotCount) * IOSGuideStyle.slotWidth
    }

    private func slotWidth(_ slot: ProgramSlot) -> CGFloat {
        let minutes = slot.end.timeIntervalSince(slot.start) / 60
        return max(CGFloat(minutes) * IOSGuideStyle.pxPerMin - 1, 92)
    }

    private func isCurrent(_ slot: ProgramSlot) -> Bool {
        !slot.isGap && slot.start <= now && now < slot.end
    }

    private func elapsedFraction(_ slot: ProgramSlot) -> CGFloat? {
        guard isCurrent(slot) else { return nil }
        let total = slot.end.timeIntervalSince(slot.start)
        guard total > 0 else { return nil }
        return CGFloat(now.timeIntervalSince(slot.start) / total).clamped(to: 0...1)
    }

    private func tileBackground(for slot: ProgramSlot) -> Color {
        if isCurrent(slot) {
            return IOSGuideStyle.accent.opacity(0.22)
        }
        if slot.isGap {
            return IOSGuideStyle.panel.opacity(0.58)
        }
        return IOSGuideStyle.panel
    }

    private func tileBorder(for slot: ProgramSlot) -> Color {
        isCurrent(slot) ? IOSGuideStyle.accent.opacity(0.85) : IOSGuideStyle.line
    }

    private struct IOSProgramRow: View {
        let row: ChannelGuideRow
        let now: Date
        let play: () -> Void

        var body: some View {
            HStack(spacing: 1) {
                ForEach(row.slots) { slot in
                    Button(action: play) {
                        IOSProgramTile(slot: slot, now: now)
                            .frame(width: slotWidth(slot), height: IOSGuideStyle.rowHeight)
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(height: IOSGuideStyle.rowHeight)
            .contentShape(Rectangle())
        }

        private func slotWidth(_ slot: ProgramSlot) -> CGFloat {
            let minutes = slot.end.timeIntervalSince(slot.start) / 60
            return max(CGFloat(minutes) * IOSGuideStyle.pxPerMin - 1, 92)
        }
    }

    private func load() async {
        await guideModel.load(
            serverURL: authManager.serverURL,
            token: authManager.accessToken,
            windowStart: windowStart,
            windowEnd: windowEnd,
            authManager: authManager
        )

        if selectedChannelID == nil {
            selectedChannelID = guideModel.guideRows.first?.channel.id
        }
    }

    private func play(_ channel: Channel) {
        guard let serverURL = authManager.serverURL else {
            NSLog("TunerGrid iOS guide play failed: missing server URL channel=%@ id=%d", channel.name, channel.id)
            playbackErrorMessage = "The Dispatcharr server URL is missing. Sign in again and retry."
            return
        }

        guard !channel.uuid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            NSLog("TunerGrid iOS guide play failed: empty channel UUID channel=%@ id=%d", channel.name, channel.id)
            playbackErrorMessage = "\(channel.name) does not have a stream UUID from Dispatcharr."
            return
        }

        guard let streamURL = client.tsStreamURL(channel: channel, serverURL: serverURL) else {
            NSLog("TunerGrid iOS guide play failed: could not build stream URL channel=%@ id=%d uuid=%@", channel.name, channel.id, channel.uuid)
            playbackErrorMessage = "Could not build a stream URL for \(channel.name)."
            return
        }

        NSLog("TunerGrid iOS guide presenting player channel=%@ id=%d uuid=%@ url=%@", channel.name, channel.id, channel.uuid, streamURL.absoluteString)
        playbackRequest = IOSPlaybackRequest(channel: channel, streamURL: streamURL)
    }

    private var playbackErrorPresented: Binding<Bool> {
        Binding(
            get: { playbackErrorMessage != nil },
            set: { isPresented in
                if !isPresented {
                    playbackErrorMessage = nil
                }
            }
        )
    }
}

private struct IOSPlaybackRequest: Identifiable {
    let id = UUID()
    let channel: Channel
    let streamURL: URL
}

private struct IOSTimeHeaderSlot: Identifiable {
    let offset: Int
    let start: Date

    var id: Int { offset }
}

private struct IOSProgramTile: View {
    let slot: ProgramSlot
    let now: Date

    private var isCurrent: Bool {
        !slot.isGap && slot.start <= now && now < slot.end
    }

    private var elapsedFraction: CGFloat? {
        guard isCurrent else { return nil }
        let total = slot.end.timeIntervalSince(slot.start)
        guard total > 0 else { return nil }
        return CGFloat(now.timeIntervalSince(slot.start) / total).clamped(to: 0...1)
    }

    private var tileBackground: Color {
        if isCurrent {
            return IOSGuideStyle.accent.opacity(0.22)
        }
        if slot.isGap {
            return IOSGuideStyle.panel.opacity(0.58)
        }
        return IOSGuideStyle.panel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(slot.title)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(isCurrent ? IOSGuideStyle.ink : (slot.isGap ? IOSGuideStyle.ink3 : IOSGuideStyle.ink))
                    .lineLimit(1)
                if isCurrent {
                    Text("NOW")
                        .font(.system(size: 9, weight: .black, design: .rounded))
                        .foregroundStyle(IOSGuideStyle.bg)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(IOSGuideStyle.accent)
                        .clipShape(Capsule())
                }
            }
            Text(slot.timeRange)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(IOSGuideStyle.ink3)
                .lineLimit(1)
            if let description = slot.description, !slot.isGap {
                Text(description)
                    .font(.caption)
                    .foregroundStyle(IOSGuideStyle.ink2)
                    .lineLimit(2)
                    .minimumScaleFactor(0.82)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(tileBackground)
        .overlay(alignment: .bottomLeading) {
            if let progress = elapsedFraction {
                GeometryReader { proxy in
                    IOSGuideStyle.accent
                        .frame(width: proxy.size.width * progress, height: 3)
                }
                .frame(height: 3)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(isCurrent ? IOSGuideStyle.accent.opacity(0.85) : IOSGuideStyle.line, lineWidth: isCurrent ? 1.5 : 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

private struct IOSChannelRailCell: View {
    let channel: Channel
    let selected: Bool
    let serverURL: URL?
    let token: String?
    let play: () -> Void

    var body: some View {
        Button(action: play) {
            VStack(spacing: 6) {
                channelLogo
                    .frame(width: 58, height: 34)
                Text(channelNumber)
                    .font(.system(size: 15, weight: .heavy, design: .monospaced))
                    .foregroundStyle(selected ? IOSGuideStyle.accent : IOSGuideStyle.ink)
                    .lineLimit(1)
                Text(channel.name)
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(IOSGuideStyle.ink2)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.75)
            }
            .padding(.horizontal, 8)
            .frame(width: IOSGuideStyle.railWidth, height: IOSGuideStyle.rowHeight)
            .background(selected ? IOSGuideStyle.panel2 : IOSGuideStyle.bg.opacity(0.94))
            .overlay(alignment: .trailing) {
                IOSGuideStyle.accent.opacity(selected ? 1.0 : 0.42)
                    .frame(width: selected ? 3 : 2)
            }
            .overlay {
                Rectangle()
                    .strokeBorder(IOSGuideStyle.line.opacity(0.65), lineWidth: 0.5)
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var channelLogo: some View {
        if let serverURL,
           let logoID = channel.logoID {
            IOSCachedChannelLogo(
                url: serverURL.appending(path: "api/channels/logos/\(logoID)/cache/"),
                token: token
            ) {
                monogram
            }
        } else {
            monogram
        }
    }

    private var monogram: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7)
                .fill(monogramBackground)
            Text(initials)
                .font(.system(size: 16, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
        }
    }

    private var monogramBackground: Color {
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

    private var channelNumber: String {
        if let number = channel.channelNumber {
            return ChannelNumberFormatting.label(number)
        }
        return String(channel.name.prefix(4))
    }
}

private struct IOSCachedChannelLogo<Placeholder: View>: View {
    let url: URL
    let token: String?
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            image = await IOSChannelLogoCache.image(for: url, token: token)
        }
    }
}

@MainActor
private enum IOSChannelLogoCache {
    private static let cache: NSCache<NSURL, UIImage> = {
        let c = NSCache<NSURL, UIImage>()
        c.totalCostLimit = 30 * 1024 * 1024
        c.countLimit = 200
        return c
    }()
    private static var inFlight: [NSURL: Task<UIImage?, Never>] = [:]

    static func image(for url: URL, token: String?) async -> UIImage? {
        let key = url as NSURL
        if let image = cache.object(forKey: key) {
            return image
        }
        if let task = inFlight[key] {
            return await task.value
        }

        let task = Task<UIImage?, Never> {
            var request = URLRequest(url: url)
            if let token, !token.isEmpty {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }

            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  isSuccessful(response),
                  !Task.isCancelled,
                  let raw = UIImage(data: data) else {
                return nil
            }
            return await Task.detached(priority: .utility) {
                raw.preparingThumbnail(of: CGSize(width: 180, height: 110)) ?? raw
            }.value
        }

        inFlight[key] = task
        let image = await task.value
        inFlight[key] = nil

        if let image {
            let cost = Int(image.size.width * image.scale * image.size.height * image.scale) * 4
            cache.setObject(image, forKey: key, cost: cost)
        }
        return image
    }

    private nonisolated static func isSuccessful(_ response: URLResponse) -> Bool {
        guard let statusCode = (response as? HTTPURLResponse)?.statusCode else { return true }
        return 200..<300 ~= statusCode
    }
}

private struct IOSGuideBackground: View {
    var body: some View {
        LinearGradient(
            colors: [
                IOSGuideStyle.bg,
                Color(red: 0.065, green: 0.095, blue: 0.124),
                IOSGuideStyle.bg
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay(alignment: .topTrailing) {
            Circle()
                .fill(IOSGuideStyle.accent.opacity(0.12))
                .frame(width: 260, height: 260)
                .blur(radius: 70)
                .offset(x: 110, y: -100)
        }
        .ignoresSafeArea()
    }
}

private enum IOSGuideStyle {
    static let bg = Color(red: 0.051, green: 0.071, blue: 0.094)
    static let panel = Color(red: 0.102, green: 0.137, blue: 0.188)
    static let panel2 = Color(red: 0.125, green: 0.161, blue: 0.227)
    static let line = Color(red: 0.122, green: 0.165, blue: 0.235)
    static let ink = Color(red: 0.910, green: 0.933, blue: 0.969)
    static let ink2 = Color(red: 0.682, green: 0.722, blue: 0.788)
    static let ink3 = Color(red: 0.420, green: 0.467, blue: 0.565)
    static let accent = Color(red: 0.176, green: 0.831, blue: 0.749)

    static let screenInset: CGFloat = 12
    static let railWidth: CGFloat = 94
    static let rowHeight: CGFloat = 86
    static let timeHeaderHeight: CGFloat = 38
    static let slotWidth: CGFloat = 210
    static let pxPerMin: CGFloat = slotWidth / 30
}

private enum ChannelNumberFormatting {
    static func label(_ number: Double) -> String {
        number == number.rounded() ? "\(Int(number))" : String(format: "%.1f", number)
    }
}
