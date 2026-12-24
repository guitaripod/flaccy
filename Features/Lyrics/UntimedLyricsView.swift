import UIKit

/// The words of a song that nobody timed: a page to read at one's own pace, to mark and to copy. It begins below the buttons
/// in the corner of the lyrics.
final class UntimedLyricsView: UITextView {

    init() {
        super.init(frame: .zero, textContainer: nil)
        backgroundColor = .clear
        isEditable = false
        textContainerInset = UIEdgeInsets(top: 64, left: 28, bottom: 48, right: 28)
        textContainer.lineFragmentPadding = 0
        showsVerticalScrollIndicator = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError()
    }

    /// Shows a song's words from their beginning, however far down the last song's were read.
    func show(_ words: String) {
        let paragraph = NSParagraphStyle.endingLinesLikeALabel()
        paragraph.lineSpacing = 9
        paragraph.paragraphSpacing = 14
        attributedText = NSAttributedString(
            string: words,
            attributes: [
                .font: UIFont.scaled(.title3, size: 21, weight: .medium),
                .foregroundColor: UIColor.white.withAlphaComponent(0.85),
                .paragraphStyle: paragraph,
            ]
        )
        setContentOffset(CGPoint(x: 0, y: -adjustedContentInset.top), animated: false)
    }
}
