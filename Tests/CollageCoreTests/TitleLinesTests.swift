import CollageCore
import Testing

/// The measure the tests break titles to: one unit per character, spaces included.
private func characters(_ line: String) -> Double { Double(line.count) }

@Suite struct TitleLinesTests {
    @Test func aTitleThatFitsStaysOnOneLine() {
        #expect(TitleLines.balanced("A Summer of Lakes", width: 20, measure: characters) == ["A Summer of Lakes"])
    }

    @Test func aLongTitleBreaksBetweenPhrasesNeverInsideOne() {
        // Greedy wrapping at 15 gives "Costumes, Ice / Cream & a / Christmas Tree", splitting "Ice Cream".
        #expect(
            TitleLines.balanced("Costumes, Ice Cream & a Christmas Tree", width: 15, measure: characters)
                == ["Costumes,", "Ice Cream & a", "Christmas Tree"])
    }

    @Test func aBreakBeforeAnAmpersandOrAndIsPreferred() {
        #expect(
            TitleLines.balanced("Costumes, Ice Cream & a Christmas Tree", width: 20, measure: characters)
                == ["Costumes, Ice Cream", "& a Christmas Tree"])
        #expect(
            TitleLines.balanced("Snow Days and Sledding Hills", width: 20, measure: characters)
                == ["Snow Days", "and Sledding Hills"])
    }

    @Test func aBreakAfterACommaIsPreferred() {
        // "Paint, Pumpkin / Patches" would be more even, but splits the phrase "Pumpkin Patches".
        #expect(
            TitleLines.balanced("Paint, Pumpkin Patches", width: 16, measure: characters)
                == ["Paint,", "Pumpkin Patches"])
    }

    @Test func linesAreBalanced() {
        // One phrase: greedy wrapping would give "A Long Quiet Summer" / "By The Sea".
        #expect(
            TitleLines.balanced("A Long Quiet Summer By The Sea", width: 20, measure: characters)
                == ["A Long Quiet", "Summer By The Sea"])
    }

    @Test func aTitleThatNeedsMoreThanThreeLinesDoesNotFit() {
        #expect(TitleLines.balanced("Pumpkins Paint Snow Lakes", width: 8, measure: characters) == nil)
        #expect(
            TitleLines.balanced("Pumpkins Paint Snow", width: 8, measure: characters)
                == ["Pumpkins", "Paint", "Snow"])
        // A word longer than the measure fits on no line.
        #expect(TitleLines.balanced("Extraordinary", width: 8, measure: characters) == nil)
    }
}
