import CryptoKit
import Foundation

/// A summary of the Photos library's state, for checking that a run left it unchanged: taken
/// before and after, the two are equal unless an item or album was added, removed or edited.
public struct LibraryFingerprint {
    public struct Asset {
        public let id: String
        /// When Photos last recorded a change to the item; nil if it never has.
        public let modified: Date?
        public let favorite: Bool
        public let hidden: Bool

        public init(id: String, modified: Date?, favorite: Bool, hidden: Bool) {
            self.id = id
            self.modified = modified
            self.favorite = favorite
            self.hidden = hidden
        }
    }

    public struct Album {
        public let id: String
        public let title: String
        public let assetCount: Int

        public init(id: String, title: String, assetCount: Int) {
            self.id = id
            self.title = title
            self.assetCount = assetCount
        }
    }

    public let assets: [Asset]
    public let albums: [Album]

    public init(assets: [Asset], albums: [Album]) {
        self.assets = assets
        self.albums = albums
    }

    /// `{albums, assets, digest, lastModified}` as printed by `photos fingerprint`: the counts,
    /// a SHA-256 over every item's and album's state (independent of fetch order), and the
    /// latest modification time in UTC (null for an empty library).
    public func json() throws -> String {
        let iso = ISO8601DateFormatter()
        func time(_ date: Date?) -> String { date.map(iso.string(from:)) ?? "-" }
        // Tabs and newlines separate fields and records; IDs and titles are escaped as JSON
        // strings so no value can run into the next one.
        func quoted(_ text: String) -> String {
            String(decoding: (try? JSONEncoder().encode(text)) ?? Data(), as: UTF8.self)
        }
        let records = assets.map { "asset\t\(quoted($0.id))\t\(time($0.modified))\t\($0.favorite)\t\($0.hidden)" }
            + albums.map { "album\t\(quoted($0.id))\t\(quoted($0.title))\t\($0.assetCount)" }
        let digest = SHA256.hash(data: Data(records.sorted().joined(separator: "\n").utf8))
            .map { String(format: "%02x", $0) }.joined()

        struct Summary: Encodable {
            let albums: Int
            let assets: Int
            let digest: String
            let lastModified: String?

            func encode(to encoder: Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(albums, forKey: .albums)
                try container.encode(assets, forKey: .assets)
                try container.encode(digest, forKey: .digest)
                try container.encode(lastModified, forKey: .lastModified)
            }

            enum CodingKeys: String, CodingKey { case albums, assets, digest, lastModified }
        }
        let latest = assets.compactMap(\.modified).max()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(Summary(albums: albums.count, assets: assets.count, digest: digest,
                                              lastModified: latest.map(iso.string(from:))))
        return String(decoding: data, as: UTF8.self)
    }
}
