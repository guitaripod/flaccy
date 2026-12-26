import CoreGraphics

/// How the full-window player shares its width between the cover and the panels beside it, and how large the words are
/// sung in the room they get. In points of a window whose origin is its leading edge. The Linux player shares the words'
/// width and size (`linux/shared/src/player_stage.rs`).
public enum PlayerStage {

    public static let gap: CGFloat = 32
    /// The narrowest the cover's column gets before a panel gives way to it.
    public static let coverLeast: CGFloat = 250
    private static let panelShare: CGFloat = 0.28
    private static let panelLeast: CGFloat = 270
    private static let panelMost: CGFloat = 430
    /// The words get more of what the list panels leave than the cover does: they are read from across a room.
    private static let lyricsShare: CGFloat = 0.57
    private static let lyricsMost: CGFloat = 980

    public struct Span: Equatable, Sendable {
        public let x: CGFloat
        public let width: CGFloat

        public init(x: CGFloat, width: CGFloat) {
            self.x = x
            self.width = width
        }

        public var end: CGFloat { x + width }
    }

    public struct Columns: Equatable, Sendable {
        public let lyrics: Span?
        public let cover: Span
        public let notes: Span?
        public let queue: Span?
    }

    /// The columns of a stage this wide with these panels open, the lyrics leading and the lists trailing, or the other
    /// way round when `swapped`.
    public static func columns(width: CGFloat, lyrics: Bool, notes: Bool, queue: Bool, swapped: Bool) -> Columns {
        let lists = (notes ? 1 : 0) + (queue ? 1 : 0)
        let panels = CGFloat(lists)
        let open = panels + (lyrics ? 1 : 0)
        let shared = max(width - open * gap, 1)
        let least = coverLeast * (lyrics ? 2 : 1)
        let list = lists == 0 ? 0 : max(
            min(shared * panelShare, panelMost, (shared - least) / panels),
            min(panelLeast, shared / (open + 1))
        )
        let rest = max(shared - list * panels, 1)
        let words = lyrics ? lyricsWidth(of: rest) : 0
        let cover = max(rest - words, 1)

        var x: CGFloat = 0
        func take(_ span: CGFloat) -> Span {
            defer { x += span + gap }
            return Span(x: x, width: span)
        }
        if swapped {
            let queueSpan = queue ? take(list) : nil
            let notesSpan = notes ? take(list) : nil
            let coverSpan = take(cover)
            return Columns(lyrics: lyrics ? take(words) : nil, cover: coverSpan, notes: notesSpan, queue: queueSpan)
        }
        let lyricsSpan = lyrics ? take(words) : nil
        let coverSpan = take(cover)
        let notesSpan = notes ? take(list) : nil
        return Columns(lyrics: lyricsSpan, cover: coverSpan, notes: notesSpan, queue: queue ? take(list) : nil)
    }

    /// How much of the room that the lists leave to the cover and the words goes to the words.
    public static func lyricsWidth(of shared: CGFloat) -> CGFloat {
        min(shared * lyricsShare, lyricsMost, max(shared - coverLeast, shared / 2))
    }

    /// The size a line is sung at in a column this wide: it grows with the column, so a wide window is filled by the
    /// words rather than by the room around them, and a column that changes its width keeps its lines broken alike.
    public static func lyricSize(columnWidth: CGFloat) -> CGFloat {
        min(max((columnWidth * 0.05 * 2).rounded() / 2, 19), 44)
    }
}
