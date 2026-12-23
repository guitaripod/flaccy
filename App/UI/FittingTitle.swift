import UIKit

/// A page's name in the middle of its navigation bar, drawn smaller, down to the eleven points of the system's smallest text,
/// where the buttons beside it leave it too little room. The bar's own title ends in an ellipsis there, which in the languages
/// with long words says little of what the page is. The label sits in a view of its own because a bar that is handed a bare
/// `UILabel` turns its shrinking off.
final class FittingTitleView: UIView {

    let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 17, weight: .semibold)
        label.textColor = .flaccyLabel
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 11 / 17
        label.accessibilityTraits = .header
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor),
            label.bottomAnchor.constraint(equalTo: bottomAnchor),
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

extension UINavigationItem {

    /// Names the page in its bar. `visibility` runs from 0, nothing in the bar, to 1; the item's own title is set either way,
    /// since the next page's back button takes it for its label and its menu.
    func setFittingTitle(_ title: String, visibility: CGFloat = 1) {
        if self.title != title { self.title = title }
        let view = titleView as? FittingTitleView ?? FittingTitleView()
        if view.label.text != title { view.label.text = title }
        view.label.alpha = visibility
        if titleView !== view { titleView = view }
    }
}

extension UIViewController {

    /// How much of the page's name belongs in its bar: nothing while the large one on the page is in sight, all of it once that
    /// has gone under the bar, as in Music, so that no page says its name twice at once. A heading its list has already let
    /// go of, or not laid out yet, is judged by whether the list has been scrolled.
    func titleVisibility(behind heading: UIView?, in list: UIScrollView) -> CGFloat {
        guard let heading, heading.window != nil else { return list.contentOffset.y > 0 ? 1 : 0 }
        let bottom = heading.convert(heading.bounds, to: view).maxY
        return min(1, max(0, (view.safeAreaInsets.top - bottom) / 20))
    }
}
