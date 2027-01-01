/// How a title breaks into lines on the title card and the reel's opening title: between phrases,
/// into lines of even length, and in as few lines as that allows.
///
/// A phrase is a run of words not separated by punctuation or by "&" or "and", so a break after a
/// comma or before "&" falls between phrases, and a break between "Ice" and "Cream" falls inside one.
public enum TitleLines {
    /// The most lines a title is broken into before its lettering has to shrink.
    public static let maxLines = 3

    /// The title broken into at most `maxLines` lines that each measure no more than `width`, or nil
    /// when no break fits, so the lettering must shrink. Of the breaks that fit, the one with the
    /// fewest breaks inside a phrase wins, then the one with the fewest lines, then the one whose
    /// lines are most even.
    public static func balanced(_ title: String, width: Double, measure: (String) -> Double) -> [String]? {
        let words = title.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        var best: (cost: Cost, lines: [String])?
        for ends in lineEnds(count: words.count, lines: min(maxLines, words.count)) {
            var start = 0
            let lines = ends.map { end in
                defer { start = end }
                return words[start..<end].joined(separator: " ")
            }
            let widths = lines.map(measure)
            guard widths.allSatisfy({ $0 <= width }) else { continue }
            let mean = widths.reduce(0, +) / Double(widths.count)
            let cost = Cost(
                insidePhrase: ends.dropLast().filter { !isBetweenPhrases(words, after: $0) }.count,
                lines: lines.count,
                unevenness: widths.reduce(0) { $0 + ($1 - mean) * ($1 - mean) })
            if best.map({ cost < $0.cost }) ?? true { best = (cost, lines) }
        }
        return best?.lines
    }

    private struct Cost: Comparable {
        var insidePhrase: Int
        var lines: Int
        var unevenness: Double

        static func < (a: Cost, b: Cost) -> Bool {
            (a.insidePhrase, a.lines, a.unevenness) < (b.insidePhrase, b.lines, b.unevenness)
        }
    }

    /// Every way to split `count` words into 1 to `lines` lines, each as the index one past every
    /// line's last word.
    private static func lineEnds(count: Int, lines: Int) -> [[Int]] {
        guard lines > 1 else { return [[count]] }
        var splits = [[count]]
        for first in 1..<count {
            splits += lineEnds(count: count - first, lines: lines - 1).map { [first] + $0.map { $0 + first } }
        }
        return splits
    }

    /// Whether a break after `words[index - 1]` falls between phrases: after punctuation, or before
    /// "&", "and" or a dash.
    private static func isBetweenPhrases(_ words: [String], after index: Int) -> Bool {
        let before = words[index - 1]
        let next = words[index]
        if let last = before.last, last.isPunctuation, !"'’\"”".contains(last) { return true }
        return ["&", "and", "–", "—", "-"].contains(next.lowercased())
    }
}
