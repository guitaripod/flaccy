#if canImport(Darwin)
import XCTest
@testable import FlaccyCore

/// The repair of tag text written in another code page and read as Latin-1: what comes back, and above all what is
/// never touched.
final class LegacyTagTextTests: XCTestCase {

    private typealias Page = LegacyTagText.Page

    private static let readers: [[String]] = [[], ["en-US", "fi-FI"], ["zh-Hans-CN"], ["zh-Hant-TW"], ["ja-JP"], ["ko-KR"], ["ru-RU"]]

    /// `text` as a tagger of that code page wrote it and AVFoundation read it: every byte the Latin-1 letter of the
    /// same number. Nil when the page cannot write the text.
    private func misread(_ text: String, as encoding: String.Encoding) -> String? {
        guard let data = text.data(using: encoding) else { return nil }
        return String(String.UnicodeScalarView(data.map { Unicode.Scalar($0) }))
    }

    private func misread(_ file: [String], as encoding: String.Encoding) -> [String?] {
        file.map { misread($0, as: encoding) }
    }

    private func repaired(_ file: [String], writtenAs encoding: String.Encoding, readBy reader: [String] = []) -> [String?] {
        LegacyTagText.repaired(misread(file, as: encoding), readerLanguages: reader)
    }

    func testAFileOfEveryPageComesBackWithoutKnowingTheReader() {
        let files: [(Page, [[String]])] = [
            (.simplifiedChinese, [
                ["周杰伦", "七里香", "七里香"], ["王菲", "红豆", "唱游"], ["陈奕迅", "十年", "黑白灰"], ["邓紫棋", "泡沫", "Xposed"],
                ["陶喆", "爱很简单", "David Tao"], ["蔡依林", "日不落", "特务J"],
            ]),
            (.traditionalChinese, [
                ["張學友", "吻別", "吻別"], ["鄧麗君", "月亮代表我的心", "島國之情歌"], ["五月天", "倔強", "神的孩子都在跳舞"],
                ["陳綺貞", "旅行的意義", "華麗的冒險"], ["蔡依林", "日不落", "特務J"],
            ]),
            (.japanese, [
                ["宇多田ヒカル", "First Love", "First Love"], ["椎名林檎", "丸の内サディスティック", "無罪モラトリアム"],
                ["YOASOBI", "夜に駆ける", "THE BOOK"], ["ZARD", "負けないで", "揺れる想い"], ["久石譲", "あの夏へ", "千と千尋の神隠し"],
            ]),
            (.japaneseEUC, [
                ["椎名林檎", "丸の内サディスティック", "無罪モラトリアム"], ["松任谷由実", "ひこうき雲", "ひこうき雲"],
                ["坂本龍一", "戦場のメリークリスマス", "Merry Christmas Mr. Lawrence"],
            ]),
            (.korean, [
                ["아이유", "좋은 날", "Real"], ["혁오", "위잉위잉", "20"], ["블랙핑크", "뚜두뚜두", "SQUARE UP"], ["방탄소년단", "봄날", "YOU NEVER WALK ALONE"],
            ]),
            (.cyrillic, [
                ["Кино", "Группа крови", "Группа крови"], ["Земфира", "Хочешь?", "Прости меня моя любовь"],
                ["Океан Ельзи", "Обійми", "Земля"], ["ДДТ", "Что такое осень", "Актриса Весна"],
            ]),
        ]
        for (page, examples) in files {
            for file in examples {
                XCTAssertEqual(repaired(file, writtenAs: page.encoding), file, "\(page) \(file)")
                XCTAssertTrue(LegacyTagText.wasMisread(misread(file, as: page.encoding), readerLanguages: []), "\(page) \(file)")
            }
        }
    }

    func testUTF8ReadAsLatin1ComesBack() {
        let files = [
            ["周杰伦", "七里香", "Jay"], ["Mötley Crüe", "Déjà Vu", "Ágætis byrjun"], ["Кино", "Группа крови", "Beyoncé"],
            ["아이유", "좋은 날", "Real"], ["宇多田ヒカル", "First Love", "初恋"], ["Sólstafir", "Ótta", "Ótta"],
        ]
        for file in files {
            for reader in Self.readers {
                XCTAssertEqual(repaired(file, writtenAs: .utf8, readBy: reader), file, "\(file) read by \(reader)")
            }
        }
    }

