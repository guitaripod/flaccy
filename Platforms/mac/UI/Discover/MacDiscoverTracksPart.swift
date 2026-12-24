import AppKit
import FlaccyCore

/// The album's songs on the Mac: each with its length, half a minute to hear, and a tick on those the library has.
final class MacDiscoverTracksPart: MacDiscoverPart {

    private let note = MacDiscoverText.label(11.5, .regular, .white.withAlphaComponent(0.5), lines: 2)
    private var shown: [DiscoverAlbumModel.Line] = []
    private var lines: [any MacDiscoverLine] = []
    /// Called with the place of a song the library has, to play it from there.
    var onOwned: ((Int) -> Void)?

    init() {
        super.init(.tracks)
        note.stringValue = String(localized: "Previews provided courtesy of iTunes.")
        addSubview(note)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func show(_ model: DiscoverAlbumModel) {
        super.show(model)
        isHidden = model.lines.isEmpty
        note.isHidden = model.clips.isEmpty
        if model.lines != shown {
            shown = model.lines
            fill()
        }
        followPreview()
    }

    private func fill() {
        lines.forEach { $0.removeFromSuperview() }
        lines = []
        let hasDiscs = Set(shown.map(\.song.disc)).count > 1
        var disc: Int?
        for (place, line) in shown.enumerated() {
            if hasDiscs, line.song.disc != disc {
                disc = line.song.disc
                lines.append(MacDiscoverDiscLine(line.song.disc))
            }
            let row = MacDiscoverSongLine(line, number: line.song.number > 0 ? line.song.number : place + 1)
            if line.isOwned || line.clip != nil { row.onClick = { [weak self] in self?.press(place) } }
            lines.append(row)
        }
        lines.forEach(addSubview)
    }

    /// Plays a song from the library when it has it, and half a minute of it when it does not.
    private func press(_ place: Int) {
        let line = shown[place]
        if line.isOwned {
            onOwned?(place)
        } else if let clip = line.clip {
            PreviewPlayer.shared.toggle(key: clip.key, url: clip.url)
        }
    }

    /// Lights the song whose half minute is on.
    func followPreview() {
        let key = PreviewPlayer.shared.currentKey
        for case let row as MacDiscoverSongLine in lines { row.isPlaying = key != nil && row.line.clip?.key == key }
    }

    override func arrange(in width: CGFloat) -> CGFloat {
        let y = layLines(lines, from: layHeading(in: width) - 4, in: width, gap: 0)
        guard !note.isHidden else { return y }
        let height = MacDiscoverText.height(of: note, in: width)
        put(note, 0, y + 12, CGSize(width: width, height: height), in: width)
        return y + 12 + height
    }
}

/// The name of a disc over its songs.
private final class MacDiscoverDiscLine: NSView, MacDiscoverLine {

    let isGroup = true
    private let label = MacDiscoverText.label(12, .semibold, .white.withAlphaComponent(0.58))

    init(_ disc: Int) {
        super.init(frame: .zero)
        label.stringValue = String(localized: "Disc \(disc)")
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    func arrange(in width: CGFloat) -> CGFloat { MacDiscoverText.height(label.font) + 8 }

    override func layout() {
        super.layout()
        label.place(x: 0, y: 4, width: bounds.width, height: MacDiscoverText.height(label.font))
    }
}

/// A song on an album's page.
private final class MacDiscoverSongLine: MacDiscoverTile, MacDiscoverLine {

    private static let (numberWidth, markWidth, gap): (CGFloat, CGFloat, CGFloat) = (26, 22, 12)
    let isGroup = false
    let line: DiscoverAlbumModel.Line
    private let wash = NSView()
    private let number = MacDiscoverText.label(13, .regular, .white.withAlphaComponent(0.5))
    private let title = MacDiscoverText.label(14, .medium, .white)
    private let under = MacDiscoverText.label(12, .regular, .white.withAlphaComponent(0.55))
    private let length = MacDiscoverText.label(12.5, .regular, .white.withAlphaComponent(0.55))
    private let mark = NSImageView()

