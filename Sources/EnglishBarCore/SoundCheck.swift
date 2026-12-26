import Foundation

// Звук фразы: эталон, допустимые варианты носителей и типичные замены русского акцента
public struct SoundTarget: Hashable, Sendable {
    public let key: String          // звук в словаре без ударения: «TH»
    public let word: Int            // номер слова во фразе
    let accept: [[String]]          // первый — основной
    let swaps: [[String]]           // пусто — звук не оцениваем
    let soft: Bool                  // звонкий на конце слова: его глушат и носители
}

public struct SoundWord: Hashable, Sendable {
    public let text: String
    public let known: Bool          // есть в словаре — можно оценить
}

// Замена, которую услышала модель
public struct SoundSlip: Codable, Hashable, Sendable {
    public var word: String
    public var sound: String
    public var got: String
    public init(word: String, sound: String, got: String) { self.word = word; self.sound = sound; self.got = got }
}

public struct WordSound: Hashable, Sendable {
    public var word: String
    public var grade: Grade
    public var slips: [SoundSlip]
}

public struct SoundReport: Sendable {
    public var score: Int
    public var words: [WordSound]
    // Сколько раз каждый оцениваемый звук встретился в сказанных словах
    public var tested: [String: Int]
    // Сказано что-то другое — разбирать звуки нет смысла
    public var offPhrase: Bool
    public var slips: [SoundSlip] { words.flatMap(\.slips) }
    // Прозвучали все слова, артикли не важны
    public var allSaid: Bool { !offPhrase && missing.allSatisfy { AnswerCheck.articles.contains($0) } }
    public var missing: [String] { words.filter { $0.grade == .bad && $0.slips.isEmpty }.map(\.word) }
}

// Словарь произношения CMUdict: слово → звуки ARPAbet (до двух вариантов)
public final class SoundLexicon: Sendable {
    private let map: [String: [[String]]]

    public init(cmudict text: String) {
        var m: [String: [[String]]] = [:]
        m.reserveCapacity(130_000)
        for line in text.split(separator: "\n") {
            let body = line.split(separator: "#", maxSplits: 1)[0]
            let parts = body.split(separator: " ")
            guard parts.count > 1 else { continue }
            let w = String(parts[0].prefix { $0 != "(" })
            if (m[w]?.count ?? 0) < 2 { m[w, default: []].append(parts.dropFirst().map(String.init)) }
        }
        map = m
    }

    public func variants(_ word: String) -> [[String]] {
        map[word] ?? map[word.trimmingCharacters(in: CharacterSet(charactersIn: "'"))] ?? []
    }

    // Слова фразы без пунктуации; дефис делит слово
    public static func split(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "’", with: "'")
            .components(separatedBy: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz'").inverted)
            .filter { $0.contains(where: \.isLetter) }
    }

    // Есть ли во фразе звук (для подбора тренировки)
    public func sounds(in text: String) -> Set<String> {
        var out = Set<String>()
        for w in Self.split(text) {
            guard let v = variants(w).first else { continue }
            for t in SoundCheck.targets(v, word: 0, text: w) where !t.swaps.isEmpty { out.insert(t.key) }
        }
        return out
    }
}

// Разбор произношения: вероятность записи с эталонным звуком против типичной замены (CTC)
public enum SoundCheck {
    // Пороги отрыва замены от эталона; калибровка — docs/PROJECT.md
    static let minMargin: Float = -1, minGain: Float = 4.5
    static let softMargin: Float = 0, softGain: Float = 8
    // Без эталонной озвучки — строже
    static let bareMargin: Float = 1.5, bareSoft: Float = 4
    // На столько запись хуже объясняется фразой, чем лучшим набором звуков (на кадр)
    static let offPhraseGap: Float = 0.75
    // Одно слово с сильным акцентом далеко от эталона само по себе — порог мягче
    static let offWordGap: Float = 1

    // Короткие служебные слова в речи редуцируются — гласные в них не оцениваем
    static let weakWords: Set<String> = [
        "a", "an", "the", "to", "of", "and", "for", "that", "at", "can", "have", "has", "had", "was", "were", "from", "are", "or", "as",
        "your", "you", "do", "could", "would", "should", "will", "with", "them", "us", "but", "it", "is", "in", "on", "he", "his", "her",
        "him", "be", "been", "we", "she", "me", "i'm", "if", "than", "then", "some", "just", "my", "so", "they", "their", "there",
    ]