    func testWesternNamesStayAsTheyAreWhoeverReads() {
        let files = [
            ["Mötley Crüe", "Girls, Girls, Girls", "Decade of Decadence"], ["Sigur Rós", "Sæglópur", "Ágætis byrjun"],
            ["Björk", "Jóga", "Homogenic"], ["Beyoncé", "Déjà Vu", "B'Day"], ["Jäääär", "Tartu-Tallinn", "Jäääär"],
            ["Underoath", "Ø", "Ø (Disambiguation)"], ["Öö", "Öö", "Öö"], ["ÆØÅ", "ÆØÅ", "ÆØÅ"], ["Å", "É", "Ö"],
            ["Hjaltalín", "Þú og ég", "Það"], ["Yö", "Särkynyt enkeli", "Hääyö"], ["Tarkan", "Þýmarýk", "Ölürüm Sana"],
            ["Café Tacvba", "¡Ándale!", "Re"], ["Shakira", "¿Dónde están los ladrones?", "¿Dónde están los ladrones?"],
            ["Los Fabulosos Cadillacs", "¿Y ahora qué?", "¿Se acabó?"], ["Manau", "«Été»", "« À écouter »"],
            ["Coco Chanel", "N°5", "Señor ½"], ["µ-Ziq", "Brace Yourself Jason", "Lunatic Harness"], ["Ásgeir", "Ást", "Ágætis"],
            ["Édith Piaf", "Ça ira", "À"], ["Motörhead", "Överkill", "Överkill"], ["Röyksopp", "Sää", "Töölö"],
            ["Íþróttafélag", "Ölæði", "Ær"], ["Blue Öyster Cult", "(Don't Fear) The Reaper", "Agents of Fortune"],
            ["Zoë Keating", "Optimist", "Into the Trees"], ["Trío Los Panchos", "Bésame mucho", "Época de oro"],
            ["Così fan tutte", "Über", "Äpfel"], ["Smørrebrød", "Rødgrød med fløde", "Æblegrød"], ["Ñu", "Año", "España"],
            ["ÆØÅ", "ÆØÅ-sangen", "Barnesanger"], ["ÅÄÖ", "ÆØÅ", "Intro"], ["ÅÄÖ ÅÄÖ", "Alfabetet", "Barnvisor"],
            ["ÅÄÖ", "ÅÄÖ-visan", "Majas alfabetssånger"], ["ÄÖÜ", "ÖÄÜ", "Umlaute"], ["ÆØÅ", "Æ Ø Å", "ÆØÅ ÆØÅ"],
        ]
        for file in files {
            for reader in Self.readers {
                XCTAssertEqual(LegacyTagText.repaired(file, readerLanguages: reader), file, "\(file) read by \(reader)")
                XCTAssertFalse(LegacyTagText.wasMisread(file, readerLanguages: reader), "\(file) read by \(reader)")
                for field in file {
                    XCTAssertEqual(LegacyTagText.repaired([field], readerLanguages: reader), [field], "\(field) read by \(reader)")
                }
            }
        }
    }

    /// Thousands of real words the test did not choose: every region, language, currency, month and weekday as
    /// forty Western languages name them, alone and three to a file, under every reader.
    func testTheWorldsNamesInWesternLanguagesStayAsTheyAre() {
        let locales = [
            "fr", "de", "es", "it", "pt", "pt_PT", "nl", "sv", "da", "nb", "nn", "fi", "is", "fo", "ca", "ga", "gd", "eu", "gl", "sq",
            "af", "et", "fy", "lb", "br", "rm", "fur", "kl", "se", "smn", "id", "ms", "sw", "tl", "haw", "en", "de_CH", "fr_CA", "es_MX", "oc",
        ]
        let names = locales.flatMap { names(in: $0) }.filter { name in
            name.unicodeScalars.allSatisfy { $0.value <= 0xFF } && name.unicodeScalars.contains { $0.value >= 0xA0 }
        }
        XCTAssertGreaterThan(names.count, 5_000)
        var changed: [String] = []
        for reader in Self.readers {
            for (index, name) in names.enumerated() {
                if LegacyTagText.repaired([name], readerLanguages: reader) != [name] { changed.append("\(name) read by \(reader)") }
                guard index % 3 == 0, index + 2 < names.count else { continue }
                let file = Array(names[index...index + 2])
                if LegacyTagText.repaired(file, readerLanguages: reader) != file { changed.append("\(file) read by \(reader)") }
            }
        }
        XCTAssertEqual(changed, [])
    }

    /// The same names in capitals, where an accent no longer sits beside a small letter.
    func testTheWorldsNamesInCapitalsStayAsTheyAre() {
        let names = ["fr", "de", "es", "it", "pt", "nl", "sv", "da", "nb", "fi", "is", "ca", "et"].flatMap { names(in: $0) }
            .map { $0.uppercased() }
            .filter { name in
                name.unicodeScalars.allSatisfy { $0.value <= 0xFF } && name.unicodeScalars.contains { $0.value >= 0xA0 }
            }
        XCTAssertGreaterThan(names.count, 1_500)
        var changed: [String] = []
        for reader in Self.readers {
            for (index, name) in names.enumerated() {
                if LegacyTagText.repaired([name], readerLanguages: reader) != [name] { changed.append("\(name) read by \(reader)") }
                guard index % 3 == 0, index + 2 < names.count else { continue }
                let file = Array(names[index...index + 2])
                if LegacyTagText.repaired(file, readerLanguages: reader) != file { changed.append("\(file) read by \(reader)") }
            }
        }
        XCTAssertEqual(changed, [])
    }

