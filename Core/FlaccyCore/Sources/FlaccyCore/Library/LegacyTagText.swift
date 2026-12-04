#if canImport(Darwin)
import Foundation

/// Puts tag text back into the script it was written in.
///
/// An ID3 tag marks most of its text "ISO-8859-1", and a great many taggers ignored that and wrote the bytes of
/// whatever code page the computer ran: GBK in China, Big5 in Taiwan, Shift-JIS in Japan, the Korean and Cyrillic
/// Windows pages, or plain UTF-8. AVFoundation believes the tag, so each byte arrives as the Latin-1 letter of the
/// same number and a library reads «ÖÜ½ÜÂ×» where the file says 周杰伦. That mapping loses nothing, so the bytes are
/// recovered from the letters and read again.
///
/// The danger is the other way round: «Mötley Crüe» is real Latin-1 and must never become hanzi. So the fields of one
/// file are judged together, Western text is recognised first by where its accents sit, and a page is believed only
/// when every byte of every field reads as everyday letters of its own script. Text no rule is sure of stays as it is.
public enum LegacyTagText {

    /// The fields of one file, repaired together because one tagger wrote them all. A field that was already right,
    /// that is nil, or that nothing explains comes back unchanged.
    ///
    /// - Parameter readerLanguages: The languages the person reads, which lower the evidence a page of theirs needs.
    public static func repaired(_ fields: [String?], readerLanguages: [String] = Locale.preferredLanguages) -> [String?] {
        let suspects: [(index: Int, bytes: [UInt8])] = fields.enumerated().compactMap { index, field in
            field.flatMap(latin1Bytes).map { (index, $0) }
        }
        guard !suspects.isEmpty else { return fields }
        var result = fields
        let texts = reading(of: suspects.map(\.bytes), readBy: Page.read(by: readerLanguages))
        for (suspect, text) in zip(suspects, texts) {
            if let text { result[suspect.index] = text }
        }
        return result
    }

    /// Whether text stored from an earlier read should be read from its file again: the repair would change it, or
    /// it holds a control code, which only another page's bytes leave behind and whose other half a trim may have
    /// cut off.
    public static func wasMisread(_ fields: [String?], readerLanguages: [String] = Locale.preferredLanguages) -> Bool {
        let holdsControlCode = fields.contains { field in
            field?.unicodeScalars.contains { (0x80..<0xA0).contains($0.value) } ?? false
        }
        return holdsControlCode || repaired(fields, readerLanguages: readerLanguages) != fields
    }

    /// The bytes behind text AVFoundation read as Latin-1, or nil for text that holds no such byte or holds a letter
    /// Latin-1 does not have, which means it was decoded properly.
    static func latin1Bytes(of text: String) -> [UInt8]? {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(text.unicodeScalars.count)
        var hasHigh = false
        for scalar in text.unicodeScalars {
            guard scalar.value <= 0xFF else { return nil }
            if scalar.value >= 0x80 { hasHigh = true }
            bytes.append(UInt8(scalar.value))
        }
        return hasHigh ? bytes : nil
    }

    /// What each field says, nil where it should stay as it is. UTF-8 is tried first because nothing else is
    /// well-formed UTF-8 by accident for long; then Western text is set aside; then the pages are asked.
    private static func reading(of fields: [[UInt8]], readBy readers: Set<Page>) -> [String?] {
        if let unicode = unicodeReading(of: fields) { return unicode }
        let latin = LatinEvidence(fields)
        if latin.western <= latin.foreign, let page = Page.explaining(fields, latin: latin, readers: readers) {
            let texts = fields.map(page.decode)
            if texts.allSatisfy({ $0 != nil }) { return texts }
        }
        return fields.map(windowsReading)
    }