    var isPlaying = false {
        didSet { if isPlaying != oldValue { dress() } }
    }

    init(_ line: DiscoverAlbumModel.Line, number place: Int) {
        self.line = line
        super.init(frame: .zero)
        wash.wantsLayer = true
        wash.layer?.cornerRadius = 8
        wash.layer?.cornerCurve = .continuous
        wash.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.1).cgColor
        wash.alphaValue = 0
        number.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        number.alignment = .center
        number.stringValue = place.formatted()
        title.stringValue = line.song.title
        under.stringValue = line.under
        under.isHidden = line.under.isEmpty
        length.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
        length.stringValue = line.song.seconds > 0 ? DiscoverCopy.clock(line.song.seconds) : ""
        mark.imageScaling = .scaleNone
        for view in [wash, number, title, under, length, mark] {
            view.setAccessibilityElement(false)
            addSubview(view)
        }
        toolTip = under.isHidden ? nil : under.stringValue
        setAccessibilityElement(true)
        setAccessibilityRole(line.isOwned || line.clip != nil ? .button : .staticText)
        setAccessibilityLabel([line.song.title, line.song.credit, length.stringValue, line.isOwned ? DiscoverCopy.inYourLibrary : ""].filter { !$0.isEmpty }.joined(separator: ", "))
        dress()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override var ring: NSRect { bounds.insetBy(dx: -8, dy: 1) }
    override var acceptsFirstResponder: Bool { onClick != nil && super.acceptsFirstResponder }

    override func resetCursorRects() {
        if onClick != nil { super.resetCursorRects() }
    }

    func arrange(in width: CGFloat) -> CGFloat { under.isHidden ? 38 : 46 }

    override func layout() {
        super.layout()
        let isReversed = userInterfaceLayoutDirection == .rightToLeft
        func put(_ x: CGFloat, _ width: CGFloat) -> CGFloat { isReversed ? bounds.width - x - width : x }
        wash.frame = bounds.insetBy(dx: -8, dy: 1)
        let middle = bounds.midY
        let digits = MacDiscoverText.height(number.font)
        number.place(x: put(0, Self.numberWidth), y: middle - digits / 2, width: Self.numberWidth, height: digits)
        mark.frame = NSRect(x: put(bounds.width - Self.markWidth, Self.markWidth), y: middle - 9, width: Self.markWidth, height: 18)
        let clock = MacDiscoverText.width(of: length)
        let clockAt = bounds.width - Self.markWidth - 10 - clock
        let low = MacDiscoverText.height(length.font)
        length.place(x: put(clockAt, clock), y: middle - low / 2, width: clock, height: low)
        let start = Self.numberWidth + Self.gap
        let words = clockAt - Self.gap - start
        let (tall, small) = (MacDiscoverText.height(title.font), under.isHidden ? 0 : MacDiscoverText.height(under.font))
        title.place(x: put(start, words), y: middle - (tall + small) / 2, width: words, height: tall)
        under.place(x: put(start, words), y: middle - (tall + small) / 2 + tall, width: words, height: small)
    }

    override func stateDidChange() { dress() }

    private func dress() {
        let symbol = line.isOwned ? (isHovered ? "play.fill" : "checkmark") : line.clip == nil ? nil : isPlaying ? "stop.fill" : "play.fill"
        mark.image = symbol.flatMap { MacSymbolImage.configured($0, pointSize: 11.5, weight: .semibold) }
        mark.contentTintColor = line.isOwned && !isHovered ? .systemGreen : .white.withAlphaComponent(isPlaying || isHovered ? 1 : 0.5)
        wash.alphaValue = onClick == nil ? 0 : isPressed ? 1.4 : isPlaying ? 1 : isHovered ? 0.7 : 0
        setAccessibilityHelp(line.isOwned || line.clip == nil ? nil : isPlaying ? String(localized: "Stop Preview") : String(localized: "Play Preview"))
    }
}
