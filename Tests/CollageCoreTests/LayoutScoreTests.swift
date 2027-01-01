import CollageCore
import CoreGraphics
import Testing

private let square = CGSize(width: 1000, height: 1000)

/// A photo drawn at this frame and tilt, above those with lower `z`.
private func placed(_ frame: CGRect, rotation: CGFloat = 0, z: Int = 0) -> PhotoPlacement {
    PhotoPlacement(
        frame: frame, rotation: rotation, crop: CGRect(x: 0, y: 0, width: 1, height: 1), zIndex: z, border: 10)
}

/// A layout of these photos with a title card too small to matter.
private func layout(_ photos: [PhotoPlacement], card: CGRect = .zero) -> CollageLayout {
    CollageLayout(photos: photos, titleCard: card)
}

@Suite struct LayoutScoreTests {
    @Test func emptyPaperIsTheShareOfTheCanvasNoPhotoNorTheCardCovers() {
        let score = Collage.score(
            layout(
                [placed(CGRect(x: 200, y: 200, width: 600, height: 600))],
                card: CGRect(x: 0, y: 0, width: 100, height: 100)), canvas: square)
        // 36% under the photo and 1% under the card.
        #expect(abs(score.emptyPaper - 0.63) < 0.02, "empty paper \(score.emptyPaper)")
    }

    @Test func lessEmptyPaperScoresHigher() {
        let large = Collage.score(layout([placed(CGRect(x: 200, y: 200, width: 600, height: 600))]), canvas: square)
        let small = Collage.score(layout([placed(CGRect(x: 300, y: 300, width: 400, height: 400))]), canvas: square)
        #expect(large.value > small.value)
    }

    @Test func aPageWeightedToOneCornerIsOffCentreAndScoresLower() {
        let centred = Collage.score(layout([placed(CGRect(x: 300, y: 300, width: 400, height: 400))]), canvas: square)
        let cornered = Collage.score(layout([placed(CGRect(x: 0, y: 0, width: 400, height: 400))]), canvas: square)
        #expect(centred.offCentre < 0.01)
        // The photo's centre is 0.3 of the canvas from its centre on both axes.
        #expect(abs(cornered.offCentre - 0.3 * 2.0.squareRoot()) < 0.01, "off centre \(cornered.offCentre)")
        #expect(centred.value > cornered.value)
    }

    @Test func leastVisibleIsTheShareOfTheMostHiddenPhotoLeftShowing() {
        // The second photo, drawn above, covers the first's right half.
        let below = placed(CGRect(x: 100, y: 100, width: 400, height: 400), z: 0)
        let above = placed(CGRect(x: 300, y: 100, width: 400, height: 400), z: 1)
        let half = Collage.score(layout([below, above]), canvas: square)
        #expect(abs(half.leastVisible - 0.5) < 0.02, "least visible \(half.leastVisible)")
        // The card covers another quarter of the first, at its bottom left.
        let carded = Collage.score(
            layout([below, above], card: CGRect(x: 100, y: 100, width: 200, height: 200)),
            canvas: square)
        #expect(abs(carded.leastVisible - 0.25) < 0.02, "least visible \(carded.leastVisible)")
        let apart = Collage.score(
            layout([below, placed(CGRect(x: 550, y: 100, width: 400, height: 400), z: 1)]),
            canvas: square)
        #expect(apart.leastVisible == 1)
    }

    @Test func aTurnedPhotoAboveHidesOnlyWhatItsTurnedFrameCovers() {
        // A 400 square turned 45 degrees about the first photo's top-right corner is a diamond reaching
        // 283 from that corner, so it covers a right triangle with legs of 283: a quarter of the photo.
        let below = placed(CGRect(x: 100, y: 100, width: 400, height: 400), z: 0)
        let turned = placed(CGRect(x: 300, y: 300, width: 400, height: 400), rotation: .pi / 4, z: 1)
        let score = Collage.score(layout([below, turned]), canvas: square)
        #expect(abs(score.leastVisible - 0.75) < 0.02, "least visible \(score.leastVisible)")
    }

    @Test func aPhotoSharingNothingWithAnotherIsAloneAndScoresLower() {
        // Two photos overlapping by a quarter, and a third sitting by itself.
        let pair = [
            placed(CGRect(x: 100, y: 100, width: 300, height: 300), z: 0),
            placed(CGRect(x: 300, y: 100, width: 300, height: 300), z: 1),
        ]
        let together = Collage.score(
            layout(pair + [placed(CGRect(x: 550, y: 150, width: 200, height: 200), z: 2)]),
            canvas: square)
        let alone = Collage.score(
            layout(pair + [placed(CGRect(x: 650, y: 650, width: 200, height: 200), z: 2)]),
            canvas: square)
        #expect(together.alone == 0 && alone.alone == 1, "\(together.alone), \(alone.alone)")
        // Barely touching is still alone: under 3% of the photo shared.
        let touching = Collage.score(
            layout(pair + [placed(CGRect(x: 595, y: 150, width: 200, height: 200), z: 2)]),
            canvas: square)
        #expect(touching.alone == 1)
        #expect(alone.value < together.value)
    }

    @Test func threePhotosInARowAlongASideLinedUpAcrossItAreAStraightRun() {
        // Three prints in drawing order along the bottom, overlapping each other.
        func row(_ offsets: [CGFloat]) -> CollageLayout {
            layout(
                offsets.enumerated().map { i, dy in
                    placed(CGRect(x: 100 + CGFloat(i) * 250, y: 50 + dy, width: 300, height: 200), z: i)
                })
        }
        #expect(Collage.score(row([0, 0, 0]), canvas: square).straightRuns == 1)
        // Within a tenth of their depth (20) across the side still counts; staggered by more doesn't.
        #expect(Collage.score(row([0, 15, 5]), canvas: square).straightRuns == 1)
        #expect(Collage.score(row([0, 60, 0]), canvas: square).straightRuns == 0)
        // Two in a row are no run.
        #expect(Collage.score(layout(row([0, 0, 0]).photos.prefix(2).map { $0 }), canvas: square).straightRuns == 0)
        #expect(
            Collage.score(row([0, 0, 0]), canvas: square).value < Collage.score(row([0, 60, 0]), canvas: square).value)
    }
}