    /// Every field as UTF-8, when all of them are well-formed, the two-byte letters of each field share one alphabet
    /// and the file holds at most one alphabet beside Latin. Two hanzi of GBK can pass for two UTF-8 letters, but
    /// then one is Greek and the next Cyrillic.
    private static func unicodeReading(of fields: [[UInt8]]) -> [String]? {
        var others: Set<Int> = []
        var texts: [String] = []
        for bytes in fields {
            guard let text = String(validating: bytes, as: UTF8.self) else { return nil }
            var alphabets: Set<Int> = []
            for scalar in text.unicodeScalars where (0x80..<0x800).contains(scalar.value) {
                guard let alphabet = twoByteAlphabet(of: scalar.value) else { return nil }
                if alphabet != 0 { alphabets.insert(alphabet) }
            }
            guard alphabets.count <= 1 else { return nil }
            others.formUnion(alphabets.subtracting([1]))
            texts.append(text)
        }
        return others.count <= 1 ? texts : nil
    }

    /// The alphabet a two-byte UTF-8 letter belongs to, 1 for Latin, 0 for symbols and accents that go with any, and
    /// nil for the blocks no tag is written in.
    private static func twoByteAlphabet(of value: UInt32) -> Int? {
        switch value {
        case 0xA0..<0xC0, 0x300..<0x370: 0
        case 0xC0..<0x250: 1
        case 0x370..<0x400: 2
        case 0x400..<0x500: 3
        case 0x531..<0x590: 4
        case 0x590..<0x600: 5
        case 0x600..<0x700: 6
        default: nil
        }
    }

    /// The text with the curly quotes, dashes, ellipsis and œ of Windows-1252 in place of the control codes Latin-1
    /// has at their numbers, or nil when it holds none.
    private static func windowsReading(_ bytes: [UInt8]) -> String? {
        guard bytes.contains(where: { (0x80..<0xA0).contains($0) }) else { return nil }
        return String(data: Data(bytes), encoding: .windowsCP1252)
    }

    /// How the Latin-1 reading of the text looks. An accented letter beside a plain one is how Western words are
    /// built («ö» in «Mötley»), and so are an apostrophe inside a word («Don’t») and an opening mark before one
    /// («¿Qué»). A symbol or control code touching another high byte is how they are not: it is half of a two-byte
    /// character. A no-break space counts as the space it is.
    struct LatinEvidence {
        private(set) var western = 0
        private(set) var foreign = 0

        init(_ fields: [[UInt8]]) {
            for field in fields {
                let bytes = [0x20, 0x20] + field.map { $0 == 0xA0 ? 0x20 : $0 } + [0x20, 0x20]
                for index in bytes.indices where bytes[index] >= 0x80 {
                    let byte = bytes[index]
                    let before = bytes[index - 1]
                    let after = bytes[index + 1]
                    if Self.isAccentedLetter(byte) {
                        if Self.isPlainLetter(before) || Self.isPlainLetter(after) { western += 1 }
                    } else if before >= 0x80 || after >= 0x80 {
                        foreign += 1
                    } else if Self.isPlainLetter(after) {
                        let insideWord = Self.inWordMarks.contains(byte) && Self.isPlainLetter(before)
                        let opensWord = Self.openingMarks.contains(byte) && Self.isPlainLetter(bytes[index + 2])
                        if insideWord || opensWord { western += 1 }
                    }
                }
            }
        }

        private static let inWordMarks: Set<UInt8> = [0x91, 0x92, 0xB4, 0xB7]
        private static let openingMarks: Set<UInt8> = [0x84, 0x91, 0x92, 0x93, 0xA1, 0xAB, 0xBF]

        /// À to ÿ without the two signs among them, and the Š, Œ, Ž and Ÿ that Windows-1252 keeps below them.
        private static func isAccentedLetter(_ byte: UInt8) -> Bool {
            (byte >= 0xC0 && byte != 0xD7 && byte != 0xF7) || [0x8A, 0x8C, 0x8E, 0x9A, 0x9C, 0x9E, 0x9F].contains(byte)
        }

        private static func isPlainLetter(_ byte: UInt8) -> Bool {
            (0x41...0x5A).contains(byte) || (0x61...0x7A).contains(byte)
        }
    }

