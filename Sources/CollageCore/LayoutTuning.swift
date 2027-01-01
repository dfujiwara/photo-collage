import CoreGraphics

extension Collage {
    /// The layout's tuning constants, named in one place so a visual check of drafts can adjust them.
    public enum Tuning {
        /// The featured cluster's target share of the canvas (the area of the box round the featured
        /// frames over the canvas's): `fullClusterShare` with up to `fullClusterUpTo` photos, falling evenly to
        /// `crowdedClusterShare` at `Collage.maxPhotos`, so a crowded collage keeps readable prints.
        public static let fullClusterShare: CGFloat = 0.55
        public static let fullClusterUpTo = 8
        public static let crowdedClusterShare: CGFloat = 0.40
        /// How far below its target share the cluster may fall, where the ring cannot thin further without
        /// taking its prints under the size floor.
        public static let clusterShareLeeway: CGFloat = 0.1
        /// No print's shorter side is less than this share of the canvas's short edge.
        public static let printFloor: CGFloat = 1.0 / 8
        /// The least share of every photo's area, featured photos and prints alike, that the photos and
        /// title card above it leave visible.
        public static let visibleShare: CGFloat = 0.6
        /// The share of the first featured photo's side that each of two others tucked at its two corners
        /// takes: a little over half, so they meet over each other in the middle. Shared that way, three
        /// featured photos leave two half corners of their box bare, on one side, where an L leaves a
        /// whole corner, which the prints beside it cannot fill.
        public static let sharedSideSpan: CGFloat = 0.55
        /// How many candidate layouts each seed tries, keeping the best-scoring one.
        public static let candidates = 4
        /// How much each part of a candidate's `LayoutScore` weighs: its empty paper and how far off
        /// centre the page is count against it, and its most hidden photo's visible share for it.
        public static let emptyPaperWeight = 1.0
        public static let offCentreWeight = 1.0
        public static let leastVisibleWeight = 0.5
        /// How much each photo alone, and each strip of prints lined up along a side, counts against a
        /// candidate: more than the shares can differ between candidates, so the layout keeps one
        /// without them where one of its candidates has none, and the fewest otherwise.
        public static let aloneWeight = 1.0
        public static let straightRunWeight = 0.5

        /// The featured cluster's target band for a collage of this many photos: from its target down
        /// to the lowest it may shrink to keep the prints at the floor.
        public static func clusterShare(photoCount: Int) -> ClosedRange<CGFloat> {
            let crowding =
                CGFloat(min(max(photoCount - fullClusterUpTo, 0), maxPhotos - fullClusterUpTo))
                / CGFloat(maxPhotos - fullClusterUpTo)
            let target = fullClusterShare + (crowdedClusterShare - fullClusterShare) * crowding
            return (target - clusterShareLeeway)...target
        }
    }
}
