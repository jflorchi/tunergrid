import Foundation
import Testing
@testable import TunerGrid

@Suite("EPG Schedule")
struct EPGScheduleTests {
    @Test("overlapping programs do not move the slot cursor backward")
    func overlappingProgramsDoNotOverlapSlots() {
        let windowStart = Date(timeIntervalSince1970: 0)
        let windowEnd = Date(timeIntervalSince1970: 60 * 60)
        let first = EPGProgram(
            id: "1",
            title: "First",
            subTitle: nil,
            description: nil,
            startTime: windowStart,
            endTime: Date(timeIntervalSince1970: 45 * 60),
            tvgID: "station"
        )
        let second = EPGProgram(
            id: "2",
            title: "Second",
            subTitle: nil,
            description: nil,
            startTime: Date(timeIntervalSince1970: 30 * 60),
            endTime: windowEnd,
            tvgID: "station"
        )

        let slots = EPGSchedule.makeSlots([first, second], from: windowStart, to: windowEnd)

        #expect(slots.map(\.title) == ["First", "Second"])
        #expect(slots[0].end == slots[1].start)
        #expect(slots[1].start == first.endTime)
    }

    @Test("channel EPG keys include normalized tvg id and uuid")
    func channelEPGKeysAreNormalized() {
        let channel = Channel(
            id: 1,
            name: "Test",
            channelNumber: nil,
            uuid: " ABCD ",
            logoID: nil,
            tvgID: " Station.ID ",
            isAdult: false,
            streams: []
        )

        let keys = Set(EPGSchedule.epgKeys(for: channel))

        #expect(keys == ["station.id", "abcd"])
    }

    @Test("channel EPG keys include assigned EPG data tvg id")
    func channelEPGKeysIncludeAssignedEPGData() {
        let channel = Channel(
            id: 1,
            name: "Test",
            channelNumber: nil,
            uuid: "abcd",
            logoID: nil,
            tvgID: nil,
            epgDataID: 99,
            isAdult: false,
            streams: []
        )
        let epgData = EPGData(id: 99, tvgID: " Station.ID ", name: "Station", iconURL: nil)

        let keys = Set(EPGSchedule.epgKeys(for: channel, epgData: epgData))

        #expect(keys == ["station.id", "abcd"])
    }
}
