import Foundation
import Metal
import MidgarCore
import QuartzCore

/// Drives the paywall header's light on a thread of its own, from a `CAMetalDisplayLink` asked for one rate, so a
/// sheet sliding in, offers loading and the proof counts arriving on the main thread never cost it a frame.
///
/// The main thread only hands it facts: whether music plays, how loud it is, the stage's size and where the cover
/// sits. The thread turns them into motion: the light eases between calm and lively instead of jumping, flows
/// faster while music plays, and sends rings outward only then. With Reduce Motion it draws one still frame.
nonisolated final class PaywallHeaderLoop: NSObject, CAMetalDisplayLinkDelegate, @unchecked Sendable {
    private let renderer: PaywallHeaderRenderer
    private let layer: CAMetalLayer
    private let stillFrame: Bool
    private let lock = NSLock()
    private var thread: Thread?
    private var link: CAMetalDisplayLink?
    private var rate: Float
    private var geometry = PaywallHeaderGeometry()
    private var playing = false
    private var level: Float = 0
    private var motion = PaywallHeaderFrame(flow: 0, rings: 0, energy: 0, level: 0, fade: 0)
    private var lastTimestamp: CFTimeInterval?
    private var drewStill = false
    private var coverGeneration = 0
    private var pacing = Pacing()

    /// Counts the frames the link delivered and those that came late, for the log line the header leaves when it
    /// goes, which is how a run on a device says whether the light kept its rate.
    private struct Pacing {
        var frames = 0
        var late = 0
        var longestGap: CFTimeInterval = 0
        var first: CFTimeInterval?
        var last: CFTimeInterval?

        mutating func note(_ timestamp: CFTimeInterval, rate: Float) {
            if let last {
                let gap = timestamp - last
                longestGap = max(longestGap, gap)
                if gap > 1.25 / Double(rate) { late += 1 }
            } else {
                first = timestamp
            }
            last = timestamp
            frames += 1
        }

        func summary(rate: Float) -> String {
            guard let first, let last, last > first else { return "\(frames) frames" }
            let fps = Double(frames - 1) / (last - first)
            return String(format: "%.1f fps of %.0f asked, %d frames, %d late, longest gap %.1f ms", fps, rate, frames, late, longestGap * 1000)
        }
    }

    /// How long the light takes to fade in when the header first draws.
    private static let fadeIn: Float = 0.9
    /// Where a still frame's flow stands: far enough in that the light has its shape.
    private static let stillFlow: Float = 7

    init(renderer: PaywallHeaderRenderer, layer: CAMetalLayer, rate: Float, stillFrame: Bool) {
        self.renderer = renderer
        self.layer = layer
        self.rate = rate
        self.stillFrame = stillFrame
        if stillFrame {
            motion = PaywallHeaderFrame(flow: Self.stillFlow, rings: 0, energy: 0, level: 0, fade: 1)
        }
    }

    func start() {
        guard thread == nil else { return }
        let thread = Thread { [self] in
            let link = CAMetalDisplayLink(metalLayer: layer)
            link.delegate = self
            link.preferredFrameLatency = 2
            link.preferredFrameRateRange = Self.single(lock.withLock { rate })
            link.add(to: .current, forMode: .default)
            lock.withLock { self.link = link }
            while RunLoop.current.run(mode: .default, before: .distantFuture) {}
        }
        thread.name = "com.midgarcorp.flaccy.paywall-header"
        thread.qualityOfService = .userInteractive
        self.thread = thread
        thread.start()
    }

    func stop() {
        guard let thread else { return }
        self.thread = nil
        perform(#selector(endOnThread), on: thread, with: nil, waitUntilDone: false)
    }

    func setPaused(_ paused: Bool) {
        guard let thread else { return }
        perform(#selector(pauseOnThread(_:)), on: thread, with: NSNumber(value: paused), waitUntilDone: false)
    }

    /// The frames a second it asks for: the screen's own rate, or 30 in Low Power Mode.
    func setRate(_ newRate: Float) {
        guard let thread else {
            lock.withLock { rate = newRate }
            return
        }
        lock.withLock { rate = newRate }
        perform(#selector(applyRateOnThread), on: thread, with: nil, waitUntilDone: false)
    }

    func setPlaying(_ isPlaying: Bool) {
        lock.withLock { playing = isPlaying }
    }

    /// The playing song's peak level from 0 to 1, when a tap is already measuring it.
    func setLevel(_ newLevel: Float) {
        lock.withLock { level = min(max(newLevel, 0), 1) }
    }

    func place(_ newGeometry: PaywallHeaderGeometry, drawableSize: CGSize) {
        lock.withLock {
            geometry = newGeometry
            layer.drawableSize = CGSize(width: max(drawableSize.width.rounded(), 1), height: max(drawableSize.height.rounded(), 1))
            drewStill = false
        }
        wake()
    }

    /// Uploads the cover off the main thread and hangs it, unless a newer cover was asked for in the meantime.
    func light(with image: CGImage) {
        let generation = lock.withLock {
            coverGeneration += 1
            return coverGeneration
        }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            guard let texture = renderer.texture(for: image) else { return }
            let current = lock.withLock {
                guard coverGeneration == generation else { return false }
                renderer.hang(texture)
                drewStill = false
                return true
            }
            if current { wake() }
        }
    }

    /// A still frame is drawn once and the link paused; a new size or cover needs one more.
    private func wake() {
        guard stillFrame else { return }
        setPaused(false)
    }

    private static func single(_ rate: Float) -> CAFrameRateRange {
        CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
    }

    @objc private func endOnThread() {
        lock.withLock {
            MidgarLog.info("Paywall header stopped: \(pacing.summary(rate: rate))", category: .ui)
            link?.invalidate()
            link = nil
        }
    }

    @objc private func pauseOnThread(_ paused: NSNumber) {
        lock.withLock {
            link?.isPaused = paused.boolValue
            lastTimestamp = nil
            pacing.last = nil
        }
    }

    @objc private func applyRateOnThread() {
        lock.withLock { link?.preferredFrameRateRange = Self.single(rate) }
    }

    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        autoreleasepool {
            lock.withLock {
                guard renderer.hasCover else { return }
                advance(to: update.targetPresentationTimestamp)
                renderer.render(motion, geometry: geometry, to: update.drawable)
                if !stillFrame { notePacing(update.targetPresentationTimestamp) }
                if stillFrame {
                    drewStill = true
                    link.isPaused = true
                }
            }
        }
    }

    /// Counts the frame, and every ten seconds of frames logs how they were paced and starts counting again.
    /// Called with the lock held.
    private func notePacing(_ timestamp: CFTimeInterval) {
        pacing.note(timestamp, rate: rate)
        guard pacing.frames >= Int(rate * 10) else { return }
        MidgarLog.info("Paywall header: \(pacing.summary(rate: rate))", category: .ui)
        pacing = Pacing()
    }

    /// Moves the light on by the time since the last frame. Energy eases towards one while music plays and back
    /// towards none when it stops, over about half a second, so starting or pausing a song never snaps the motion.
    /// Called with the lock held.
    private func advance(to timestamp: CFTimeInterval) {
        guard !stillFrame else { return }
        let elapsed = Float(min(max(timestamp - (lastTimestamp ?? timestamp), 0), 0.1))
        lastTimestamp = timestamp
        let target: Float = playing ? 1 : 0
        motion.energy += (target - motion.energy) * min(elapsed * 2.2, 1)
        motion.level += (level * motion.energy - motion.level) * min(elapsed * 9, 1)
        motion.flow += elapsed * (0.45 + 0.75 * motion.energy)
        motion.rings += elapsed * (0.06 + 0.14 * motion.energy)
        motion.fade = min(motion.fade + elapsed / Self.fadeIn, 1)
    }
}
