import Foundation
import CryptoKit

/// Pronunciation only. Original text and Locators stay on the playback timeline.
final class PiperEnglishFrontend {
    struct Output {
        let phones: String
        let words: Int
        let approximated: Int
        let spelled: Int
    }

    private let dictionary: [String: String]
    private let vocabulary: Set<Unicode.Scalar>
    private let numbers: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .spellOut
        return formatter
    }()
    private static let tokenizer = try! NSRegularExpression(pattern:
        #"(?i)(?:[a-z]\.){2,}|(?:mr|mrs|ms|dr|prof|jr|sr|st|etc|vs|no)\.|[a-z]+(?:'[a-z]+)*|[$£€]?[0-9]+(?:,[0-9]{3})*(?:\.[0-9]+)?(?:st|nd|rd|th)?|[^\s]"#)
    private static let letters = [
        "ˈeɪ","bˈiː","sˈiː","dˈiː","ˈiː","ˈɛf","dʒˈiː","ˈeɪtʃ","ˈaɪ","dʒˈeɪ","kˈeɪ",
        "ˈɛl","ˈɛm","ˈɛn","ˈoʊ","pˈiː","kjˈuː","ˈɑːɹ","ˈɛs","tˈiː","jˈuː","vˈiː",
        "dˈʌbəl jˈuː","ˈɛks","wˈaɪ","zˈiː"
    ]
    private static let abbreviations = [
        "mr.":"mister","mrs.":"missus","ms.":"ms","dr.":"doctor","prof.":"professor",
        "jr.":"junior","sr.":"senior","st.":"saint","etc.":"et cetera","vs.":"versus","no.":"number",
        "e.g.":"for example","i.e.":"that is"
    ]
    private static let digits = ["zero","one","two","three","four","five","six","seven","eight","nine"]
    private static let ordinals = [
        "one":"first","two":"second","three":"third","five":"fifth","eight":"eighth",
        "nine":"ninth","twelve":"twelfth","zero":"zeroth"
    ]
    // Editorial pronunciations for recurring literary names, not imported from the Lab lexicon.
    private static let editorial = [
        "remix":"ɹˈiːmɪks","longbourn":"lˈɔːŋbɔːɹn","netherfield":"nˈɛðɚfiːld",
        "meryton":"mˈɛɹɪtən","pemberley":"pˈɛmbɚli","rosings":"ɹˈoʊzɪŋz",
        "hertfordshire":"hˈɑːɹtfɚdʃɚ","bourgh":"bˈɜːɡ","hunsford":"hˈʌnzfɚd",
        "lestrade":"ləstɹˈeɪd","hosmer":"hˈɑːzmɚ","windibank":"wˈɪndibæŋk",
        "hatherley":"hˈæðɚli","boscombe":"bˈɑːskəm","roylott":"ɹˈɔɪlɑːt",
        "merryweather":"mˈɛɹiwɛðɚ","wolfshiem":"wˈʊlfʃaɪm","klipspringer":"klˈɪpspɹɪŋɚ",
        "eckleburg":"ˈɛkəlbɜːɡ","weena":"wˈiːnə","morlock":"mˈɔːɹlɑːk","eloi":"ˈiːlɔɪ",
        "the":"ðə","of":"əv","to":"tə","was":"wəz","mrs":"mˈɪsɪz","missus":"mˈɪsɪz",
        "a":"ə","i":"ˈaɪ","ebooks":"ˈiːbʊks","ebook":"ˈiːbʊk"
    ]

    init(directory: URL) throws {
        let data = try Data(contentsOf: directory.appendingPathComponent("en-US.ipa.tsv"))
        guard SHA256.hash(data: data).map({ String(format:"%02x", $0) }).joined()
                == "74f6db5357079a658f325adeead02055ebadb27d01f1332e82f8cdce627b29af" else {
            throw PiperSpeechError.unavailable
        }
        var entries = [String: String]()
        entries.reserveCapacity(125_000)
        String(decoding: data, as: UTF8.self).enumerateLines { line, _ in
            if let tab = line.firstIndex(of: "\t") {
                entries[String(line[..<tab])] = String(line[line.index(after: tab)...])
            }
        }
        dictionary = entries.merging(Self.editorial) { _, new in new }
        let tokens = try String(contentsOf: directory.appendingPathComponent("tokens.txt"), encoding: .utf8)
        vocabulary = Set(tokens.split(separator: "\n").compactMap { $0.unicodeScalars.first })
    }

    func pronounce(_ original: String) throws -> Output {
        var input = original.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier:"en_US"))
        for (from,to) in [("’","'"),("‘","'"),("ʼ","'"),("\u{2060}",""),("\u{00AD}",""),
                          ("æ","ae"),("œ","oe"),("Æ","Ae"),("Œ","Oe"),("ß","ss"),("½"," one half "),
                          ("¼"," one quarter "),("¾"," three quarters "),("…","."),("&"," and "),("%"," percent ")] {
            input = input.replacingOccurrences(of: from, with: to)
        }
        var parts: [String] = [], count = 0, approximated = 0, spelled = 0
        func add(_ word: String, asLetters: Bool = false) throws {
            let key = word.lowercased()
            guard !key.isEmpty, key.utf8.allSatisfy({ $0 == 39 || (97...122).contains($0) }) else {
                throw PiperSpeechError.unsupportedText
            }
            count += 1
            if !asLetters, let ipa = pronunciation(key) { parts.append(ipa); return }
            if !asLetters, let guess = Self.estimate(key) {
                approximated += 1
                parts.append(guess)
                return
            }
            spelled += 1
            for c in key.utf8 where c != 39 { parts.append(Self.letters[Int(c) - 97]) }
        }
        for match in Self.tokenizer.matches(in: input, range: NSRange(input.startIndex...,in:input)) {
            guard let range = Range(match.range,in:input) else { throw PiperSpeechError.unsupportedText }
            let token = String(input[range]), key = token.lowercased()
            if let phrase = Self.abbreviations[key] {
                for w in phrase.split(separator:" ") { try add(String(w)) }
            } else if token.contains(where: \.isNumber) {
                for w in try numericWords(key) { try add(w) }
            } else if token.contains(where: \.isLetter) {
                if let roman = Self.romanNumber(token), count == 0 || parts.last == dictionary["chapter"] {
                    for w in try numericWords(String(roman)) { try add(w) }
                } else {
                    try add(token.replacingOccurrences(of: ".",with:""),
                            asLetters: token.contains(".") || ["FBI","BBC","USA","UK","NYC","US","UFO","VIP"].contains(token))
                }
            } else if !parts.isEmpty {
                if ".,:;!?".contains(token) { parts.append(token) }
                else if "—–⸺⸻".contains(token) { parts.append(",") }
            }
        }
        guard count > 0 else { throw PiperSpeechError.unsupportedText }
        let ipa = parts.joined(separator: " ")
        guard ipa.unicodeScalars.allSatisfy(vocabulary.contains) else { throw PiperSpeechError.unsupportedText }
        return Output(phones: ipa, words: count, approximated: approximated, spelled: spelled)
    }

    private func numericWords(_ value: String) throws -> [String] {
        var raw = value.replacingOccurrences(of:",",with:"")
        let currency = ["$":"dollar","£":"pound","€":"euro"][String(raw.prefix(1))]
        if currency != nil { raw.removeFirst() }
        let ordinal = ["st","nd","rd","th"].contains(String(raw.suffix(2)))
        if ordinal { raw.removeLast(2) }
        let halves = raw.split(separator:".")
        guard let whole = halves.first, whole.utf8.allSatisfy({ (48...57).contains($0) }) else {
            throw PiperSpeechError.unsupportedText
        }
        func digits(_ s: Substring) -> [String] { s.utf8.map { Self.digits[Int($0)-48] } }
        var result: [String]
        if whole.count <= 12, whole.count == 1 || whole.first != "0", let n = Int(whole),
           let name = numbers.string(from:NSNumber(value:n)) {
            result = name.split(whereSeparator: { !$0.isLetter }).map(String.init)
        } else { result = digits(whole) }
        if ordinal, let last = result.popLast() {
            result.append(Self.ordinals[last] ?? (last.hasSuffix("y") ? String(last.dropLast())+"ieth" : last+"th"))
        }
        if halves.count == 2 {
            guard halves[1].utf8.allSatisfy({ (48...57).contains($0) }) else { throw PiperSpeechError.unsupportedText }
            result += ["point"] + digits(halves[1])
        }
        if let currency { result.append(currency + (raw == "1" ? "" : "s")) }
        return result
    }

    private static func romanNumber(_ word: String) -> Int? {
        guard word != "I", word.count <= 8, word.allSatisfy({ "IVXL".contains($0) }) else { return nil }
        let tens = ["","X","XX","XXX","XL","L"], units = ["","I","II","III","IV","V","VI","VII","VIII","IX"]
        return (1...59).first { tens[$0/10]+units[$0%10] == word }
    }

    private func pronunciation(_ key: String) -> String? {
        if let known = dictionary[key] { return known }
        let american = key.replacingOccurrences(of:"our",with:"or").replacingOccurrences(of:"isation",with:"ization")
        if let known = dictionary[american] { return known }
        for suffix in ["'s","'ll","'ve","'re","'d","ing","ed","ly","es","s","ness","ship"] where key.hasSuffix(suffix) {
            let stem = String(key.dropLast(suffix.count))
            guard stem.count >= 2 else { continue }
            var candidates = [stem]
            if ["ing","ed","es"].contains(suffix) { candidates.append(stem+"e") }
            if stem.hasSuffix("i") { candidates.append(String(stem.dropLast())+"y") }
            if ["ing","ed"].contains(suffix), stem.last == stem.dropLast().last { candidates.append(String(stem.dropLast())) }
            guard let base = candidates.compactMap({dictionary[$0]}).first else { continue }
            switch suffix {
            case "'s","s","es":
                if "szʃʒ".contains(base.last!) { return base+"ɪz" }
                return base+("ptkfθ".contains(base.last!) ? "s" : "z")
            case "ed":
                if "td".contains(base.last!) { return base+"ɪd" }
                return base+("pkfθsʃ".contains(base.last!) ? "t" : "d")
            default:
                if let tail = ["'ll":"əl","'ve":"v","'re":"ɹ","'d":"d","ing":"ɪŋ","ly":"li","ness":"nəs","ship":"ʃɪp"][suffix] {
                    return base+tail
                }
            }
        }
        return nil
    }

    // Conservative English letter groups for names and uncommon inflections. Never discard a word.
    private static let groups = [
        ("tion","ʃən"),("sion","ʒən"),("tch","tʃ"),("igh","aɪ"),("dge","dʒ"),("sh","ʃ"),("ch","tʃ"),
        ("th","θ"),("ph","f"),("ck","k"),("ng","ŋ"),("qu","kw"),("wh","w"),("ee","iː"),("ea","iː"),
        ("oa","oʊ"),("oo","uː"),("oi","ɔɪ"),("oy","ɔɪ"),("ou","aʊ"),("ay","eɪ"),("ai","eɪ"),
        ("au","ɔː"),("aw","ɔː"),("er","ɚ"),("ir","ɜː"),("ur","ɜː"),("or","ɔːɹ"),("ar","ɑːɹ")
    ]
    private static let single = ["æ","b","k","d","ɛ","f","ɡ","h","ɪ","dʒ","k","l","m","n","ɑː","p","k","ɹ","s","t","ʌ","v","w","ks","i","z"]
    private static func estimate(_ word: String) -> String? {
        guard word.count > 2, word.contains(where: {"aeiouy".contains($0)}) else { return nil }
        var rest = word[...], ipa = "", stressed = false
        while let c = rest.first {
            if c == "'" { rest.removeFirst(); continue }
            if c == "e", rest.count == 1, stressed { break }
            let part: String
            if let group = groups.first(where:{ rest.hasPrefix($0.0) }) {
                part = group.1
                rest = rest.dropFirst(group.0.count)
            } else {
                rest.removeFirst()
                if c == "c", let next = rest.first, "eiy".contains(next) { part = "s" }
                else { part = single[Int(c.asciiValue!)-97] }
                if rest.first == c { rest.removeFirst() }
            }
            if !stressed, let head = part.first, "æɛɪɑʌiaouɔɜɚ".contains(head) {
                ipa += "ˈ"; stressed = true
            }
            ipa += part
        }
        return stressed ? ipa : nil
    }
}
