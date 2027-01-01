import FlaccyResonance
import UIKit

/// Something of the player that one picture on the water shows.
struct WaterPiece {
    let subject: UIView
    /// What of it is not in the picture, because the water shows it in another way.
    var without: [UIView] = []
    /// What it is seen through, and how it runs there, when it is longer than its place.
    var window: UIView?
    var slide: ResonanceSlide?
    /// The views in it that a ring lifts in one piece; the rest bends.
    var stiff: [UIView] = []

    /// Makes its picture as it stands now.
    func print(on water: ResonanceWaterView) -> ResonancePrint? {
        Self.leaving(out: without.map(\.layer)) {
            Self.withEvenCorners(in: subject.layer) {
                water.print(
                    of: subject, in: window == nil ? subject.bounds.insetBy(dx: -Self.brim, dy: -Self.brim) : subject.bounds,
                    window: window.map { $0.convert($0.bounds, to: water) }, stiff: stiff, slide: slide
                )
            }
        }
    }

    /// How far what belongs to a view may stand over its edge.
    private static let brim: CGFloat = 12

    /// Hides layers while something is drawn, which neither their views nor the stacks these stand in take notice of.
    private static func leaving<Result>(out layers: [CALayer], _ draw: () -> Result) -> Result {
        let shown = layers.filter { !$0.isHidden }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shown.forEach { $0.isHidden = true }
        let result = draw()
        shown.forEach { $0.isHidden = false }
        CATransaction.commit()
        return result
    }

    /// Draws capsules with quarter circles for ends. On the screen they look the same with the system's continuous corners and
    /// with a radius that is too large for them, but a layer that draws itself leaves a hairline at either end for the one
    /// and turns the capsule inside out for the other.
    private static func withEvenCorners<Result>(in root: CALayer, _ draw: () -> Result) -> Result {
        var capsules: [(layer: CALayer, radius: CGFloat, curve: CALayerCornerCurve)] = []
        func look(_ layer: CALayer) {
            if layer.cornerRadius > 0, layer.cornerRadius * 2 >= min(layer.bounds.width, layer.bounds.height) - 0.5 {
                capsules.append((layer, layer.cornerRadius, layer.cornerCurve))
            }
            layer.sublayers?.forEach(look)
        }
        look(root)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (layer, radius, _) in capsules {
            layer.cornerCurve = .circular
            layer.cornerRadius = min(radius, min(layer.bounds.width, layer.bounds.height) / 2)
        }
        let result = draw()
        for (layer, radius, curve) in capsules {
            layer.cornerCurve = curve
            layer.cornerRadius = radius
        }
        CATransaction.commit()
        return result
    }
}

/// What a piece looks like at a moment, which tells whether the water's picture of it still holds: where it stands, where every
/// layer of it stands and what is on that. Two that are equal look the same on the screen.
struct WaterLook: Equatable {
    /// Whether something in it is moving just now.
    private(set) var isMoving = false
    /// Where it stands on the water, in the screen's pixels.
    private let corner: CGPoint
    /// Stands for everything else there is to see of it.
    private var mark = 0
    /// What is on its layers, held so that nothing new can take the place in memory that stands for it in the mark.
    private var pictures: [AnyObject] = []

    /// The animation that holds the views in their place for a moment as they go under the water, which moves nothing.
    static let holding = "flaccy.water"

    init(of piece: WaterPiece, on water: ResonanceWaterView) {
        let scale = water.screenScale, place = piece.subject.convert(CGPoint.zero, to: water)
        corner = CGPoint(x: place.x * scale, y: place.y * scale)
        var hasher = Hasher()
        hasher.combine(scale)
        if let window = piece.window { Self.combine(window.convert(window.bounds, to: piece.subject), into: &hasher) }
        hasher.combine(piece.slide?.began)
        take(piece.subject.layer, isPiece: true, without: Set(piece.without.map { ObjectIdentifier($0.layer) }), into: &hasher)
        mark = hasher.finalize()
    }

    static func == (one: WaterLook, other: WaterLook) -> Bool {
        one.mark == other.mark && one.isMoving == other.isMoving && one.corner.x.sameOnScreen(as: other.corner.x)
            && one.corner.y.sameOnScreen(as: other.corner.y)
    }

