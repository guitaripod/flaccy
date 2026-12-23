import UIKit

/// A page of text and buttons in the middle of the room that the bars and a header leave free. On a screen too small for
/// it the page scrolls, and rests with its first line in view.
final class CenteredPageView: UIView {

    private let scrollView = RestingScrollView()
    private let page = UIView()
    private lazy var fillsRoom = page.heightAnchor.constraint(greaterThanOrEqualTo: safeAreaLayoutGuide.heightAnchor)

    /// The height of what rides over the page below the navigation bar.
    var headerHeight: CGFloat = 0 {
        didSet {
            guard headerHeight != oldValue else { return }
            fillsRoom.constant = -headerHeight
            scrollView.contentInset.top = headerHeight
        }
    }

    init(content: UIView, margins: UIEdgeInsets) {
        super.init(frame: .zero)
        scrollView.contentInsetAdjustmentBehavior = .always
        scrollView.showsVerticalScrollIndicator = false
        for view in [scrollView, page, content] { view.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(scrollView)
        scrollView.addSubview(page)
        page.addSubview(content)
        let centered = content.centerYAnchor.constraint(equalTo: page.centerYAnchor)
        centered.priority = .defaultHigh
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            page.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            page.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            page.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            page.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
            fillsRoom,
            content.centerXAnchor.constraint(equalTo: page.centerXAnchor),
            centered,
            content.topAnchor.constraint(greaterThanOrEqualTo: page.topAnchor, constant: margins.top),
            content.bottomAnchor.constraint(lessThanOrEqualTo: page.bottomAnchor, constant: -margins.bottom),
            content.leadingAnchor.constraint(greaterThanOrEqualTo: page.leadingAnchor, constant: margins.left),
            content.trailingAnchor.constraint(lessThanOrEqualTo: page.trailingAnchor, constant: -margins.right),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// A scroll view that stays at its top when the bars or a header over it grow or shrink, where a plain one keeps its
/// offset and leaves the first lines behind them.
private final class RestingScrollView: UIScrollView {

    private var lastTop: CGFloat = 0

    override func adjustedContentInsetDidChange() {
        super.adjustedContentInsetDidChange()
        let top = adjustedContentInset.top
        let restedAtTop = contentOffset.y <= -min(lastTop, top) + 0.5
        lastTop = top
        guard restedAtTop, !isTracking else { return }
        contentOffset.y = -top
    }
}
