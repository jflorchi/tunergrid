import Foundation
import SwiftUI

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

struct ProgramSlot: Identifiable, Equatable, Sendable {
    let title: String
    let description: String?
    let start: Date
    let end: Date
    let isGap: Bool
    let timeRange: String

    init(title: String, description: String?, start: Date, end: Date, isGap: Bool) {
        self.title = title
        self.description = description
        self.start = start
        self.end = end
        self.isGap = isGap
        self.timeRange = EPGTimeFormatting.range(start: start, end: end)
    }

    var id: TimeInterval { start.timeIntervalSinceReferenceDate }

    var widthPx: CGFloat {
        CGFloat(end.timeIntervalSince(start) / 60) * EPGSchedule.pxPerMin
    }

    var midpoint: Date {
        start.addingTimeInterval(end.timeIntervalSince(start) / 2)
    }
}

enum EPGSchedule {
    static let pxPerMin: CGFloat = 340.0 / 30.0

    static func windowStart(for date: Date) -> Date {
        let bucket: TimeInterval = 30 * 60
        let snapped = floor(date.timeIntervalSinceReferenceDate / bucket) * bucket
        return Date(timeIntervalSinceReferenceDate: snapped)
    }

    static func makeSlots(_ programs: [EPGProgram], from windowStart: Date, to windowEnd: Date) -> [ProgramSlot] {
        var result: [ProgramSlot] = []
        var cursor = windowStart
        let sorted = programs
            .filter { $0.endTime > windowStart && $0.startTime < windowEnd }
            .sorted { $0.startTime < $1.startTime }

        for program in sorted {
            let start = max(program.startTime, cursor, windowStart)
            let end = min(program.endTime, windowEnd)
            guard start < end else { continue }

            if start > cursor {
                result.append(ProgramSlot(title: "No info", description: nil, start: cursor, end: start, isGap: true))
            }

            result.append(
                ProgramSlot(
                    title: program.title,
                    description: programDescription(program),
                    start: start,
                    end: end,
                    isGap: false
                )
            )
            cursor = max(cursor, end)
        }

        if cursor < windowEnd {
            result.append(ProgramSlot(title: "No info", description: nil, start: cursor, end: windowEnd, isGap: true))
        }
        return result
    }

    static func normalizedEPGKey(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func epgKeys(for channel: Channel, epgData: EPGData? = nil) -> [String] {
        var keys: [String] = []
        if let tvgID = channel.tvgID {
            let key = normalizedEPGKey(tvgID)
            if !key.isEmpty { keys.append(key) }
        }
        if let tvgID = epgData?.tvgID {
            let key = normalizedEPGKey(tvgID)
            if !key.isEmpty { keys.append(key) }
        }
        let uuidKey = normalizedEPGKey(channel.uuid)
        if !uuidKey.isEmpty { keys.append(uuidKey) }
        return Array(Set(keys))
    }

    private static func programDescription(_ program: EPGProgram) -> String? {
        [program.description, program.subTitle]
            .compactMap { value -> String? in
                let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed?.isEmpty == false ? trimmed : nil
            }
            .first
    }
}
