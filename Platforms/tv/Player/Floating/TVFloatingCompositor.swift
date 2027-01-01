import AVFoundation
import UIKit

/// Draws the lyrics as the frames of a video. A picture drawn for a moment of the video shows the words of the same moment of the
/// song, so the player may ask for its pictures as far ahead as it likes. What changes in it is touched on its own queue only.
nonisolated final class TVFloatingCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {

    /// What a video shows from its beginning to its end. Nothing in it ever changes.
    final class Instruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
        let timeRange: CMTimeRange
        let film: TVFloatingFilm
        let enablePostProcessing = false
        let containsTweening = true
        let requiredSourceTrackIDs: [NSValue]? = nil
        let passthroughTrackID = kCMPersistentTrackID_Invalid

        init(film: TVFloatingFilm, timeRange: CMTimeRange) {
            self.film = film
            self.timeRange = timeRange
        }
    }

    private enum Trouble: Error {
        case noPicture
    }

    private let queue = DispatchQueue(label: "com.midgarcorp.flaccy.floating-lyrics", qos: .userInteractive)
    private var painter: TVFloatingPainter?
    /// The last picture, which is handed out again for as long as nothing moves.
    private var still: (moment: TVFloatingFilm.Moment, picture: CVPixelBuffer)?

    let sourcePixelBufferAttributes: [String: any Sendable]? = [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]
    let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
        kCVPixelBufferIOSurfacePropertiesKey as String: [String: Int](),
    ]

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {
        queue.sync { still = nil }
    }

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        queue.sync {
            guard let instruction = request.videoCompositionInstruction as? Instruction else { return request.finish(with: Trouble.noPicture) }
            if painter?.film.id != instruction.film.id {
                painter = TVFloatingPainter(instruction.film)
                still = nil
            }
            let moment = instruction.film.moment(at: request.compositionTime.seconds)
            if let still, still.moment == moment { return request.finish(withComposedVideoFrame: still.picture) }
            guard let picture = request.renderContext.newPixelBuffer() else { return request.finish(with: Trouble.noPicture) }
            painter?.paint(moment, into: picture)
            still = (moment, picture)
            request.finish(withComposedVideoFrame: picture)
        }
    }
}
