import UIKit

extension DiscoverSources {

    func attributed(font: UIFont, colour: UIColor) -> NSAttributedString {
        let text = NSMutableAttributedString(string: sentence, attributes: [.font: font, .foregroundColor: colour])
        for place in places { text.addAttribute(.link, value: place.url, range: place.range) }
        return text
    }
}
