import Foundation
import Observation

struct ChannelGuideRow: Identifiable, Sendable, Equatable {
    let channel: Channel
    let slots: [ProgramSlot]

    var id: Channel.ID { channel.id }
}

struct GuideSnapshot: Sendable {
    let channels: [Channel]
    let byTvgID: [String: [EPGProgram]]
    let epgDataByID: [Int: EPGData]
    let rows: [ChannelGuideRow]
    let rowsByID: [Channel.ID: ChannelGuideRow]
    let fingerprints: GuideSnapshotFingerprints
}

struct GuideSnapshotFingerprints: Equatable, Sendable {
    let channels: Int
    let byTvgID: Int
    let epgDataByID: Int
    let rows: Int
}

// MARK: - Disk snapshot (stale-while-revalidate on cold start)

struct GuideCachePayload: Codable, Sendable {
    let channels: [Channel]
    let programs: [EPGProgram]
    let epgData: [EPGData]
    let savedAt: Date
}

enum GuideCacheStore {
    private nonisolated static var fileURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: "GuideSnapshot.json")
    }

    nonisolated static func load(maxAge: TimeInterval) async -> GuideCachePayload? {
        let url = fileURL
        return await Task.detached(priority: .userInitiated) { () -> GuideCachePayload? in
            guard let data = try? Data(contentsOf: url),
                  let payload = try? JSONDecoder().decode(GuideCachePayload.self, from: data),
                  Date().timeIntervalSince(payload.savedAt) < maxAge else { return nil }
            return payload
        }.value
    }

    nonisolated static func save(_ payload: GuideCachePayload) {
        let url = fileURL
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(payload) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    nonisolated static func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}

@MainActor
@Observable
final class EPGGuideViewModel {
    private(set) var channels: [Channel] = []
    private(set) var byTvgID: [String: [EPGProgram]] = [:]
    private(set) var epgDataByID: [Int: EPGData] = [:]
    private(set) var guideRows: [ChannelGuideRow] = []
    private(set) var guideRowsByID: [Channel.ID: ChannelGuideRow] = [:]
    private(set) var isLoading = false
    private(set) var errorMessage: String?

    private let client = DispatcharrClient()
    private var loadGeneration = 0
    private var cachedChannels: [Channel] = []
    private var channelsFetchedAt: Date?
    private let channelsCacheTTL: TimeInterval = 3600
    private var triedDiskCache = false
    private var appliedFingerprints: GuideSnapshotFingerprints?