    private static let ipa: [String: [String]] = [
        "AA": ["ɑː", "ɑ", "ɔ", "ɔː", "a", "aː"], "AE": ["æ"], "AH": ["ʌ", "ɐ", "ə"], "AO": ["ɔː", "ɔ", "ɑː", "oː", "ɑ"],
        "AW": ["aʊ"], "AY": ["aɪ"], "B": ["b"], "CH": ["tʃ"], "D": ["d", "ɾ"], "DH": ["ð"], "EH": ["ɛ"], "ER": ["ɜː", "ɚ", "ɜ"],
        "EY": ["eɪ"], "F": ["f"], "G": ["ɡ"], "HH": ["h"], "IH": ["ɪ", "ᵻ"], "IY": ["iː", "i"], "JH": ["dʒ"], "K": ["k"], "L": ["l"],
        "M": ["m"], "N": ["n"], "NG": ["ŋ"], "OW": ["oʊ", "o", "oː"], "OY": ["ɔɪ"], "P": ["p"], "R": ["ɹ"], "S": ["s"], "SH": ["ʃ"],
        "T": ["t", "ɾ", "ʔ"], "TH": ["θ"], "UH": ["ʊ"], "UW": ["uː", "u"], "V": ["v"], "W": ["w"], "Y": ["j"], "Z": ["z"], "ZH": ["ʒ"],
    ]
    private static let weakVowel = ["ə", "ɐ", "ɪ", "ᵻ", "i", "iː", "ʌ", "ɚ", "ʊ", "u", "uː", "ɛ", "æ", "ɔ", "ɔː", "ɑː", "oʊ"]
    // Гласная + R модель пишет одним знаком
    private static let rhotic: [String: [[String]]] = [
        "AA": [["ɑːɹ"], ["ɑː", "ɹ"]], "AO": [["ɔːɹ"], ["oːɹ"], ["ɔː", "ɹ"]], "EH": [["ɛɹ"], ["ɛ", "ɹ"]],
        "IH": [["ɪɹ"], ["ɪ", "ɹ"], ["iə"]], "IY": [["ɪɹ"], ["iː", "ɹ"]], "UH": [["ʊɹ"], ["ʊ", "ɹ"], ["ɔːɹ"]],
    ]
    private static let swaps: [String: [[String]]] = [
        "TH": [["s"], ["t"], ["f"]], "DH": [["z"], ["d"], ["v"]], "W": [["v"], ["ʋ"]], "V": [["w"], ["f"]],
        "IH": [["iː"], ["i"]], "IY": [["ɪ"]], "AE": [["ɛ"], ["e"], ["ʌ"]], "NG": [["n"], ["n", "ɡ"], ["n", "k"]],
        "HH": [["x"]], "R": [["r"]], "ER": [["ɛ"], ["ɛ", "r"], ["ɛɹ"], ["ɔː"], ["ɔːɹ"]], "AH": [["ɑː"], ["a"]],
        "UH": [["uː"], ["u"]], "UW": [["ʊ"]], "EY": [["ɛ"], ["e"]], "OW": [["ɔ"], ["ɔː"]],
        "D": [["t"]], "Z": [["s"]], "B": [["p"]], "G": [["k"]],
    ]
    private static let vowels: Set<String> = ["AA", "AE", "AH", "AO", "AW", "AY", "EH", "ER", "EY", "IH", "IY", "OW", "OY", "UH", "UW"]

    static var judged: [String] { Array(swaps.keys) }

    static func targets(_ arpa: [String], word: Int, text: String) -> [SoundTarget] {
        let weak = weakWords.contains(text)
        var out: [SoundTarget] = []
        var i = 0
        while i < arpa.count {
            let raw = arpa[i], key = raw.filter(\.isLetter)
            let last = i == arpa.count - 1
            if i + 1 < arpa.count, arpa[i + 1] == "R", let r = rhotic[key] {
                out.append(SoundTarget(key: key + "R", word: word, accept: r + (weak ? [["ɚ"], ["ə"]] : []), swaps: [], soft: false))
                i += 2
                continue
            }
            var accept = (ipa[key] ?? []).map { [$0] }
            var bad = swaps[key] ?? []
            var soft = false
            if vowels.contains(key), weak || raw.hasSuffix("0") {
                // Безударная гласная: любая редукция — норма
                accept += weakVowel.filter { !accept.contains([$0]) }.map { [$0] }
                bad = []
            }
            switch key {
            case "D", "Z", "B", "G":
                // Оглушение важно только на конце слова; у служебных слов не трогаем
                if last, !weak { soft = true } else { bad = [] }
            case "V":
                if last { bad = weak ? [] : [["f"]]; soft = true }
            case "HH": if weak { accept.append([]) }
            case "DH", "TH":
                if text == "with" { accept = [["ð"], ["θ"]] }
            default: break
            }
            out.append(SoundTarget(key: key, word: word, accept: accept, swaps: bad, soft: soft))
            i += 1
        }
        return out
    }

