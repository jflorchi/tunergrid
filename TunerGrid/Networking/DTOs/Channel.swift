import Foundation

struct Channel: Codable, Identifiable, Sendable, Hashable {
    let id: Int
    let name: String
    let channelNumber: Double?
    let uuid: String
    let logoID: Int?
    let tvgID: String?
    let epgDataID: Int?
    let isAdult: Bool
    let streams: [Int]

    init(
        id: Int,
        name: String,
        channelNumber: Double?,
        uuid: String,
        logoID: Int?,
        tvgID: String?,
        epgDataID: Int? = nil,
        isAdult: Bool,
        streams: [Int]
    ) {
        self.id = id
        self.name = name
        self.channelNumber = channelNumber
        self.uuid = uuid
        self.logoID = logoID
        self.tvgID = tvgID
        self.epgDataID = epgDataID
        self.isAdult = isAdult
        self.streams = streams
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case channelNumber = "channel_number"
        case uuid
        case logoID = "logo_id"
        case tvgID = "tvg_id"
        case epgDataID = "epg_data_id"
        case isAdult = "is_adult"
        case streams
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        channelNumber = try container.decodeIfPresent(Double.self, forKey: .channelNumber)
        uuid = try container.decode(String.self, forKey: .uuid)
        logoID = try container.decodeIfPresent(Int.self, forKey: .logoID)
        tvgID = try container.decodeIfPresent(String.self, forKey: .tvgID)
        epgDataID = try container.decodeIfPresent(Int.self, forKey: .epgDataID)
        isAdult = try container.decode(Bool.self, forKey: .isAdult)
        streams = try container.decode([Int].self, forKey: .streams)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(channelNumber, forKey: .channelNumber)
        try container.encode(uuid, forKey: .uuid)
        try container.encodeIfPresent(logoID, forKey: .logoID)
        try container.encodeIfPresent(tvgID, forKey: .tvgID)
        try container.encodeIfPresent(epgDataID, forKey: .epgDataID)
        try container.encode(isAdult, forKey: .isAdult)
        try container.encode(streams, forKey: .streams)
    }
}
