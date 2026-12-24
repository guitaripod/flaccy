import UIKit

extension UIButton.Configuration {

    /// Stands a button's words flush with the text around it, `vertical` points from its top and bottom. A button cuts
    /// its title to its own rounded shape, which took the corners off the first and last letters here, so this one is
    /// square.
    mutating func sitFlush(vertical: CGFloat = 0) {
        contentInsets = NSDirectionalEdgeInsets(top: vertical, leading: 0, bottom: vertical, trailing: 0)
        cornerStyle = .fixed
        background.cornerRadius = 0
    }
}
