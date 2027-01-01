import Foundation

/// Divides a reel's target length among its clips and picks each one's best-scoring stretch.
enum ReelSegmentChoice {
    /// A clip's share of the reel is at least this long, or the whole clip when it is shorter...
    static let shortestShare = 2.0
    /// ...and grows up to this long when the clips run short. It never exceeds the clip itself.
    static let longestShare = 5.0
    /// Clips shorter than this, in seconds, are left out.
    static let shortestClip = 1.0
    /// The unusable threshold, on the scorer's 0-to-1 scale: a clip whose best stretch scores below
    /// this, on average, has nothing worth playing and is left out as `no_usable_segment`. 0.05 sits
    /// just above what a blank or fully blurred frame scores (a flat grey frame comes out under it),
    /// so only clips with next to no detail fall under it; dim or soft but watchable seconds stay in,
    /// and lose to better ones on rank.
    static let unusable = 0.05
    /// Segment starts are tried this far apart, in seconds.
    static let step = 0.05

    struct Candidate {
        var id: String
        var length: Double
        /// The plan's own segment, kept as written.
        var fixed: Segment?
        var scores: [FrameScore]
    }

    struct Choice {
        var clips: [ReelEdit.Clip]
        var notUsed: [ReelClipFailure]
    }

    static func choose(_ candidates: [Candidate], target: Double) -> Choice {
        var notUsed: [ReelClipFailure] = []
        // Each scored clip's best score: the mean score of its best stretch at the shortest share.
        var bestScore: [String: Double] = [:]
        for candidate in candidates where candidate.fixed == nil {
            let best = bestStretch(of: candidate, seconds: min(candidate.length, shortestShare))
            if best.score < unusable {
                notUsed.append(.noUsableSegment(candidate.id))
            } else {
                bestScore[candidate.id] = best.score
            }
        }
        let fixedTotal = candidates.compactMap(\.fixed).reduce(0) { $0 + $1.duration }
        let room = max(0, target - fixedTotal)
        // Keep the best-scoring clips while they fit at the shortest share; leave out the rest.
        let ranked = candidates.enumerated().filter { bestScore[$0.element.id] != nil }
            .sorted { (bestScore[$0.element.id]!, -$0.offset) > (bestScore[$1.element.id]!, -$1.offset) }
            .map(\.element)
        var kept: Set<String> = []
        var needed = 0.0
        var full = false
        for candidate in ranked {
            let floor = min(candidate.length, shortestShare)
            full = full || needed + floor > room + 1e-9
            if full {
                notUsed.append(.noRoom(candidate.id, target: target))
            } else {
                kept.insert(candidate.id)
                needed += floor
            }
        }
        let usable = candidates.filter { $0.fixed != nil || kept.contains($0.id) }
        let scored = usable.filter { $0.fixed == nil }
        let shares = divide(room, among: scored.map { (weight: 0.5 + bestScore[$0.id]!, length: $0.length) })

        var clips: [ReelEdit.Clip] = []
        var index = 0
        for candidate in usable {
            if let fixed = candidate.fixed {
                clips.append(ReelEdit.Clip(id: candidate.id, segment: fixed))
                continue
            }
            let seconds = shares[index]
            index += 1
            let start = bestStretch(of: candidate, seconds: seconds).start
            clips.append(
                ReelEdit.Clip(
                    id: candidate.id, start: start.toMilliseconds,
                    end: (start + seconds).toMilliseconds))
        }
        return Choice(clips: clips, notUsed: notUsed)
    }

    /// Shares of `total` seconds in proportion to each clip's weight, each between the shortest and
    /// longest share and never longer than its clip. When the clips run short every clip gets as much
    /// as it can, and the shares fall short of `total`. `choose` leaves out clips until every share
    /// can be at least the shortest.
    static func divide(_ total: Double, among clips: [(weight: Double, length: Double)]) -> [Double] {
        guard !clips.isEmpty else { return [] }
        func shares(_ scale: Double) -> [Double] {
            clips.map { clip in
                min(max(scale * clip.weight, min(clip.length, shortestShare)), min(clip.length, longestShare))
            }
        }
        var low = 0.0
        var high = longestShare / clips.map(\.weight).min()!
        guard shares(high).reduce(0, +) > total else { return shares(high) }
        for _ in 0..<60 {
            let middle = (low + high) / 2
            if shares(middle).reduce(0, +) < total { low = middle } else { high = middle }
        }
        return shares(high)
    }

    /// The start and mean score of the best `seconds`-long stretch of a clip. Among equally good
    /// stretches, the one nearest the middle of the clip.
    static func bestStretch(of candidate: Candidate, seconds: Double) -> (start: Double, score: Double) {
        let latest = max(0, candidate.length - seconds)
        let middle = latest / 2
        var best = (start: middle, score: -1.0)
        for start in stride(from: 0.0, through: latest + 1e-9, by: step).map({ min($0, latest) }) + [middle] {
            let inside = candidate.scores.filter { $0.time >= start - 1e-9 && $0.time <= start + seconds + 1e-9 }
            let score = inside.isEmpty ? 0 : inside.reduce(0) { $0 + $1.score } / Double(inside.count)
            if score > best.score + 1e-9
                || (abs(score - best.score) <= 1e-9 && abs(start - middle) < abs(best.start - middle))
            {
                best = (start, score)
            }
        }
        return best
    }
}
