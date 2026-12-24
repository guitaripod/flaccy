import FlaccyCore
import UIKit

/// A button that keeps the words of its title whole. A configured button breaks a word that is wider than itself at any
/// letter ("Shuffl/e"), which a row of buttons sharing a phone's width soon comes to; this one draws the title smaller
/// instead, as small as `smallestScale`. A title on several lines is set by its middle when the button's content is,
/// where UIKit starts every line at the leading edge. The words are measured in the worn theme's face, which they are
/// drawn in.
final class WholeWordButton: UIButton {

    /// The title's font where there is room for it, asked again whenever the button is drawn anew. It takes the place of
    /// the configuration's own `titleTextAttributesTransformer`.
    var titleFont: @Sendable () -> UIFont = { .preferredFont(forTextStyle: .body) } {
        didSet { setNeedsUpdateConfiguration() }
    }

    /// How many lines the title may take before it is drawn smaller, 0 for as many as it needs.
    var titleLines = 2 {
        didSet { setNeedsUpdateConfiguration() }
    }

    /// Whether the symbol beside the title goes where the title would have to be drawn much smaller to stand next to it.
    var symbolYields = false

    private static let smallestScale: CGFloat = 0.7
    private static let scaleWorthASymbol: CGFloat = 0.8

    private var wordScale: CGFloat = 1
    private var yieldedSymbol: UIImage?
    private var leavesSymbolOut = false
    private var measuredSymbol: UIImage?
    private var widestSymbol: CGFloat = 0
    private var firstGrowth: CFTimeInterval = 0
    private var growths = 0

    /// The button asks for the width of its whole title on one line at full size, symbol included, however it is drawn
    /// now. Were it to ask for less once its title is drawn smaller, a tight row would give it less, which makes the
    /// title smaller again, and a page with such a row would never finish its layout.
    override var intrinsicContentSize: CGSize {
        let drawn = super.intrinsicContentSize
        guard let configuration, let text = fullTitle(of: configuration) else { return drawn }
        let own = text.size().width + insets(of: configuration) + symbolRoom(in: configuration)
        return CGSize(width: own.rounded(.up), height: drawn.height)
    }

    /// How narrow the button may become before a word of its title breaks: the title as small as it is drawn, and no symbol
    /// where that goes first.
    var narrowestWidth: CGFloat {
        guard let configuration, let title = configuration.title, !title.isEmpty else { return intrinsicContentSize.width }
        let font = titleFont()
        let smallest = ThemeTypography.drawn(font.withSize(font.pointSize * Self.smallestScale))
        let text = NSAttributedString(string: title, attributes: [.font: smallest])
        let words = titleLines == 1 ? text.size().width : WholeWords.widestPiece(of: text)
        return (words + insets(of: configuration) + (symbolYields ? 0 : symbolRoom(in: configuration))).rounded(.up) + 1
    }

    override func updateConfiguration() {
        super.updateConfiguration()
        guard var fitted = configuration else { return }
        let font = titleFont
        let scale = wordScale
        fitted.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            let full = font()
            attributes.font = scale < 1 ? full.withSize(full.pointSize * scale) : full
            return attributes
        }
        if leavesSymbolOut {
            yieldedSymbol = fitted.image ?? yieldedSymbol
            fitted.image = nil
        } else if let symbol = yieldedSymbol {
            fitted.image = symbol
            yieldedSymbol = nil
        }
        configuration = fitted
        titleLabel?.numberOfLines = titleLines
        titleLabel?.adjustsFontSizeToFitWidth = true
        titleLabel?.minimumScaleFactor = Self.smallestScale
        if contentHorizontalAlignment == .center { titleLabel?.textAlignment = .center }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        measureSymbol()
        fitWords()
    }

    /// Settles how small the title is drawn, and whether its symbol stays, for the width the button has. Both follow from
    /// the title at its full size, never from what is drawn now, so one more pass settles them.
    private func fitWords() {
        guard bounds.width > 0, let configuration, let text = fullTitle(of: configuration) else { return }
        let room = bounds.width - insets(of: configuration)
        var scale = scale(of: text, in: room - symbolRoom(in: configuration))
        let leavesOut = symbolYields && scale < Self.scaleWorthASymbol
        if leavesOut { scale = self.scale(of: text, in: room) }
        guard scale < wordScale || scale > wordScale + 0.005 || leavesOut != leavesSymbolOut else { return }
        let grows = leavesOut == leavesSymbolOut ? scale > wordScale : leavesSymbolOut
        guard !grows || mayGrow() else { return }
        wordScale = scale
        leavesSymbolOut = leavesOut
        setNeedsUpdateConfiguration()
    }

    /// Whether the title may be drawn larger again, or its symbol come back. A row that hands out its width by how the
    /// titles are wrapped just now, as a proportional stack does, answers every change with another width. After three
    /// steps up within a second the title only gets smaller, which has an end.
    private func mayGrow() -> Bool {
        let now = CACurrentMediaTime()
        if now - firstGrowth > 1 {
            firstGrowth = now
            growths = 0
        }
        growths += 1
        return growths <= 3
    }

    /// The button draws a symbol larger than the image it was given, by how much shows only once it is drawn. The widest
    /// it has been counts for as long as the symbol is the same, so that the button's own width does not go back and
    /// forth with it.
    private func measureSymbol() {
        guard let symbol = configuration?.image else { return }
        let isAnother = symbol !== measuredSymbol
        measuredSymbol = symbol
        let width = max(isAnother ? symbol.size.width : widestSymbol, imageView?.bounds.width ?? 0)
        guard width != widestSymbol else { return }
        widestSymbol = width
        invalidateIntrinsicContentSize()
    }

    /// What the symbol and the gap after it take from the title's line, 0 for one above or below it.
    private func symbolRoom(in configuration: UIButton.Configuration) -> CGFloat {
        guard let symbol = configuration.image ?? yieldedSymbol,
              [.leading, .trailing].contains(configuration.imagePlacement) else { return 0 }
        return max(symbol.size.width, widestSymbol) + configuration.imagePadding
    }

    private func insets(of configuration: UIButton.Configuration) -> CGFloat {
        configuration.contentInsets.leading + configuration.contentInsets.trailing
    }

    private func fullTitle(of configuration: UIButton.Configuration) -> NSAttributedString? {
        guard let title = configuration.title, !title.isEmpty else { return nil }
        return NSAttributedString(string: title, attributes: [.font: ThemeTypography.drawn(titleFont())])
    }

    /// A smaller font is set a little wider for its size, so the scale is measured again at the size it asks for until
    /// the words fit there: a word a tenth of a point wider than its line is broken like any other ("Reproduci/r").
    private func scale(of text: NSAttributedString, in room: CGFloat) -> CGFloat {
        var scale = scaleOnce(of: text, in: room)
        let font = titleFont()
        while scale < 1, scale > Self.smallestScale {
            let size = ThemeTypography.drawn(font.withSize(font.pointSize * scale))
            let drawn = NSAttributedString(string: text.string, attributes: [.font: size])
            let step = scaleOnce(of: drawn, in: room)
            guard step < 1 else { break }
            scale *= step
        }
        return max(scale, Self.smallestScale)
    }

    /// What has to fit: the whole title where it has one line, its widest word where it has more.
    private func scaleOnce(of text: NSAttributedString, in room: CGFloat) -> CGFloat {
        let widest = titleLines == 1 ? text.size().width : WholeWords.widestPiece(of: text)
        return WholeWords.scale(of: widest, in: room, smallest: Self.smallestScale)
    }
}