    func load(
        serverURL: URL?,
        token: String?,
        windowStart: Date,
        windowEnd: Date,
        authManager: AuthManager
    ) async {
        guard let serverURL, var token = token else { return }

        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        errorMessage = nil
        defer {
            if generation == loadGeneration {
                isLoading = false
            }
        }

        // Fast path: render the previous session's guide immediately while the
        // network refresh runs, so cold start isn't gated on the API.
        if channels.isEmpty, !triedDiskCache {
            triedDiskCache = true
            if let cached = await GuideCacheStore.load(maxAge: 24 * 3600) {
                let snapshot = await Self.snapshot(
                    channels: cached.channels,
                    programs: cached.programs,
                    epgDataByID: Dictionary(uniqueKeysWithValues: cached.epgData.map { ($0.id, $0) }),
                    windowStart: windowStart,
                    windowEnd: windowEnd
                )
                if channels.isEmpty {
                    apply(snapshot, generation: generation)
                }
            }
        }

        // A known-expired JWT would 401 every request and force a full retry;
        // refresh it up front instead of paying that doubled round trip.
        if authManager.accessTokenNeedsRefresh,
           let refreshed = try? await authManager.refreshAccessToken(using: client) {
            token = refreshed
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

    private func channelsCachedIfFresh() -> [Channel]? {
        guard !cachedChannels.isEmpty,
              let fetchedAt = channelsFetchedAt,
              Date().timeIntervalSince(fetchedAt) < channelsCacheTTL else { return nil }
        return cachedChannels
    }

    private func fetch(
        serverURL: URL,
        token: String,
        windowStart: Date,
        windowEnd: Date,
        generation: Int
    ) async throws {
        async let epgDataTask = fetchEPGData(serverURL: serverURL, token: token)
        // The grid is the largest request and depends on nothing else — fetch
        // it concurrently instead of serializing it behind channels + epgData.
        async let gridTask = client.fetchEPGGrid(
            startTime: windowStart,
            endTime: windowEnd,
            serverURL: serverURL,
            token: token
        )

        let fetchedChannels: [Channel]
        if let cached = channelsCachedIfFresh() {
            fetchedChannels = cached
        } else {
            let fresh = try await client.fetchChannels(serverURL: serverURL, token: token)
                .sorted(by: Self.channelSort)
            cachedChannels = fresh
            channelsFetchedAt = Date()
            fetchedChannels = fresh
        }

        let fetchedEPGDataByID = try await epgDataTask

        let programs: [EPGProgram]
        do {
            programs = try await gridTask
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
                GuideCacheStore.save(GuideCachePayload(
                    channels: fetchedChannels,
                    programs: [],
                    epgData: Array(fetchedEPGDataByID.values),
                    savedAt: Date()
                ))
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
        GuideCacheStore.save(GuideCachePayload(
            channels: fetchedChannels,
            programs: programs,
            epgData: Array(fetchedEPGDataByID.values),
            savedAt: Date()
        ))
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
        // Skip unchanged properties without doing full collection equality on
        // the main actor. The network refresh usually matches the disk-cache
        // render, and deep comparison here can make the tvOS focus engine feel
        // frozen for several seconds on device.
        let previous = appliedFingerprints
        if previous?.channels != snapshot.fingerprints.channels { channels = snapshot.channels }
        if previous?.byTvgID != snapshot.fingerprints.byTvgID { byTvgID = snapshot.byTvgID }
        if previous?.epgDataByID != snapshot.fingerprints.epgDataByID { epgDataByID = snapshot.epgDataByID }
        if previous?.rows != snapshot.fingerprints.rows {
            guideRows = snapshot.rows
            guideRowsByID = snapshot.rowsByID
        }
        appliedFingerprints = snapshot.fingerprints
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

            let rowsByID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })

            return GuideSnapshot(
                channels: channels,
                byTvgID: byTvgID,
                epgDataByID: epgDataByID,
                rows: rows,
                rowsByID: rowsByID,
                fingerprints: GuideSnapshotFingerprints(
                    channels: fingerprintChannels(channels),
                    byTvgID: fingerprintProgramGroups(byTvgID),
                    epgDataByID: fingerprintEPGData(epgDataByID),
                    rows: fingerprintRows(rows)
                )
            )
        }
        .value
    }

    private nonisolated static func fingerprintChannels(_ channels: [Channel]) -> Int {
        var hasher = Hasher()
        hasher.combine(channels.count)
        for channel in channels {
            hasher.combine(channel)
        }
        return hasher.finalize()
    }

    private nonisolated static func fingerprintProgramGroups(_ groups: [String: [EPGProgram]]) -> Int {
        var hasher = Hasher()
        hasher.combine(groups.count)
        for key in groups.keys.sorted() {
            hasher.combine(key)
            let programs = groups[key] ?? []
            hasher.combine(programs.count)
            for program in programs {
                combine(program, into: &hasher)
            }
        }
        return hasher.finalize()
    }

    private nonisolated static func fingerprintEPGData(_ epgDataByID: [Int: EPGData]) -> Int {
        var hasher = Hasher()
        hasher.combine(epgDataByID.count)
        for key in epgDataByID.keys.sorted() {
            guard let value = epgDataByID[key] else { continue }
            hasher.combine(key)
            hasher.combine(value.id)
            hasher.combine(value.tvgID)
            hasher.combine(value.name)
            hasher.combine(value.iconURL)
        }
        return hasher.finalize()
    }

    private nonisolated static func fingerprintRows(_ rows: [ChannelGuideRow]) -> Int {
        var hasher = Hasher()
        hasher.combine(rows.count)
        for row in rows {
            hasher.combine(row.channel)
            hasher.combine(row.slots.count)
            for slot in row.slots {
                hasher.combine(slot.title)
                hasher.combine(slot.description)
                hasher.combine(slot.start)
                hasher.combine(slot.end)
                hasher.combine(slot.isGap)
                hasher.combine(slot.timeRange)
            }
        }
        return hasher.finalize()
    }

    private nonisolated static func combine(_ program: EPGProgram, into hasher: inout Hasher) {
        hasher.combine(program.id)
        hasher.combine(program.title)
        hasher.combine(program.subTitle)
        hasher.combine(program.description)
        hasher.combine(program.startTime)
        hasher.combine(program.endTime)
        hasher.combine(program.tvgID)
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
