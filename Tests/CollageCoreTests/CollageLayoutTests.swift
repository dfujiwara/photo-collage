import CollageCore
import CoreGraphics
import Testing

private func settings(_ layout: CollageLayout = .grid, _ canvas: CollageCanvas = .landscape,
                      _ size: PrintSize = .size6x4) -> CollageSettings {
    CollageSettings(layout: layout, canvas: canvas, printSize: size, background: .white)
}

@Suite struct CollageLayoutTests {
    @Test(arguments: [
        (PrintSize.size6x4, CollageCanvas.landscape, 1800, 1200),
        (.size12x8, .landscape, 3600, 2400),
        (.size18x12, .landscape, 5400, 3600),
        (.size12x8, .portrait, 2400, 3600),
        (.size12x8, .square, 2400, 2400),
    ])
    func printSizesRenderAt300DPI(size: PrintSize, canvas: CollageCanvas, width: Int, height: Int) {
        let pixels = settings(.grid, canvas, size).pixelSize
        #expect(pixels.width == width)
        #expect(pixels.height == height)
    }

    @Test func singlePhotoFillsTheCanvasInsideAMargin() {
        // 6x4 in landscape is 1800x1200 px; the margin and gaps are 21 px at that size.
        #expect(Collage.tiles(count: 1, settings: settings()) == [CGRect(x: 21, y: 21, width: 1758, height: 1158)])
    }

    @Test func fourPhotosFormATwoByTwoGridOfEqualSeparatedTiles() {
        let tiles = Collage.tiles(count: 4, settings: settings())
        #expect(tiles.count == 4)
        #expect(Set(tiles.map(\.size.width)) == [868])
        #expect(Set(tiles.map(\.size.height)) == [568])
        #expect(Set(tiles.map(\.minX)).count == 2)
        #expect(Set(tiles.map(\.minY)).count == 2)
        // Reading order: the first tile is top-left (Core Graphics y grows upward).
        #expect(tiles[0].minX < tiles[1].minX && tiles[0].minY == tiles[1].minY)
        #expect(tiles[2].minY < tiles[0].minY)
        assertSeparatedAndInside(tiles, canvas: CGRect(x: 0, y: 0, width: 1800, height: 1200), gap: 21)
    }

    @Test(arguments: [CollageCanvas.landscape, .portrait, .square], [2, 5, 20])
    func heroGivesTheFirstPhotoTheLargestTile(canvas: CollageCanvas, count: Int) {
        let s = settings(.hero, canvas, .size12x8)
        let tiles = Collage.tiles(count: count, settings: s)
        #expect(tiles.count == count)
        let area = { (r: CGRect) in r.width * r.height }
        #expect(tiles.dropFirst().allSatisfy { area($0) < area(tiles[0]) })
        let pixels = s.pixelSize
        assertSeparatedAndInside(tiles, canvas: CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height), gap: 42)
    }

    @Test(arguments: [CollageCanvas.landscape, .portrait, .square], 1...20)
    func gridTilesNeverOverlapOrLeaveTheCanvas(canvas: CollageCanvas, count: Int) {
        let s = settings(.grid, canvas, .size18x12)
        let tiles = Collage.tiles(count: count, settings: s)
        #expect(tiles.count == count)
        let pixels = s.pixelSize
        assertSeparatedAndInside(tiles, canvas: CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height), gap: 63)
    }

    @Test func wideImageIsLetterboxedInASquareTile() {
        let fitted = Collage.fit(CGSize(width: 3000, height: 2000), in: CGRect(x: 0, y: 0, width: 1000, height: 1000))
        #expect(fitted.minX == 0 && fitted.width == 1000)
        #expect(abs(fitted.height - 666.667) < 0.01)
        #expect(abs(fitted.midY - 500) < 0.01)
    }

    @Test func tallImageIsPillarboxedAndCentered() {
        let fitted = Collage.fit(CGSize(width: 1000, height: 2000), in: CGRect(x: 100, y: 100, width: 400, height: 400))
        #expect(fitted == CGRect(x: 200, y: 100, width: 200, height: 400))
    }
}

private func assertSeparatedAndInside(_ tiles: [CGRect], canvas: CGRect, gap: CGFloat,
                                      sourceLocation: SourceLocation = #_sourceLocation) {
    let inner = canvas.insetBy(dx: gap, dy: gap)
    for (i, a) in tiles.enumerated() {
        #expect(inner.contains(a), "tile \(i) \(a) leaves the margin", sourceLocation: sourceLocation)
        for b in tiles[(i + 1)...] {
            #expect(!a.insetBy(dx: -gap / 2 + 0.5, dy: -gap / 2 + 0.5).intersects(b.insetBy(dx: -gap / 2 + 0.5, dy: -gap / 2 + 0.5)),
                    "tiles \(a) and \(b) are closer than the gap", sourceLocation: sourceLocation)
        }
    }
}