    /// What a page makes of some fields: how many letters of its script, how many of those are everyday ones, how
    /// many are kana, and which hangul syllables it read.
    struct Reading {
        var letters = 0
        var everyday = 0
        var kana = 0
        var hangul: Set<Unicode.Scalar> = []
    }

    /// A code page taggers wrote into Latin-1 fields, in the order they are believed when several explain the same
    /// bytes: a page with a tighter shape first, since a looser one seldom produces that shape by chance.
    enum Page: CaseIterable, Hashable {
        case cyrillic
        case japaneseEUC
        case simplifiedChinese
        case korean
        case japanese
        case traditionalChinese

        /// The pages of the languages a person reads.
        static func read(by languages: [String]) -> Set<Page> {
            var pages: Set<Page> = []
            for language in languages {
                let parts = language.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).map(String.init)
                switch parts.first {
                case "zh":
                    let traditional = parts.contains { ["hant", "tw", "hk", "mo"].contains($0) }
                    pages.insert(traditional ? .traditionalChinese : .simplifiedChinese)
                case "ja": pages.formUnion([.japanese, .japaneseEUC])
                case "ko": pages.insert(.korean)
                case "ru", "uk", "be", "bg", "kk", "ky", "mn", "tg": pages.insert(.cyrillic)
                default: break
                }
            }
            return pages
        }

        /// The page under which every field reads as everyday letters of one script, with as many letters as the
        /// doubt calls for.
        static func explaining(_ fields: [[UInt8]], latin: LatinEvidence, readers: Set<Page>) -> Page? {
            let distinct = Array(Set(fields))
            var found: [Page: Reading] = [:]
            for page in allCases {
                let needed = page.lettersNeeded(byReader: readers.contains(page), leaningForeign: latin.foreign > latin.western)
                guard let reading = page.reading(of: distinct), reading.letters >= needed, page.believes(reading) else { continue }
                found[page] = reading
            }
            if let korean = found[.korean], found[.simplifiedChinese] != nil {
                return isKorean(korean, readBy: readers) ? .korean : .simplifiedChinese
            }
            return allCases.first { found[$0] != nil }
        }

        /// Hangul and the commonest hanzi share their bytes, so Korean text always reads as Chinese too, and
        /// Chinese reads as Korean whenever every character falls in the first half of its table, which about
        /// four in seven do. What tells them apart is which syllables come out: Korean is written mostly from a
        /// few hundred of them, and hanzi read as hangul land on those about one time in five. Each syllable
        /// counts once, so a word a file repeats is not evidence twice. A person who reads one of the two
        /// languages and not the other moves the bar toward theirs.
        private static func isKorean(_ reading: Reading, readBy readers: Set<Page>) -> Bool {
            let syllables = reading.hangul.count
            let common = reading.hangul.intersection(commonHangul).count
            let readsChinese = readers.contains(.simplifiedChinese) || readers.contains(.traditionalChinese)
            switch (readers.contains(.korean), readsChinese) {
            case (true, false): return common * 4 >= syllables
            case (false, true): return syllables >= 4 && common * 3 >= syllables * 2
            default: return syllables >= 3 && common * 2 >= syllables
            }
        }

