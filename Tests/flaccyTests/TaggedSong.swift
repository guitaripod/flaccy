import Foundation

/// A whole MP3 of about a second of silence behind an ID3v2.3 tag, written by hand so that its text can lie about its code page.
enum TaggedSong {

    /// MPEG-1 Layer III frames at 128 kbit/s and 44.1 kHz behind a tag whose frames are all flagged ISO-8859-1, whatever
    /// `encoding` their text is really in.
    static func mp3(_ fields: [(identifier: String, text: String)], in encoding: String.Encoding) throws -> Data {
        let frames = try fields.reduce(into: Data()) { tag, field in
            guard let text = field.text.data(using: encoding) else { throw CocoaError(.fileWriteInapplicableStringEncoding) }
            tag.append(frame(field.identifier, text))
        }
        let size = frames.count
        var file = Data("ID3".utf8)
        file.append(contentsOf: [3, 0, 0])
        file.append(contentsOf: [UInt8(size >> 21 & 0x7F), UInt8(size >> 14 & 0x7F), UInt8(size >> 7 & 0x7F), UInt8(size & 0x7F)])
        file.append(frames)
        let silentFrame = Data([0xFF, 0xFB, 0x90, 0x00]) + Data(count: 413)
        for _ in 0..<40 { file.append(silentFrame) }
        return file
    }

    private static func frame(_ identifier: String, _ text: Data) -> Data {
        let size = UInt32(text.count + 1)
        var frame = Data(identifier.utf8)
        frame.append(contentsOf: [UInt8(size >> 24), UInt8(size >> 16 & 0xFF), UInt8(size >> 8 & 0xFF), UInt8(size & 0xFF)])
        frame.append(contentsOf: [0, 0, 0])
        frame.append(text)
        return frame
    }
}
