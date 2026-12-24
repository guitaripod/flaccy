import FlaccyCore
import UIKit

/// A label that keeps its words whole. A plain one breaks a word that is wider than itself at any letter
/// ("Warteschlan/ge"); this one draws the whole text smaller instead, as small as `smallestWordScale`. `font` stays as it
/// was set, so the text still grows with the person's text size and no layout has to run twice.
final class WholeWordLabel: UILabel {

    /// `tools/layout/layout_check.m` reads this to tell a text drawn smaller from one that is cut.
    @objc let smallestWordScale: CGFloat = 0.7

    /// A text drawn smaller takes all the width it was offered. Were it to answer with the little less its widest word
    /// needs, a label at its own width would be given that, draw smaller again, and end at its smallest for no reason.
    override func textRect(forBounds bounds: CGRect, limitedToNumberOfLines numberOfLines: Int) -> CGRect {
        let scale = wordScale(in: bounds.width)
        guard scale < 1 else { return super.textRect(forBounds: bounds, limitedToNumberOfLines: numberOfLines) }
        let grown = bounds.applying(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
        let text = super.textRect(forBounds: grown, limitedToNumberOfLines: numberOfLines)
        return CGRect(x: bounds.minX, y: text.minY * scale, width: bounds.width, height: text.height * scale)
    }

    override func drawText(in rect: CGRect) {
        let scale = wordScale(in: rect.width)
        guard scale < 1, let context = UIGraphicsGetCurrentContext() else { return super.drawText(in: rect) }
        context.saveGState()
        context.scaleBy(x: scale, y: scale)
        super.drawText(in: rect.applying(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale)))
        context.restoreGState()
    }

    private var measured: (text: NSAttributedString, widest: CGFloat)?

    private func wordScale(in width: CGFloat) -> CGFloat {
        WholeWords.scale(of: widestWord(), in: width, smallest: smallestWordScale)
    }

    /// How wide the widest word is at full size, measured once for each text: a list asks several times for every row.
    private func widestWord() -> CGFloat {
        guard let attributedText, attributedText.length > 0 else { return 0 }
        if let measured, measured.text.isEqual(to: attributedText) { return measured.widest }
        let widest = WholeWords.widestPiece(of: attributedText)
        measured = (attributedText, widest)
        return widest
    }
}