    // Лучшая замена для каждого звука и её отрыв от эталона
    struct Margin { var got: [String]; var value: Float }
    struct Analysis {
        var words: [SoundWord] = []
        var targets: [SoundTarget] = []
        var margins: [Int: [[String]: Float]] = [:]
        var skipped: Set<Int> = []      // слова, без которых запись объясняется лучше
        var gap: Float = 0
    }

    // logp — кадры × звуки, vocab — номер звука, blank — номер пустого знака
    static func analyze(_ text: String, logp: [Float], width: Int, vocab: [String: Int], blank: Int, lexicon: SoundLexicon) -> Analysis {
        let frames = width > 0 ? logp.count / width : 0
        let texts = SoundLexicon.split(text)
        var a = Analysis()
        a.words = texts.map { SoundWord(text: $0, known: !lexicon.variants($0).isEmpty) }
        guard frames > 1, a.words.contains(where: \.known) else { return a }
        let score: ([[Int]]) -> [Float] = { ctc(logp, frames: frames, width: width, blank: blank, sequences: $0) }
        let ids: ([[String]]) -> [Int] = { $0.flatMap { $0.compactMap { vocab[$0] } } }

        // Второй словарный вариант слова берём, если он лучше подходит к записи
        #if canImport(Darwin)
        var perWord = texts.enumerated().map { i, w in lexicon.variants(w).first.map { targets($0, word: i, text: w) } ?? [] }
        #else
        // Linux: компилятор путает функцию targets с переменной ниже — то же самое, но через Self
        var perWord = texts.enumerated().map { i, w in lexicon.variants(w).first.map { Self.targets($0, word: i, text: w) } ?? [] }
        #endif
        let build: ([[SoundTarget]]) -> [Int] = { ids($0.flatMap { $0 }.map { $0.accept[0] }) }
        var alt: [(Int, [SoundTarget])] = []
        for (i, w) in texts.enumerated() {
            let v = lexicon.variants(w)
            if v.count > 1 { alt.append((i, targets(v[1], word: i, text: w))) }
        }
        if !alt.isEmpty {
            let s = score([build(perWord)] + alt.map { i, t in var p = perWord; p[i] = t; return build(p) })
            for (n, (i, t)) in alt.enumerated() where s[n + 1] > s[0] { perWord[i] = t }
        }
        let targets = perWord.flatMap { $0 }
        a.targets = targets

        let knownWords = a.words.indices.filter { a.words[$0].known }
        // Последовательность звуков без пропавших слов
        let seq: ([[String]], Set<Int>) -> [Int] = { c, omit in ids(zip(targets, c).filter { !omit.contains($0.0.word) }.map(\.1)) }

        // Два прохода: пропавшее слово портит разбор соседей, поэтому без него считаем заново
        var base: Float = 0
        for pass in 0..<2 {
            let omit = a.skipped
            // Подгоняем допустимые варианты под запись: носители говорят по-разному
            var chosen = targets.map { $0.accept[0] }
            var trials: [(Int, [String])] = []
            for (i, t) in targets.enumerated() where !omit.contains(t.word) { for v in t.accept.dropFirst() { trials.append((i, v)) } }
            if !trials.isEmpty {
                let s = score([seq(chosen, omit)] + trials.map { i, v in var c = chosen; c[i] = v; return seq(c, omit) })
                var best: [Int: Float] = [:]
                for (n, (i, v)) in trials.enumerated() where s[n + 1] > max(s[0], best[i] ?? -.infinity) { best[i] = s[n + 1]; chosen[i] = v }
            }
            // Замены и пропуски слов
            var swapsList: [(Int, [String])] = []
            for (i, t) in targets.enumerated() where !omit.contains(t.word) { for v in t.swaps { swapsList.append((i, v)) } }
            let present = knownWords.filter { !omit.contains($0) }
            var seqs = [seq(chosen, omit)]
            seqs += swapsList.map { i, v in var c = chosen; c[i] = v; return seq(c, omit) }
            seqs += present.map { seq(chosen, omit.union([$0])) }
            let s = score(seqs)
            base = s[0]
            a.margins = [:]
            for (n, (i, v)) in swapsList.enumerated() { a.margins[i, default: [:]][v] = s[n + 1] - s[0] }
            if pass == 1 { break }
            for (n, w) in present.enumerated() where s[1 + swapsList.count + n] - s[0] > 2 { a.skipped.insert(w) }
            if a.skipped.isEmpty || a.skipped.count == knownWords.count { break }
        }

        // Насколько сказанное хуже объясняется фразой, чем лучшим набором звуков
        var greedy: Float = 0
        for t in 0..<frames { greedy += logp[(t * width)..<((t + 1) * width)].max() ?? 0 }
        a.gap = (greedy - base) / Float(frames)
        return a
    }

