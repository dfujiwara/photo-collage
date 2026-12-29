import Foundation

/// The arrangement the agent chose for a collage, read from `compose-collage --plan`: the title
/// card's text and corner, the page, the photos in reading order by Photos ID, and which of them
/// are featured.
public struct LayoutPlan: Codable, Equatable, Sendable {
    public var title: String
    public var subtitle: String
    public var canvas: CollageCanvas
    public var printSize: PrintSize
    /// Photos IDs in reading order.
    public var order: [String]
    /// 1-3 IDs from `order`, drawn large.
    public var featured: [String]
    public var titleCorner: TitleCorner

    public init(title: String, subtitle: String = "", canvas: CollageCanvas = .landscape,
                printSize: PrintSize = .size12x8, order: [String], featured: [String],
                titleCorner: TitleCorner) {
        self.title = title
        self.subtitle = subtitle
        self.canvas = canvas
        self.printSize = printSize
        self.order = order
        self.featured = featured
        self.titleCorner = titleCorner
    }

    public var settings: CollageSettings { CollageSettings(canvas: canvas, printSize: printSize) }

    /// Parses and checks a plan file. Every problem is a `UsageError` saying what to fix.
    /// `subtitle`, `canvas` and `printSize` may be left out (empty, landscape, 12x8).
    public init(json data: Data) throws {
        struct Loose: Decodable {
            let title: String?
            let subtitle: String?
            let canvas: String?
            let printSize: String?
            let order: [String]?
            let featured: [String]?
            let titleCorner: String?
        }
        guard let loose = try? JSONDecoder().decode(Loose.self, from: data) else {
            throw UsageError("The plan must be a JSON object: {title, subtitle, canvas, printSize, order, featured, "
                             + "titleCorner}, with order and featured as arrays of Photos IDs.")
        }
        guard let title = loose.title else { throw UsageError("The plan needs a title.") }
        guard let order = loose.order else { throw UsageError("The plan needs an order: the photo IDs in reading order.") }
        guard let featured = loose.featured else { throw UsageError("The plan needs featured: 1 to 3 IDs from its order.") }
        guard let corner = loose.titleCorner else {
            throw UsageError("The plan needs a titleCorner: \(Self.choices(TitleCorner.self)).")
        }
        self.init(title: title, subtitle: loose.subtitle ?? "",
                  canvas: try Self.choice(loose.canvas, default: .landscape, for: "canvas"),
                  printSize: try Self.choice(loose.printSize, default: .size12x8, for: "printSize"),
                  order: order, featured: featured,
                  titleCorner: try Self.choice(corner, default: .topLeft, for: "titleCorner"))
        try validate()
    }

    /// Checks the photo lists: a non-empty order of at most 20 distinct IDs, and 1-3 featured IDs from it.
    public func validate() throws {
        guard !order.isEmpty else { throw UsageError("The plan's order must list at least one photo ID.") }
        guard order.count <= Collage.maxPhotos else {
            throw UsageError("The plan's order lists \(order.count) photos; a collage holds at most \(Collage.maxPhotos).")
        }
        var seen: Set<String> = []
        for id in order where !seen.insert(id).inserted {
            throw UsageError("The plan's order lists \(id) more than once.")
        }
        guard (1...Collage.maxFeatured).contains(featured.count) else {
            throw UsageError("The plan must feature 1 to \(Collage.maxFeatured) photos; it features \(featured.count).")
        }
        guard Set(featured).count == featured.count else { throw UsageError("The plan features a photo more than once.") }
        for id in featured where !seen.contains(id) {
            throw UsageError("Featured photo \(id) is not in the plan's order.")
        }
    }

    private static func choices<T: RawRepresentable & CaseIterable>(_: T.Type) -> String where T.RawValue == String {
        T.allCases.map(\.rawValue).joined(separator: ", ")
    }

    static func choice<T: RawRepresentable & CaseIterable>(
        _ value: String?, default fallback: T, for name: String
    ) throws -> T where T.RawValue == String {
        guard let value else { return fallback }
        guard let choice = T(rawValue: value) else {
            throw UsageError("\(name) must be one of: \(choices(T.self)).")
        }
        return choice
    }
}