        /// The 512 syllables Korean is written from most often, counted over the Korean text of the system's own
        /// interface: they are 98 in 100 syllables there and 89 in 100 in the names of songs and artists.
        private static let commonHangul = Set(
            ("이다기에는니가지있사하시스로자트습를수리을오서정의용드진음안인워어원보화채제형없한할호아동일중전모각상도대표크유합입쪽선터성라소"
            + "위프비구않데문되면설디미치된으파나해장그목함공계고은레요메업추운카십거연작른래생간단숫부개세과경배체마포항결더실재및려색여방버키"
            + "람됨반주확바타차린향패텍점록명살알택우분변앱까력관행복암직왼열발조내물신식번필증림름저청태속페코두료션적처금류플게러양효했초들근"
            + "테었티르브커집임새활무겠통현짐피만토링능찾말와져클절락삼영본머축야슬출환콘최접또당달검감역께너츠송허잠완손블예국날족웨액삭별노네"
            + "앞매루값됩백투글약종건산응볼램줄올튼때등권든준막회풍텐편격뒤책폴량립얼누급취염측켜후템좌캘읽불품맷악퍼교언센옵받케윈질봉긴눈월강"
            + "온광즈컨벤충룹참셀범굴승롤닫심울째홈법판잔웃릭느석팅갑웹짜외삽탭첨령답억남움친맞순귀륨베낌캐박쓰팟평길같컴았헤곡쇠벨침탐끝즐군독"
            + "압늘못픽캡히존끄뉴턴컬퓨견잘높밀착딩북밝학싱렬콧핑년것겨큰돌널릴폭논험난란휴둥랙술걸특랑캔틱쌓탑힌첫엽룰님흐렉곱끔렌녹넷골켬득련"
            + "낸꺼콜랜빠천팔뛰엔짧먼뷰탄애론앨톱빼앙앉망많며혼녀낮쿠총켓넓턱꽃롭셋황펀따럭젠핀갈춤델민농쇼닝핸멀텔될핫뢰겹철섹몬톤깃규쳐엄잉촌").unicodeScalars
        )

        /// Letters a page must find before it is believed: fewer for a page the person reads and for text that
        /// cannot be Western, more for the Cyrillic page, where every accented capital is a letter.
        private func lettersNeeded(byReader: Bool, leaningForeign: Bool) -> Int {
            switch (self == .cyrillic, byReader, leaningForeign) {
            case (true, true, _), (true, false, true): 4
            case (true, false, false): 6
            case (false, true, true): 1
            case (false, true, false), (false, false, true): 2
            case (false, false, false): 3
            }
        }

        /// Seven letters in ten are everyday ones, nine in ten for Korean, whose rare syllables are rarer still.
        /// For Cyrillic that turns away the Nordic and German letters with no plain letter beside them («ÆØÅ»,
        /// «ÅÄÖ», «ÄÖÜ»), which would read as Ж, Ш, Ц and the like, letters a Russian text spends 4 in 100 on.
        /// EUC Japanese, whose kanji share their bytes with hanzi, is believed only with a fifth of its letters
        /// kana, and Chinese only with a stray kana or two among its hanzi.
        private func believes(_ reading: Reading) -> Bool {
            guard reading.everyday * 10 >= reading.letters * (self == .korean ? 9 : 7) else { return false }
            switch self {
            case .japaneseEUC: return reading.kana * 5 >= reading.letters
            case .simplifiedChinese, .traditionalChinese: return reading.kana * 2 <= reading.letters
            case .cyrillic, .korean, .japanese: return true
            }
        }

        var encoding: String.Encoding {
            switch self {
            case .cyrillic: .windowsCP1251
            case .japaneseEUC: Self.encoding(.EUC_JP)
            case .simplifiedChinese: Self.encoding(.GB_18030_2000)
            case .korean: Self.encoding(.dosKorean)
            case .japanese: Self.encoding(.dosJapanese)
            case .traditionalChinese: Self.encoding(.dosChineseTrad)
            }
        }