    /// The same names in each script, written in its code page, three to a file, with no reader known. The floors
    /// sit just under what was measured when the repair was written; a change that lowers one has to say why.
    func testTheWorldsNamesInEachScriptComeBack() {
        let scripts: [(Page, [String], Double)] = [
            (.simplifiedChinese, ["zh_Hans"], 0.98), (.traditionalChinese, ["zh_Hant", "zh_Hant_HK"], 0.95), (.japanese, ["ja"], 0.97),
            (.korean, ["ko"], 0.97), (.cyrillic, ["ru", "uk", "be", "bg"], 0.97),
        ]
        for (page, locales, floor) in scripts {
            let names = locales.flatMap { names(in: $0) }.compactMap { name -> (String, String)? in
                guard let read = misread(name, as: page.encoding), read.unicodeScalars.contains(where: { $0.value >= 0x80 }) else { return nil }
                return (name, read)
            }
            var files = 0
            var right = 0
            for index in stride(from: 0, to: names.count - 2, by: 3) {
                let file = Array(names[index...index + 2])
                files += 1
                if LegacyTagText.repaired(file.map(\.1), readerLanguages: []) == file.map(\.0) { right += 1 }
            }
            XCTAssertGreaterThan(files, 300, "\(page)")
            XCTAssertGreaterThanOrEqual(Double(right) / Double(files), floor, "\(page): \(right) of \(files)")
        }
    }

    private func names(in identifier: String) -> [String] {
        let locale = Locale(identifier: identifier)
        var all: Set<String> = []
        all.formUnion(Locale.Region.isoRegions.compactMap { locale.localizedString(forRegionCode: $0.identifier) })
        all.formUnion(Locale.LanguageCode.isoLanguageCodes.compactMap { locale.localizedString(forLanguageCode: $0.identifier) })
        all.formUnion(Locale.Currency.isoCurrencies.compactMap { locale.localizedString(forCurrencyCode: $0.identifier) })
        let formatter = DateFormatter()
        formatter.locale = locale
        all.formUnion(formatter.monthSymbols + formatter.weekdaySymbols + formatter.standaloneMonthSymbols)
        return all.sorted()
    }

    func testWindowsPunctuationAndLettersAreRestored() {
        let files = [
            ["Journey", "Don’t Stop Believin’", "Escape"], ["Cœur de Pirate", "Comme des enfants", "Cœur de Pirate"],
            ["Les Enfoirés", "L’Œuvre", "Café…"], ["The Beatles", "“Heroes”", "A Hard Day’s Night"],
            ["Stromae", "Alors on danse – Remix", "Cheese"], ["’Til Tuesday", "Voices Carry", "’Round Midnight"],
        ]
        for file in files {
            for reader in Self.readers {
                XCTAssertEqual(repaired(file, writtenAs: .windowsCP1252, readBy: reader), file, "\(file) read by \(reader)")
            }
        }
    }

    func testTheFieldsOfOneFileAreJudgedTogether() {
        let big5 = Page.traditionalChinese.encoding
        XCTAssertEqual(repaired(["吻別"], writtenAs: big5), [misread("吻別", as: big5)])
        XCTAssertEqual(repaired(["張學友", "吻別"], writtenAs: big5), ["張學友", "吻別"])

        XCTAssertEqual(repaired(["Мама"], writtenAs: .windowsCP1251), [misread("Мама", as: .windowsCP1251)])
        XCTAssertEqual(repaired(["Мама", "Группа крови"], writtenAs: .windowsCP1251), ["Мама", "Группа крови"])

        let western: [String?] = ["Sigur Rós", misread("吻別", as: big5), nil]
        XCTAssertEqual(LegacyTagText.repaired(western, readerLanguages: []), western)
    }

    func testAPageThePersonReadsNeedsLessEvidence() {
        XCTAssertEqual(repaired(["吻別"], writtenAs: Page.traditionalChinese.encoding, readBy: ["zh-Hant-TW"]), ["吻別"])
        XCTAssertEqual(repaired(["Мама"], writtenAs: .windowsCP1251, readBy: ["ru-RU"]), ["Мама"])
        XCTAssertEqual(repaired(["혁오"], writtenAs: Page.korean.encoding, readBy: ["ko-KR"]), ["혁오"])
        XCTAssertEqual(
            Page.read(by: ["en-US", "zh-Hans-CN", "zh-Hant-HK", "ja-JP", "ko", "uk", "fi"]),
            [.simplifiedChinese, .traditionalChinese, .japanese, .japaneseEUC, .korean, .cyrillic])
    }