    static func report(_ a: Analysis, reference: Analysis?) -> SoundReport {
        // Эталон годится, только если разобран на те же звуки
        let ref = reference.flatMap { $0.targets.map(\.key) == a.targets.map(\.key) ? $0 : nil }
        var slips: [Int: [SoundSlip]] = [:]
        var tested: [String: Int] = [:]
        for (i, t) in a.targets.enumerated() where !t.swaps.isEmpty && !a.skipped.contains(t.word) {
            tested[t.key, default: 0] += 1
            var best: Margin?
            for (got, m) in a.margins[i] ?? [:] {
                let ok: Bool
                if let r = ref?.margins[i]?[got] {
                    ok = m > (t.soft ? softMargin : minMargin) && m - r > (t.soft ? softGain : minGain)
                } else {
                    ok = m > (t.soft ? bareSoft : bareMargin)
                }
                if ok, m > (best?.value ?? -.infinity) { best = Margin(got: got, value: m) }
            }
            if let best {
                slips[t.word, default: []].append(SoundSlip(word: a.words[t.word].text, sound: t.key, got: best.got.joined()))
            }
        }
        var sum = 0.0, n = 0
        let words = a.words.enumerated().map { i, w in
            guard w.known else { return WordSound(word: w.text, grade: .good, slips: []) }
            n += 1
            if a.skipped.contains(i) { return WordSound(word: w.text, grade: .bad, slips: []) }
            let bad = slips[i] ?? []
            // Чистое слово — 1, одна замена — половина, две и больше — четверть
            sum += bad.isEmpty ? 1 : bad.count == 1 ? 0.5 : 0.25
            return WordSound(word: w.text, grade: bad.isEmpty ? .good : bad.count == 1 ? .unsure : .bad, slips: bad)
        }
        let off = n == 0 || (n == 1 ? a.gap > offWordGap : a.gap > offPhraseGap || a.skipped.count * 2 > n)
        return SoundReport(score: n == 0 ? 0 : Int((100 * sum / Double(n)).rounded()), words: words, tested: off ? [:] : tested, offPhrase: off)
    }

    // Логарифм вероятности каждой последовательности звуков (прямой проход CTC)
    static func ctc(_ logp: [Float], frames: Int, width: Int, blank: Int, sequences: [[Int]]) -> [Float] {
        let none = -Float.infinity
        #if canImport(Darwin)
        @inline(__always) func add(_ a: Float, _ b: Float) -> Float {
            let hi = max(a, b), d = min(a, b) - hi
            return d > -16 ? hi + log1pf(expf(d)) : hi
        }
        #else
        // Linux: компилятор требует @Sendable для вызова из concurrentPerform, расчёт тот же
        @Sendable @inline(__always) func add(_ a: Float, _ b: Float) -> Float {
            let hi = max(a, b), d = min(a, b) - hi
            return d > -16 ? hi + log1pf(expf(d)) : hi
        }
        #endif
        var out = [Float](repeating: none, count: sequences.count)
        out.withUnsafeMutableBufferPointer { res in
            nonisolated(unsafe) let res = res
            logp.withUnsafeBufferPointer { lp in
                nonisolated(unsafe) let lp = lp
                DispatchQueue.concurrentPerform(iterations: sequences.count) { k in
                    let seq = sequences[k], n = 2 * seq.count + 1
                    var ext = [Int](repeating: blank, count: n)
                    for (i, s) in seq.enumerated() { ext[2 * i + 1] = s }
                    var a = [Float](repeating: none, count: n)
                    a[0] = lp[blank]
                    if n > 1 { a[1] = lp[ext[1]] }
                    for t in 1..<frames {
                        let row = t * width
                        // Состояния, до которых ещё не дойти, не считаем
                        let top = min(n - 1, 2 * t + 1)
                        for j in stride(from: top, through: 0, by: -1) {
                            var v = a[j]
                            if j > 0 { v = add(v, a[j - 1]) }
                            if j > 1, ext[j] != blank, ext[j] != ext[j - 2] { v = add(v, a[j - 2]) }
                            a[j] = v == none ? none : v + lp[row + ext[j]]
                        }
                    }
                    res[k] = n > 1 ? add(a[n - 1], a[n - 2]) : a[0]
                }
            }
        }
        return out
    }
}