    /// How many whole pixels away the piece stands in `other`, when that is all there is between the two: a picture of it can be
    /// laid there as it is.
    func way(to other: WaterLook) -> (across: Int, down: Int)? {
        guard mark == other.mark, !isMoving, !other.isMoving else { return nil }
        let across = other.corner.x - corner.x, down = other.corner.y - corner.y
        guard across.sameOnScreen(as: across.rounded()), down.sameOnScreen(as: down.rounded()) else { return nil }
        return (Int(across.rounded()), Int(down.rounded()))
    }

    private mutating func take(_ layer: CALayer, isPiece: Bool = false, without: Set<ObjectIdentifier>, into hasher: inout Hasher) {
        guard !layer.isHidden, layer.opacity > 0.001, !without.contains(ObjectIdentifier(layer)) else { return }
        if Self.moves(layer) { isMoving = true }
        Self.combine(layer.bounds, into: &hasher)
        if !isPiece {
            Self.combine(layer.position.x, into: &hasher)
            Self.combine(layer.position.y, into: &hasher)
            Self.combine(layer.affineTransform(), into: &hasher)
        }
        hasher.combine(layer.opacity)
        hasher.combine(layer.cornerRadius)
        hasher.combine(layer.borderWidth)
        hasher.combine(layer.backgroundColor)
        if layer.borderWidth > 0 { hasher.combine(layer.borderColor) }
        if let contents = layer.contents { take(object: contents as AnyObject, into: &hasher) }
        if let shape = layer as? CAShapeLayer { take(shape, into: &hasher) }
        take(layer.delegate, into: &hasher)
        for part in layer.sublayers ?? [] { take(part, without: without, into: &hasher) }
    }

    /// What a view shows that leaves its layer the same when it changes: a layer's own drawing is one object for good.
    private mutating func take(_ view: CALayerDelegate?, into hasher: inout Hasher) {
        switch view {
        case let label as UILabel:
            hasher.combine(label.text)
            hasher.combine(label.textColor)
            hasher.combine(label.font)
        case let image as UIImageView:
            hasher.combine(image.tintColor)
            if let shown = image.image { take(object: shown, into: &hasher) }
        default: break
        }
    }

    private mutating func take(_ shape: CAShapeLayer, into hasher: inout Hasher) {
        if let path = shape.path { take(object: path, into: &hasher) }
        hasher.combine(shape.fillColor)
        hasher.combine(shape.strokeColor)
        hasher.combine(shape.lineWidth)
        hasher.combine(shape.strokeEnd)
    }

    private mutating func take(object: AnyObject, into hasher: inout Hasher) {
        pictures.append(object)
        hasher.combine(ObjectIdentifier(object))
    }

    private static func combine(_ area: CGRect, into hasher: inout Hasher) {
        combine(area.origin.x, into: &hasher)
        combine(area.origin.y, into: &hasher)
        combine(area.size.width, into: &hasher)
        combine(area.size.height, into: &hasher)
    }

    private static func combine(_ length: CGFloat, into hasher: inout Hasher) {
        hasher.combine(length.onScreen)
    }

    private static func combine(_ turn: CGAffineTransform, into hasher: inout Hasher) {
        guard !turn.isIdentity else { return }
        hasher.combine(turn.a)
        hasher.combine(turn.b)
        hasher.combine(turn.c)
        hasher.combine(turn.d)
        hasher.combine(turn.tx)
        hasher.combine(turn.ty)
    }

    /// A symbol that turns into another is drawn by layers of a kind of their own for as long as it takes, which no animation
    /// of theirs tells.
    private static func moves(_ layer: CALayer) -> Bool {
        if let keys = layer.animationKeys(), keys.contains(where: { $0 != holding }) { return true }
        let kind = ObjectIdentifier(type(of: layer))
        if let known = movingKinds[kind] { return known }
        let isMoving = NSStringFromClass(type(of: layer)).hasPrefix("RB")
        movingKinds[kind] = isMoving
        return isMoving
    }

    private static var movingKinds: [ObjectIdentifier: Bool] = [:]
}

extension CALayer {

    /// Ends whatever moves the layer where that was headed, but not what keeps it in its place until the water has taken over
    /// from it or let go.
    func stopMoving() {
        for key in animationKeys() ?? [] where key != WaterLook.holding { removeAnimation(forKey: key) }
    }
}

/// A place worked out twice from the same views differs in its last digits, which nobody can see.
private extension CGFloat {
    var onScreen: CGFloat { (self * 64).rounded() }

    func sameOnScreen(as other: CGFloat) -> Bool { abs(self - other) < 1 / 64 }
}