    /// Hangul and the commonest hanzi share their bytes, so the syllables that come out decide: Korean lands on the
    /// ones Korean is written from, hanzi mostly do not. Two syllables alone are too few to tell without a reader.
    func testKoreanAndChineseAreToldApartByTheSyllablesThatComeOut() {
        let korean = Page.korean.encoding
        let chinese = Page.simplifiedChinese.encoding
        XCTAssertNotEqual(repaired(["혁오"], writtenAs: korean), ["혁오"])
        XCTAssertEqual(repaired(["혁오", "위잉위잉"], writtenAs: korean), ["혁오", "위잉위잉"])
        XCTAssertEqual(repaired(["아이유", "좋은 날"], writtenAs: korean, readBy: ["zh-Hans-CN"]), ["아이유", "좋은 날"])
        XCTAssertEqual(repaired(["보아"], writtenAs: korean, readBy: ["ko-KR"]), ["보아"])
        let everyHanziReadsAsHangul = ["李荣浩", "李白", "李白"]
        for reader in Self.readers {
            XCTAssertEqual(repaired(everyHanziReadsAsHangul, writtenAs: chinese, readBy: reader), everyHanziReadsAsHangul, "\(reader)")
        }
        let threeOfItsFiveSyllablesAreCommon = ["林俊杰", "江南", "江南"]
        for reader in [["zh-Hans-CN"], ["zh-Hant-TW"]] {
            XCTAssertEqual(
                repaired(threeOfItsFiveSyllablesAreCommon, writtenAs: chinese, readBy: reader), threeOfItsFiveSyllablesAreCommon, "\(reader)")
        }
        let longer = ["周杰伦", "七里香", "不能说的秘密"]
        XCTAssertEqual(repaired(longer, writtenAs: chinese, readBy: ["ko-KR"]), longer)
    }

    /// Chinese names written in GB 18030, three to a file: with no reader known, hardly any may come back as hangul,
    /// and for a person who reads Chinese none. Measured 2 and 0 in 391 files, and 4 in 10,000 files of real song
    /// names where 168 did before the syllables were weighed.
    func testChineseNamesDoNotComeBackAsKorean() {
        let names = names(in: "zh_Hans").compactMap { misread($0, as: Page.simplifiedChinese.encoding) }
            .filter { $0.unicodeScalars.contains { $0.value >= 0x80 } }
        for (reader, allowed) in [([String](), 3), (["zh-Hans-CN"], 0)] {
            var files = 0
            var hangul = 0
            for index in stride(from: 0, to: names.count - 2, by: 3) {
                files += 1
                let texts = LegacyTagText.repaired(Array(names[index...index + 2]), readerLanguages: reader)
                let readsAsHangul = texts.contains { $0?.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) } ?? false }
                if readsAsHangul { hangul += 1 }
            }
            XCTAssertGreaterThan(files, 300)
            XCTAssertLessThanOrEqual(hangul, allowed, "read by \(reader)")
        }
    }

    func testEUCJapaneseIsBelievedOnlyWithKana() {
        let euc = Page.japaneseEUC.encoding
        XCTAssertEqual(repaired(["中島みゆき", "糸"], writtenAs: euc), ["中島みゆき", "糸"])
        XCTAssertNotEqual(repaired(["東京事変", "群青日和", "教育"], writtenAs: euc), ["東京事変", "群青日和", "教育"])
        let chineseWithKana = ["周杰伦", "爱の诗", "七里香"]
        XCTAssertEqual(repaired(chineseWithKana, writtenAs: Page.simplifiedChinese.encoding), chineseWithKana)
    }

    func testTextThatWasReadProperlyIsLeftAlone() {
        let file: [String?] = ["周杰伦", "Björk", nil, "", "Кино", "아이유", "Plain"]
        for reader in Self.readers {
            XCTAssertEqual(LegacyTagText.repaired(file, readerLanguages: reader), file)
            XCTAssertFalse(LegacyTagText.wasMisread(file, readerLanguages: reader))
        }
    }

    /// A trim takes the no-break space that is the second byte of a Shift-JIS «あ», so the stored text can no longer
    /// be repaired; the control code left in front still says the file must be read again.
    func testStoredTextThatLostAByteToATrimIsStillKnownAsMisread() throws {
        let read = try XCTUnwrap(misread("さあ", as: Page.japanese.encoding))
        let stored = read.trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertNotEqual(stored, read)
        XCTAssertTrue(LegacyTagText.wasMisread([stored], readerLanguages: []))
        XCTAssertEqual(LegacyTagText.repaired([read, misread("宇多田ヒカル", as: Page.japanese.encoding)], readerLanguages: []), ["さあ", "宇多田ヒカル"])
    }
}
#endif
