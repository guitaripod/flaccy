import MidgarCore
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// The breath of blocks that stand in for what is on its way. It keeps the time of the clock and not of the block, so one set
/// that takes the place of another goes on where that was.
enum DiscoverBreath {

    private static let duration: CFTimeInterval = 0.8

    static func begin(in blocks: [CALayer]) {
        guard !isStill else { return }
        let whole = 2 * duration
        let start = (CACurrentMediaTime() / whole).rounded(.down) * whole - whole
        for (place, block) in blocks.enumerated() {
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.preferredFrameRateRange = MidgarFrameRate.ambient.range()
            (pulse.fromValue, pulse.toValue, pulse.duration) = (1, 0.45, duration)
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            pulse.beginTime = start + Double(place % 12) * 0.04
            pulse.isRemovedOnCompletion = false
            block.add(pulse, forKey: "breathe")
        }
    }

    private static var isStill: Bool {
        #if canImport(UIKit)
        UIAccessibility.isReduceMotionEnabled
        #else
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #endif
    }
}
