import Foundation

extension PlayOn {

    /// Where a cover that was let go of lands: on the place under it, or, when it was thrown, on the nearest place along its
    /// way.
    public enum Throw {

        /// Slower than this, in points a second, a cover was put down rather than thrown.
        public static let slowest: CGFloat = 320
        /// How far off its way a place may lie, as the cosine of the angle between the two.
        private static let aim: CGFloat = 0.8
        /// How much more a place costs for lying off the way than for lying far along it.
        private static let sideways: CGFloat = 12

        /// The index into `places` of where a cover let go at `point` with `velocity` lands, nil when it goes back.
        public static func landing(from point: CGPoint, velocity: CGPoint, on places: [CGRect]) -> Int? {
            if let under = places.firstIndex(where: { $0.contains(point) }) { return under }
            let speed = hypot(velocity.x, velocity.y)
            guard speed >= slowest else { return nil }
            let inTheWay = places.indices.compactMap { index -> (index: Int, cost: CGFloat)? in
                let way = CGPoint(x: places[index].midX - point.x, y: places[index].midY - point.y)
                let distance = hypot(way.x, way.y)
                guard distance > 0 else { return (index, 0) }
                let straightness = (way.x * velocity.x + way.y * velocity.y) / (distance * speed)
                return straightness >= aim ? (index, distance * (1 + sideways * (1 - straightness))) : nil
            }
            return inTheWay.min { $0.cost < $1.cost }?.index
        }
    }
}
