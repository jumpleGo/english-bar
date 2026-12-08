import Foundation

public struct TypedWord: Sendable, Hashable {
    public var word: String
    public var ok: Bool
}

public struct TypedResult: Sendable {
    public var ok: Bool
    public var typo: Bool
    // Слова эталона и совпали ли они
    public var words: [TypedWord]
    // Зачтено, но артикли не те или пропущены
    public var articleSlip: Bool = false
}

// Проверка введённого перевода: прощаем регистр, пунктуацию, апострофы и одну опечатку в длинном слове
public enum AnswerCheck {
    public static func normalize(_ s: String) -> [String] {
        let low = s.lowercased().replacingOccurrences(of: "’", with: "'")
        // Любая пунктуация, включая китайскую и испанскую (。，？¿¡)
        let clean = String(low.unicodeScalars.filter { !CharacterSet.punctuationCharacters.contains($0) && !CharacterSet.symbols.contains($0) }.map(Character.init))
        return clean.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    public static func typed(_ input: String, expected: String) -> TypedResult {
        let got = normalize(input)
        let exp = normalize(expected)
        // Исходные слова эталона для показа
        let shown = expected.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !got.isEmpty else {
            return TypedResult(ok: false, typo: false, words: shown.map { TypedWord(word: $0, ok: false) })
        }
        let pairs = align(exp, got)
        var typo = false
        var oks: [Bool] = []
        for (i, e) in exp.enumerated() {
            guard let g = pairs[i] else { oks.append(false); continue }
            if g == e { oks.append(true) }
            else if forgivable(e, g) { oks.append(true); typo = true }
            else { oks.append(false) }
        }
        // Зачёт — по смысловым словам: артикли не важны, сокращения равны полной форме
        let gc = core(got), ec = core(exp)
        let ok = gc.count == ec.count && zip(ec, gc).allSatisfy { forgivable($0, $1) }
        if ok && zip(ec, gc).contains(where: { $0 != $1 }) { typo = true }
        let slip = ok && exp.filter { articles.contains($0) } != got.filter { articles.contains($0) }
        // При зачёте смысловые слова зелёные, артикли — как вышло при выравнивании
        if ok { oks = exp.enumerated().map { i, e in articles.contains(e) ? oks[i] : true } }
        let words = shown.count == exp.count
            ? zip(shown, oks).map { TypedWord(word: $0, ok: $1) }
            : zip(exp, oks).map { TypedWord(word: $0, ok: $1) }
        return TypedResult(ok: ok, typo: ok && typo, words: words, articleSlip: slip)
    }

    static let articles: Set<String> = ["a", "an", "the"]
    // Ключи без апострофа: normalize его выкидывает. Двусмысленные (its, well, were, id, lets) не раскрываем
    static let contractions: [String: [String]] = [
        "im": ["i", "am"], "youre": ["you", "are"], "theyre": ["they", "are"],
        "hes": ["he", "is"], "shes": ["she", "is"], "thats": ["that", "is"], "whats": ["what", "is"],
        "theres": ["there", "is"], "ive": ["i", "have"], "youve": ["you", "have"], "weve": ["we", "have"],
        "theyve": ["they", "have"], "ill": ["i", "will"], "youll": ["you", "will"], "itll": ["it", "will"],
        "youd": ["you", "would"], "dont": ["do", "not"], "doesnt": ["does", "not"], "didnt": ["did", "not"],
        "isnt": ["is", "not"], "arent": ["are", "not"], "wasnt": ["was", "not"], "werent": ["were", "not"],
        "havent": ["have", "not"], "hasnt": ["has", "not"], "wont": ["will", "not"], "wouldnt": ["would", "not"],
        "cant": ["can", "not"], "cannot": ["can", "not"], "couldnt": ["could", "not"], "shouldnt": ["should", "not"],
    ]

    // Смысловые слова: без артиклей, сокращения раскрыты
    static func core(_ words: [String]) -> [String] {
        words.flatMap { contractions[$0] ?? [$0] }.filter { !articles.contains($0) }
    }

    // Сопоставление слов эталона со сказанным/введённым: LCS с допуском похожих слов
    public static func align(_ exp: [String], _ got: [String]) -> [String?] {
        let n = exp.count, m = got.count
        var dp = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                dp[i][j] = similar(exp[i], got[j]) ? dp[i + 1][j + 1] + 1 : max(dp[i + 1][j], dp[i][j + 1])
            }
        }
        var out = [String?](repeating: nil, count: n)
        var i = 0, j = 0
        while i < n && j < m {
            if similar(exp[i], got[j]) && dp[i][j] == dp[i + 1][j + 1] + 1 { out[i] = got[j]; i += 1; j += 1 }
            else if dp[i + 1][j] >= dp[i][j + 1] { i += 1 }
            else { j += 1 }
        }
        return out
    }

    // Слова, которые нельзя путать: опечатка в одну букву меняет смысл
    static let confusables: Set<String> = [
        "than|then", "from|form", "were|where", "live|life", "lose|lost", "lose|loose", "want|went",
        "affect|effect", "advice|advise", "desert|dessert", "breath|breathe", "cloth|clothe",
        "week|weak", "fell|feel", "whose|whole",
    ]

    // Прощаемая опечатка: одна буква в длинном слове, но не другое слово и не другая форма
    static func forgivable(_ e: String, _ g: String) -> Bool {
        if e == g { return true }
        guard e.count >= 4, distance(e, g) <= 1,
              !confusables.contains("\(e)|\(g)"), !confusables.contains("\(g)|\(e)") else { return false }
        let (long, short) = e.count >= g.count ? (e, g) : (g, e)
        return !["s", "d", "r"].contains { long == short + $0 }
    }

    static func similar(_ a: String, _ b: String) -> Bool {
        a == b || (a.count >= 4 && distance(a, b) <= 1)
    }

    public static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var prev = Array(0...y.count)
        for i in 1...x.count {
            var cur = [i] + Array(repeating: 0, count: y.count)
            for j in 1...y.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return prev[y.count]
    }
}
