import CollageCore
import CoreGraphics
import Testing

private let canvases: [CGSize] = [CGSize(width: 3600, height: 2400), CGSize(width: 2400, height: 3600),
                                  CGSize(width: 2400, height: 2400)]

/// `count` photos of mixed shapes, the first `featured` of them featured.
private func photos(_ count: Int, featured: Int = 1) -> [LayoutPhoto] {
    let shapes: [CGFloat] = [1.5, 0.75, 1, 4.0 / 3, 0.5625]
    return (0..<count).map { LayoutPhoto(aspectRatio: shapes[$0 % shapes.count], featured: $0 < featured) }
}

private func area(_ r: CGRect) -> CGFloat { r.width * r.height }

@Suite struct CollageLayoutTests {
    @Test(arguments: [
        (PrintSize.size6x4, CollageCanvas.landscape, 1800, 1200),
        (.size12x8, .landscape, 3600, 2400),
        (.size18x12, .landscape, 5400, 3600),
        (.size12x8, .portrait, 2400, 3600),
        (.size12x8, .square, 2400, 2400),
    ])
    func printSizesRenderAt300DPI(size: PrintSize, canvas: CollageCanvas, width: Int, height: Int) {
        let pixels = CollageSettings(canvas: canvas, printSize: size).pixelSize
        #expect(pixels.width == width)
        #expect(pixels.height == height)
    }

    @Test(arguments: canvases, 1...20)
    func everyCountFromOneToTwentyFitsInsideTheCanvas(canvas: CGSize, count: Int) {
        for featured in 1...min(3, count) {
            for corner in TitleCorner.allCases {
                let layout = Collage.layout(photos(count, featured: featured), canvas: canvas, titleCorner: corner)
                let bounds = CGRect(origin: .zero, size: canvas)
                #expect(layout.photos.count == count)
                #expect(layout.photos.allSatisfy { bounds.contains($0.frame) && $0.frame.width > 0 && $0.frame.height > 0 },
                        "count \(count), featured \(featured), \(corner)")
                #expect(bounds.contains(layout.titleCard) && !layout.titleCard.isEmpty)
            }
        }
    }

    @Test(arguments: canvases, 2...20)
    func featuredFramesAreLargerThanEveryOtherFrame(canvas: CGSize, count: Int) {
        for featured in 1...min(3, count - 1) {
            for corner in TitleCorner.allCases {
                let layout = Collage.layout(photos(count, featured: featured), canvas: canvas, titleCorner: corner)
                let smallest = layout.photos.prefix(featured).map { area($0.frame) }.min()!
                let largest = layout.photos.dropFirst(featured).map { area($0.frame) }.max()!
                #expect(smallest > largest, "count \(count), featured \(featured), \(corner)")
            }
        }
    }

    @Test(arguments: TitleCorner.allCases)
    func theTitleCardSitsInTheChosenCorner(corner: TitleCorner) {
        let canvas = CGSize(width: 3600, height: 2400)
        let card = Collage.layout(photos(8, featured: 2), canvas: canvas, titleCorner: corner).titleCard
        // Core Graphics coordinates: y grows upward, so "top" is the high-y half.
        let top = card.midY > canvas.height / 2
        let left = card.midX < canvas.width / 2
        switch corner {
        case .topLeft: #expect(top && left)
        case .topRight: #expect(top && !left)
        case .bottomLeft: #expect(!top && left)
        case .bottomRight: #expect(!top && !left)
        }
    }

    @Test func withNothingFeaturedTheFirstPhotoIsFeatured() {
        let canvas = CGSize(width: 3600, height: 2400)
        let unflagged = photos(6, featured: 0)
        #expect(Collage.layout(unflagged, canvas: canvas, titleCorner: .topLeft)
            == Collage.layout(photos(6, featured: 1), canvas: canvas, titleCorner: .topLeft))
    }

    @Test func geometryScalesWithTheCanvasSoADraftMatchesTheFinal() {
        let full = Collage.layout(photos(12, featured: 3), canvas: CGSize(width: 3600, height: 2400),
                                  titleCorner: .bottomRight)
        let draft = Collage.layout(photos(12, featured: 3), canvas: CGSize(width: 1024, height: 2400.0 * 1024 / 3600),
                                   titleCorner: .bottomRight)
        let k = 1024.0 / 3600
        func close(_ a: CGRect, _ b: CGRect, scale k: CGFloat = k) -> Bool {
            abs(a.minX - b.minX * k) < 0.01 && abs(a.minY - b.minY * k) < 0.01
                && abs(a.width - b.width * k) < 0.01 && abs(a.height - b.height * k) < 0.01
        }
        #expect(zip(draft.photos, full.photos).allSatisfy {
            close($0.frame, $1.frame) && close($0.crop, $1.crop, scale: 1) && $0.zIndex == $1.zIndex
        })
        #expect(close(draft.titleCard, full.titleCard))
    }

    @Test func aWidePhotoInASquareFrameIsCroppedToItsCentre() {
        // A 2:1 photo filling a 1:1 frame shows the middle half of its width.
        #expect(Collage.fillCrop(aspectRatio: 2, frame: CGSize(width: 500, height: 500))
            == CGRect(x: 0.25, y: 0, width: 0.5, height: 1))
        // A 1:2 photo filling a 2:1 frame shows the middle quarter of its height.
        #expect(Collage.fillCrop(aspectRatio: 0.5, frame: CGSize(width: 400, height: 200))
            == CGRect(x: 0, y: 0.375, width: 1, height: 0.25))
    }

    @Test(arguments: canvases)
    func everyCropFillsItsFrameWithTheFramesShape(canvas: CGSize) {
        let input = photos(9, featured: 2)
        let layout = Collage.layout(input, canvas: canvas, titleCorner: .topRight)
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        for (photo, placement) in zip(input, layout.photos) {
            let crop = placement.crop
            #expect(unit.insetBy(dx: -1e-9, dy: -1e-9).contains(crop))
            #expect(crop.width == 1 || crop.height == 1)
            // The shown part of the photo has the frame's aspect ratio.
            let shown = crop.width * photo.aspectRatio / crop.height
            #expect(abs(shown - placement.frame.width / placement.frame.height) < 1e-6)
        }
    }
}
