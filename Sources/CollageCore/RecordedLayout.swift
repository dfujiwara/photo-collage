import CoreGraphics
import Foundation

/// A rectangle in unit coordinates: on the canvas, x and width are fractions of the canvas's width
/// and y and height of its height (origin bottom-left); for a crop, fractions of the upright photo.
public struct UnitRect: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    init(_ rect: CGRect, in size: CGSize = CGSize(width: 1, height: 1)) {
        self.init(x: rect.minX / size.width, y: rect.minY / size.height,
                  width: rect.width / size.width, height: rect.height / size.height)
    }

    func rect(in size: CGSize = CGSize(width: 1, height: 1)) -> CGRect {
        CGRect(x: x * size.width, y: y * size.height, width: width * size.width, height: height * size.height)
    }
}

/// A collage arrangement that does not depend on the canvas's pixel size: every photo, by Photos ID,
/// with its placement in canvas-relative unit coordinates, and the title card. Drawing it on a draft
/// and on the full-size canvas puts every photo in the same place.
public struct RecordedLayout: Codable, Equatable, Sendable {
    public struct Photo: Codable, Equatable, Sendable {
        public var id: String
        public var frame: UnitRect
        /// Radians, counter-clockwise about the frame's centre.
        public var rotation: Double
        /// The part of the upright photo shown, in the photo's unit coordinates.
        public var crop: UnitRect
        public var zIndex: Int
        /// The print border, as a fraction of the canvas's short edge.
        public var border: Double
    }

    public var photos: [Photo]
    public var titleCard: UnitRect

    public var ids: [String] { photos.map(\.id) }

    /// Records `layout`, drawn on a canvas of `canvas`, for photos with the given IDs.
    init(_ layout: CollageLayout, ids: [String], canvas: CGSize) {
        let edge = min(canvas.width, canvas.height)
        photos = zip(ids, layout.photos).map { id, placement in
            Photo(id: id, frame: UnitRect(placement.frame, in: canvas), rotation: Double(placement.rotation),
                  crop: UnitRect(placement.crop), zIndex: placement.zIndex, border: Double(placement.border / edge))
        }
        titleCard = UnitRect(layout.titleCard, in: canvas)
    }

    /// The placements on a canvas of this size.
    func layout(on canvas: CGSize) -> CollageLayout {
        let edge = min(canvas.width, canvas.height)
        return CollageLayout(photos: photos.map { photo in
            PhotoPlacement(frame: photo.frame.rect(in: canvas), rotation: CGFloat(photo.rotation),
                           crop: photo.crop.rect(), zIndex: photo.zIndex, border: CGFloat(photo.border) * edge)
        }, titleCard: titleCard.rect(in: canvas))
    }

    /// The same layout with only the photos whose IDs are kept.
    func keeping(_ ids: Set<String>) -> RecordedLayout {
        var kept = self
        kept.photos.removeAll { !ids.contains($0.id) }
        return kept
    }
}

/// The file `compose-collage --draft` writes beside a draft, named after the whole draft file name
/// (draft1.jpg gets draft1.jpg.layout.json): the plan, the seed and the arrangement drawn.
/// `--layout-from` renders the final collage from it, so the final matches the draft exactly.
public struct LayoutFile: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version = LayoutFile.currentVersion
    /// The plan, with `featured` the photos the draft actually drew large.
    public var plan: LayoutPlan
    public var seed: Int
    public var layout: RecordedLayout

    public init(plan: LayoutPlan, seed: Int, layout: RecordedLayout) {
        self.plan = plan
        self.seed = seed
        self.layout = layout
    }

    public func write(to file: URL) throws {
        do {
            try JSONOutput.data(self, pretty: true).write(to: file, options: .atomic)
        } catch {
            throw CollageError.cannotWrite(file.path)
        }
    }

    /// Reads a layout file; anything else is a `UsageError` naming `name`.
    public static func read(from file: URL, name: String? = nil) throws -> LayoutFile {
        guard let data = FileManager.default.contents(atPath: file.path) else {
            throw UsageError("Could not read the --layout-from file \(name ?? file.path).")
        }
        guard let layout = try? JSONDecoder().decode(LayoutFile.self, from: data),
              layout.version == currentVersion, (try? layout.plan.validate()) != nil else {
            throw UsageError("\(name ?? file.path) is not a layout file written by compose-collage --draft.")
        }
        return layout
    }
}
