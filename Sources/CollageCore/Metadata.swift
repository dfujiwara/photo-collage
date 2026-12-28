import Foundation

/// `photos metadata`: the details of one photo, as plain values read from the library.
public struct PhotoMetadata {
    public let id: String
    public let date: Date
    public let width: Int
    public let height: Int
    public let favorite: Bool
    public let latitude: Double?
    public let longitude: Double?

    public init(id: String, date: Date, width: Int, height: Int, favorite: Bool,
                latitude: Double? = nil, longitude: Double? = nil) {
        self.id = id
        self.date = date
        self.width = width
        self.height = height
        self.favorite = favorite
        self.latitude = latitude
        self.longitude = longitude
    }

    /// As printed by `photos metadata`: `{id, date, width, height, favorite, latitude, longitude}`,
    /// with `date` in ISO 8601 at the given zone's offset and `null` coordinates when there is no location.
    public func json(timeZone: TimeZone = .current) throws -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = timeZone
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(Result(id: id, date: formatter.string(from: date), width: width,
                                             height: height, favorite: favorite,
                                             latitude: latitude, longitude: longitude))
        return String(decoding: data, as: UTF8.self)
    }

    private struct Result: Encodable {
        let id: String
        let date: String
        let width: Int
        let height: Int
        let favorite: Bool
        let latitude: Double?
        let longitude: Double?

        enum CodingKeys: String, CodingKey { case id, date, width, height, favorite, latitude, longitude }

        // Always emit the coordinate keys, as null when absent, so the shape never varies.
        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(id, forKey: .id)
            try container.encode(date, forKey: .date)
            try container.encode(width, forKey: .width)
            try container.encode(height, forKey: .height)
            try container.encode(favorite, forKey: .favorite)
            try container.encode(latitude, forKey: .latitude)
            try container.encode(longitude, forKey: .longitude)
        }
    }
}
