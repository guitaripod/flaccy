import UIKit

extension UIButton.Configuration {

    /// A button of words alone that stands at an edge of its page. The round corners the system gives a plain one would cut
    /// into its first or its last letter there, most of all once the words take two lines.
    static func words(top: CGFloat = 0, leading: CGFloat = 0, bottom: CGFloat = 0) -> UIButton.Configuration {
        var configuration = UIButton.Configuration.plain()
        configuration.contentInsets = NSDirectionalEdgeInsets(top: top, leading: leading, bottom: bottom, trailing: 0)
        configuration.cornerStyle = .fixed
        configuration.background.cornerRadius = 0
        return configuration
    }
}
