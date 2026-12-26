import CoreGraphics
import Testing
@testable import FlaccyCore

@Suite struct PlayerStageTests {

    private static let widths = stride(from: CGFloat(640), through: 3200, by: 40)
    private static let panels: [(lyrics: Bool, notes: Bool, queue: Bool)] = (0..<8).map { ($0 & 1 != 0, $0 & 2 != 0, $0 & 4 != 0) }

    @Test func columnsFillTheStageInOrderWithoutTouching() {
        for width in Self.widths {
            for open in Self.panels {
                for swapped in [false, true] {
                    let columns = PlayerStage.columns(
                        width: width, lyrics: open.lyrics, notes: open.notes, queue: open.queue, swapped: swapped)
                    let spans = (swapped
                        ? [columns.queue, columns.notes, columns.cover, columns.lyrics]
                        : [columns.lyrics, columns.cover, columns.notes, columns.queue]).compactMap { $0 }
                    #expect(spans.first?.x == 0)
                    #expect(abs((spans.last?.end ?? 0) - width) < 0.01)
                    #expect(spans.allSatisfy { $0.width > 100 })
                    for (left, right) in zip(spans, spans.dropFirst()) {
                        #expect(abs(right.x - left.end - PlayerStage.gap) < 0.01)
                    }
                    #expect((columns.lyrics != nil, columns.notes != nil, columns.queue != nil) == open)
                }
            }
        }
    }

    @Test func theWordsGetMoreThanTheCoverInAnOrdinaryWindow() throws {
        for width in Self.widths where width >= 896 {
            let columns = PlayerStage.columns(width: width, lyrics: true, notes: false, queue: false, swapped: false)
            let lyrics = try #require(columns.lyrics)
            #expect(lyrics.width > columns.cover.width || lyrics.width == 980)
            #expect(columns.cover.width >= PlayerStage.coverLeast)
        }
    }

    @Test func wordsGrowWithTheirColumnAndStayReadable() {
        var last: CGFloat = 0
        for width in stride(from: CGFloat(200), through: 1200, by: 20) {
            let size = PlayerStage.lyricSize(columnWidth: width)
            #expect(size >= last && size >= 19 && size <= 44)
            last = size
        }
        #expect(PlayerStage.lyricSize(columnWidth: 600) == 30)
        #expect([1000, 500, 400].map { PlayerStage.lyricsWidth(of: $0) } == [570, 250, 200])
    }
}
