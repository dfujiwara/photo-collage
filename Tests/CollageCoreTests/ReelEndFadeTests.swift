@testable import CollageCore
import Testing

@Suite struct ReelEndFadeTests {
    @Test func theFadeLastsASecondOrAThirdOfAShorterSegment() {
        #expect(ReelEndFade(segment: 0...5).length == 1)
        #expect(ReelEndFade(segment: 2...5).length == 1)
        #expect(abs(ReelEndFade(segment: 1...2.5).length - 0.5) < 1e-9)
        #expect(abs(ReelEndFade(segment: 1...1.3).length - 0.1) < 1e-9)
    }

    @Test func theFadeEndsAsTheSegmentEnds() {
        #expect(ReelEndFade(segment: 2...5).span == 4...5)
        let short = ReelEndFade(segment: 1...1.3).span
        #expect(abs(short.lowerBound - 1.2) < 1e-9 && short.upperBound == 1.3, "\(short)")
    }

    @Test func theFrameIsFullyBrightUntilTheFadeAndThenDarkensSteadily() {
        let fade = ReelEndFade(segment: 0...5)
        for time in [0, 2, 3.9, 4] { #expect(fade.brightness(at: time, frameRate: 30) == 1, "\(time)") }
        var previous = 1.0
        for frame in 121...149 {
            let brightness = fade.brightness(at: Double(frame) / 30, frameRate: 30)
            #expect(brightness < previous, "frame \(frame): \(brightness) after \(previous)")
            previous = brightness
        }
        // Halfway from the fade's start to the last frame, at 4.48 s, the frame is half as bright.
        #expect(abs(fade.brightness(at: 4.48333, frameRate: 30) - 0.5) < 0.01)
    }

    @Test func theReelsLastFrameIsBlackWhereverTheEndFalls() {
        // A reel ending on a frame: its last frame starts at 149/30 s.
        #expect(ReelEndFade(segment: 0...5).brightness(at: 149.0 / 30, frameRate: 30) == 0)
        // A three-frame fade ending on a frame (1.3 s): the frames at 1.2333 and 1.2667 s; the last is black.
        let onFrame = ReelEndFade(segment: 1...1.3)
        #expect(onFrame.brightness(at: 38.0 / 30, frameRate: 30) == 0)
        #expect(abs(onFrame.brightness(at: 37.0 / 30, frameRate: 30) - 0.5) < 0.01)
        // Ending between frames (1.31 s), the reel's last frame starts at 1.3 s and is black, and the fade
        // spreads evenly over the frames before it.
        let between = ReelEndFade(segment: 1...1.31)
        #expect(between.brightness(at: 39.0 / 30, frameRate: 30) == 0)
        #expect(abs(between.brightness(at: 38.0 / 30, frameRate: 30) - 0.357) < 0.01)
        // Any time past the last frame's start, as a frame there would show, is black too.
        #expect(between.brightness(at: 1.305, frameRate: 30) == 0)
        #expect(between.brightness(at: 1.31, frameRate: 30) == 0)
    }
}