        private static func encoding(_ page: CFStringEncodings) -> String.Encoding {
            String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(page.rawValue)))
        }

        func decode(_ bytes: [UInt8]) -> String? {
            String(data: Data(bytes), encoding: encoding)
        }

        func reading(of fields: [[UInt8]]) -> Reading? {
            self == .cyrillic ? Self.cyrillicReading(of: fields) : pairedReading(of: fields)
        }

        /// Walks the fields one character at a time, giving up at the first byte this page has no character for or
        /// whose character belongs to another script.
        private func pairedReading(of fields: [[UInt8]]) -> Reading? {
            var reading = Reading()
            for bytes in fields {
                var index = 0
                while index < bytes.count {
                    let lead = bytes[index]
                    guard lead >= 0x80 else {
                        index += 1
                        continue
                    }
                    guard let length = characterLength(lead: lead), index + length <= bytes.count,
                          length == 1 || isTrail(bytes[index + 1]), let scalar = scalar(bytes[index..<index + length])
                    else { return nil }
                    let glyph = glyph(scalar)
                    guard glyph != .foreign else { return nil }
                    if glyph == .kana || glyph == .strayKana { reading.kana += 1 }
                    if glyph == .letter || glyph == .kana {
                        reading.letters += 1
                        if length == 2, isEveryday(lead: lead, trail: bytes[index + 1]) { reading.everyday += 1 }
                        if self == .korean { reading.hangul.insert(scalar) }
                    }
                    index += length
                }
            }
            return reading
        }

        private func characterLength(lead: UInt8) -> Int? {
            switch self {
            case .japanese:
                if (0xA1...0xDF).contains(lead) { return 1 }
                return (0x81...0x9F).contains(lead) || (0xE0...0xFC).contains(lead) ? 2 : nil
            case .japaneseEUC: return lead >= 0xA1 && lead != 0xFF ? 2 : nil
            case .simplifiedChinese, .traditionalChinese, .korean: return lead >= 0x81 && lead != 0xFF ? 2 : nil
            case .cyrillic: return 1
            }
        }

        /// The second bytes this page allows. The system's decoders forgive more, which would let one page read
        /// another's text.
        private func isTrail(_ byte: UInt8) -> Bool {
            switch self {
            case .japaneseEUC: (0xA1...0xFE).contains(byte)
            case .simplifiedChinese: (0x40...0xFE).contains(byte) && byte != 0x7F
            case .traditionalChinese: (0x40...0x7E).contains(byte) || (0xA1...0xFE).contains(byte)
            case .korean: (0x41...0x5A).contains(byte) || (0x61...0x7A).contains(byte) || (0x81...0xFE).contains(byte)
            case .japanese: (0x40...0xFC).contains(byte) && byte != 0x7F
            case .cyrillic: false
            }
        }

        private func scalar(_ character: ArraySlice<UInt8>) -> Unicode.Scalar? {
            guard let text = String(data: Data(character), encoding: encoding), text.unicodeScalars.count == 1 else { return nil }
            return text.unicodeScalars.first
        }

        /// Whether the bytes sit in the part of the table everyday text is written from: the first level of hanzi
        /// and kanji, the kana rows, the 2,350 syllables of KS X 1001.
        private func isEveryday(lead: UInt8, trail: UInt8) -> Bool {
            switch self {
            case .simplifiedChinese: (0xB0...0xD7).contains(lead) && trail >= 0xA1
            case .korean: (0xB0...0xC8).contains(lead) && trail >= 0xA1
            case .traditionalChinese: (0xA4...0xC6).contains(lead)
            case .japanese: lead <= 0x9F
            case .japaneseEUC: lead == 0xA4 || lead == 0xA5 || (0xB0...0xCF).contains(lead)
            case .cyrillic: true
            }
        }

        /// What a character is to a page: one of its letters, kana that is one of its letters, kana a Chinese
        /// title borrows («の»), a mark, or a letter of some other script.
        private enum Glyph {
            case letter
            case kana
            case strayKana
            case mark
            case foreign
        }

        private func glyph(_ scalar: Unicode.Scalar) -> Glyph {
            let value = scalar.value
            let isHan = (0x4E00...0x9FFF).contains(value) || (0x3400...0x4DBF).contains(value)
            let isKana = (0x3041...0x3096).contains(value) || (0x30A1...0x30FA).contains(value)
            switch self {
            case .simplifiedChinese, .traditionalChinese:
                if isHan { return .letter }
                if isKana { return .strayKana }
            case .japanese, .japaneseEUC:
                if isHan || (0xFF66...0xFF9F).contains(value) { return .letter }
                if isKana { return .kana }
            case .korean:
                if (0xAC00...0xD7A3).contains(value) { return .letter }
            case .cyrillic:
                break
            }
            return Self.isMark(scalar) ? .mark : .foreign
        }

        /// What any of these pages carries beside its letters: punctuation, symbols and numbers of every kind,
        /// full-width Latin letters, and the iteration and length marks of kana. Letters of another script are not.
        private static func isMark(_ scalar: Unicode.Scalar) -> Bool {
            let value = scalar.value
            if (0x3005...0x3007).contains(value) || (0x3099...0x30A0).contains(value) || (0x30FB...0x30FF).contains(value) { return true }
            if (0xFF10...0xFF5A).contains(value) { return true }
            switch scalar.properties.generalCategory {
            case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation, .initialPunctuation,
                 .finalPunctuation, .otherPunctuation, .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol,
                 .decimalNumber, .letterNumber, .otherNumber, .spaceSeparator:
                return true
            default:
                return false
            }
        }

        /// Reads the fields as Windows-1251. Almost any byte is a Cyrillic letter there, so the words must also be
        /// shaped like words: all capitals, all small, or one capital and then small letters, never joined to a
        /// plain Latin letter or to a sign such as ± or ©, one of them three letters or longer, with vowels and
        /// consonants among them. Only the Russian, Ukrainian and Belarusian alphabets count, and the letters
        /// those languages seldom use are not everyday ones.
        private static func cyrillicReading(of fields: [[UInt8]]) -> Reading? {
            var reading = Reading()
            var vowels = 0
            var seldom = 0
            var longestWord = 0
            for bytes in fields {
                var capitals: [Bool] = []
                var previousJoinsNoLetter = false
                for byte in bytes + [0x20] {
                    let joinsNoLetter = (0x41...0x5A).contains(byte) || (0x61...0x7A).contains(byte) || cyrillicSigns.contains(byte)
                    defer { previousJoinsNoLetter = joinsNoLetter }
                    guard byte >= 0x80, !cyrillicPunctuation.contains(byte), !cyrillicSigns.contains(byte) else {
                        guard !joinsNoLetter || capitals.isEmpty else { return nil }
                        guard capitals.allSatisfy({ $0 }) || !capitals.dropFirst().contains(true) else { return nil }
                        longestWord = max(longestWord, capitals.count)
                        capitals = []
                        continue
                    }
                    guard !previousJoinsNoLetter, let letter = cyrillicLetter(byte) else { return nil }
                    capitals.append(letter.properties.isUppercase)
                    reading.letters += 1
                    if cyrillicVowels.contains(letter) { vowels += 1 }
                    if cyrillicSeldomLetters.contains(letter) { seldom += 1 }
                }
            }
            guard vowels > 0, vowels < reading.letters, longestWord >= 3 else { return nil }
            reading.everyday = reading.letters - seldom
            return reading
        }

        private static func cyrillicLetter(_ byte: UInt8) -> Unicode.Scalar? {
            if byte >= 0xC0 { return Unicode.Scalar(0x0410 + UInt32(byte - 0xC0)) }
            let others: [UInt8: UInt32] = [
                0xA8: 0x0401, 0xB8: 0x0451, 0xA5: 0x0490, 0xB4: 0x0491, 0xAA: 0x0404, 0xBA: 0x0454, 0xAF: 0x0407, 0xBF: 0x0457,
                0xB2: 0x0406, 0xB3: 0x0456, 0xA1: 0x040E, 0xA2: 0x045E,
            ]
            return others[byte].flatMap(Unicode.Scalar.init)
        }

        private static let cyrillicPunctuation: Set<UInt8> = [0x84, 0x85, 0x91, 0x92, 0x93, 0x94, 0x96, 0x97, 0xA0, 0xAB, 0xBB]
        private static let cyrillicSigns: Set<UInt8> = [0x95, 0x99, 0xA7, 0xA9, 0xAE, 0xB0, 0xB1, 0xB5, 0xB7, 0xB9]
        private static let cyrillicVowels = Set("АЕЁИОУЫЭЮЯІЇЄаеёиоуыэюяіїє".unicodeScalars)
        private static let cyrillicSeldomLetters = Set("ЖФХЦШЩЪЭЮжфхцшщъэю".unicodeScalars)
    }
}
#endif
