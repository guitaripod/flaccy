import AVFoundation
import MidgarCore
import AVKit
import Combine
import UIKit

extension NowPlayingViewController {

    static let maximumDroppedSeekRetries = 3
    static let staleSeekTickLimit = 16

    func scrubBegan() {
        droppedSeekRetries = 0
        backdropView.setPaused(true)
        updateScrubBubble(time: scrubber.currentTime)
        UIView.animate(withDuration: 0.12) { self.scrubBubble.alpha = 1 }
    }

    func scrubChanged(to time: TimeInterval) {
        chaseTime = time
        updateTimeLabelsFromScrubber(time)
        updateScrubBubble(time: time)
        if !isSeeking {
            seekToChaseTime()
        }
    }

    func scrubEnded(at time: TimeInterval) {
        MidgarLog.debug("scrubEnded time=\(time) isSeeking=\(isSeeking)", category: .ui)
        if presentedViewController == nil, view.window != nil {
            backdropView.setPaused(false)
        }
        UIView.animate(withDuration: 0.12) { self.scrubBubble.alpha = 0 }
        chaseTime = time
        seekToChaseTime()
    }

    func updateScrubBubble(time: TimeInterval) {
        let total = Int(time)
        scrubBubbleLabel.text = String(format: "%d:%02d", total / 60, total % 60)
        scrubBubbleLabel.sizeToFit()
        let bubbleSize = CGSize(width: scrubBubbleLabel.bounds.width + 20, height: 24)
        scrubBubble.bounds = CGRect(origin: .zero, size: bubbleSize)
        scrubBubbleLabel.frame = scrubBubble.bounds
        let anchor = scrubber.convert(CGPoint(x: scrubber.playheadX, y: 0), to: view)
        let halfWidth = bubbleSize.width / 2
        let clampedX = min(max(anchor.x, halfWidth + 8), view.bounds.width - halfWidth - 8)
        scrubBubble.center = CGPoint(x: clampedX, y: anchor.y - 18)
    }

    func seekToChaseTime() {
        guard scrubber.duration > 0 else { return }
        isSeeking = true
        staleSeekTicks = 0
        seekRequestGeneration += 1
        let request = seekRequestGeneration
        let generation = seekGeneration
        let target = chaseTime
        let cmTime = CMTime(seconds: target, preferredTimescale: 600)
        let tolerance = scrubber.isScrubbing
            ? CMTime(seconds: 0.5, preferredTimescale: 600)
            : CMTime.zero
        #if DEBUG
        debugScrubSeekRequests += 1
        #endif

        AudioPlayer.shared.seekSmooth(to: cmTime, tolerance: tolerance) { [weak self] finished in
            guard let self else { return }
            #if DEBUG
            if finished {
                self.debugScrubSeekCompletions += 1
            } else {
                self.debugScrubSeekFailures += 1
            }
            #endif
            guard request == self.seekRequestGeneration, generation == self.seekGeneration else { return }
            self.isSeeking = false
            self.staleSeekTicks = 0
            MidgarLog.debug(
                "seek \(finished ? "complete" : "dropped") target=\(target) chase=\(self.chaseTime) "
                    + "scrubbing=\(self.scrubber.isScrubbing)",
                category: .ui
            )
            guard finished else {
                self.recoverFromDroppedSeek(at: target)
                return
            }
            self.droppedSeekRetries = 0
            if abs(self.chaseTime - target) > 0.5 {
                self.seekToChaseTime()
            }
        }
    }

    func recoverFromDroppedSeek(at target: TimeInterval) {
        guard scrubber.duration > 0 else { return }
        guard droppedSeekRetries < Self.maximumDroppedSeekRetries else {
            MidgarLog.notice("seek dropped \(Self.maximumDroppedSeekRetries) times; staying at current position", category: .ui)
            return
        }
        droppedSeekRetries += 1
        MidgarLog.notice(
            "re-chasing dropped seek retry=\(droppedSeekRetries) failedTarget=\(target) chase=\(chaseTime)", category: .ui
        )
        seekToChaseTime()
    }

    func recoverFromStaleSeekIfNeeded() {
        guard isSeeking else {
            staleSeekTicks = 0
            return
        }
        staleSeekTicks += 1
        guard staleSeekTicks >= Self.staleSeekTickLimit else { return }
        staleSeekTicks = 0
        seekRequestGeneration += 1
        isSeeking = false
        MidgarLog.notice("Recovering stale seek via progress watchdog", category: .ui)
        guard scrubber.duration > 0, droppedSeekRetries < Self.maximumDroppedSeekRetries else { return }
        droppedSeekRetries += 1
        seekToChaseTime()
    }

    func updateTimeLabelsFromScrubber(_ time: TimeInterval) {
        let total = Int(time)
        currentTimeLabel.text = String(format: "%d:%02d", total / 60, total % 60)
        let rem = max(0, scrubber.duration - time)
        let remTotal = Int(rem)
        remainingTimeLabel.text = String(format: "-%d:%02d", remTotal / 60, remTotal % 60)
    }
}
