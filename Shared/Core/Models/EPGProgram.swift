import Foundation

/// A single EPG program as returned by POST /api/epg/current-programs/ or GET /api/epg/grid/.
/// The API does not include a channel identifier in the response — callers match programs
/// to channels via `Channel.tvgID == EPGProgram.tvgID`.
struct EPGProgram: Codable, Identifiable, Sendable, Equatable {
    let id: String
    let title: String
    let subTitle: String?
    let description: String?
    let startTime: Date
    let endTime: Date
    let tvgID: String?

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case subTitle = "sub_title"
        case description
        case startTime = "start_time"
        case endTime = "end_time"
        case tvgID = "tvg_id"
    }

    init(
        id: String,
        title: String,
        subTitle: String?,
        description: String?,
        startTime: Date,
        endTime: Date,
        tvgID: String?
    ) {
        self.id = id
        self.title = title
        self.subTitle = subTitle
        self.description = description
        self.startTime = startTime
        self.endTime = endTime
        self.tvgID = tvgID
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let intID = try? container.decode(Int.self, forKey: .id) {
            id = String(intID)
        } else {
            id = try container.decode(String.self, forKey: .id)
        }
        title = try container.decode(String.self, forKey: .title)
        subTitle = try container.decodeIfPresent(String.self, forKey: .subTitle)
        description = try container.decodeIfPresent(String.self, forKey: .description)
        startTime = try container.decode(Date.self, forKey: .startTime)
        endTime = try container.decode(Date.self, forKey: .endTime)
        tvgID = try container.decodeIfPresent(String.self, forKey: .tvgID)
    }

    var isCurrentlyAiring: Bool {
        let now = Date()
        return startTime <= now && endTime >= now
    }

    var duration: TimeInterval { endTime.timeIntervalSince(startTime) }
}

struct EPGData: Codable, Identifiable, Sendable, Equatable {
    let id: Int
    let tvgID: String?
    let name: String?
    let iconURL: String?

    enum CodingKeys: String, CodingKey {
        case id
        case tvgID = "tvg_id"
        case name
        case iconURL = "icon_url"
    }
}
