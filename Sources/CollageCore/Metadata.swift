import Foundation

/// `photos metadata`: the details of one photo or clip, as plain values read from the library.
public struct PhotoMetadata {
    public let id: String
    public let date: Date
    public let width: Int
    public let height: Int
    public let favorite: Bool
    public let latitude: Double?
    public let longitude: Double?
    /// `.photo` for a still image; `.video` or `.live` for a clip.
    public let kind: MediaKind
    /// A clip's length; nil for a photo. A live clip's is estimated only when its motion could not be
    /// measured.
    public let length: ClipLength?

    public init(id: String, date: Date, width: Int, height: Int, favorite: Bool,
                latitude: Double? = nil, longitude: Double? = nil, kind: MediaKind = .photo, length: ClipLength? = nil) {
        self.id = id
        self.date = date
        self.width = width
        self.height = height
        self.favorite = favorite
        self.latitude = latitude
        self.longitude = longitude
        self.kind = kind
        self.length = length
    }

    /// As printed by `photos metadata`: `{id, date, width, height, favorite, latitude, longitude}`,
    /// with `date` in ISO 8601 at the given zone's offset and `null` coordinates when there is no location.
    /// A clip also has `kind` and `duration`, and a live clip `durationEstimated`; a photo prints as it
    /// did before clips existed.
    public func json(timeZone: TimeZone = .current) throws -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = timeZone
        return try JSONOutput.string(Result(id: id, date: formatter.string(from: date), width: width,
                                            height: height, favorite: favorite,
                                            latitude: latitude, longitude: longitude,
                                            kind: kind.isClip ? kind : nil, duration: length?.seconds,
                                            durationEstimated: length?.estimatedFlag(for: kind)))
    }

    private struct Result: Encodable {
        let id: String
        let date: String
        let width: Int
        let height: Int
        let favorite: Bool
        let latitude: Double?
        let longitude: Double?
        let kind: MediaKind?
        let duration: Double?
        let durationEstimated: Bool?

        enum CodingKeys: String, CodingKey {
            case id, date, width, height, favorite, latitude, longitude, kind, duration, durationEstimated
        }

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
            try container.encodeIfPresent(kind, forKey: .kind)
            try container.encodeIfPresent(duration, forKey: .duration)
            try container.encodeIfPresent(durationEstimated, forKey: .durationEstimated)
        }
    }
}
