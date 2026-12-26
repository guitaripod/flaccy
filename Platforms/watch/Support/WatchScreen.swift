import SwiftUI
import WatchKit

/// Sizes that follow the case, from 162 points across on 40 mm to 211 on the largest Ultra.
enum WatchScreen {

    static let width = WKInterfaceDevice.current().screenBounds.width

    /// The cover in a list row, small enough on 40 mm that a name beside it is not broken inside a word.
    static let rowCover = (width * 0.22).rounded()

    /// The cover at the head of an album or a playlist.
    static let headCover = (width * 0.38).rounded()

    /// What keeps full-width content off the curve of the glass.
    static let edge = (width * 0.04).rounded()

    /// The outline of a card that reaches the foot of the glass, its corners running along the glass's own.
    static var footShape: AnyShape {
        if #available(watchOS 26, *) {
            AnyShape(ConcentricRectangle(corners: .concentric(minimum: 28), isUniform: true))
        } else {
            AnyShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
        }
    }
}
