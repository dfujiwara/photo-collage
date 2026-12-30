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
        /// How far below its target the cluster may shrink so the prints keep the size floor.
        public static let clusterShareGive: CGFloat = 0.1
        /// No print's shorter side is less than this share of the canvas's short edge.
        public static let printFloor: CGFloat = 1.0 / 8
        /// The least share of every print's area that the photos and title card above it leave visible.
        public static let visibleShare: CGFloat = 0.6
        /// How many candidate layouts each seed tries, keeping the best-scoring one.
        public static let candidates = 4

        /// The featured cluster's target band for a collage of this many photos: from its target down
        /// to the lowest it may shrink to keep the prints at the floor.
        public static func clusterShare(photoCount: Int) -> ClosedRange<CGFloat> {
            let crowding = CGFloat(min(max(photoCount - fullClusterUpTo, 0), maxPhotos - fullClusterUpTo))
                / CGFloat(maxPhotos - fullClusterUpTo)
            let target = fullClusterShare + (crowdedClusterShare - fullClusterShare) * crowding
            return (target - clusterShareGive)...target
        }
    }
}
