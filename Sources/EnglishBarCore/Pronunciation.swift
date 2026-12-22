import Foundation

// Слово, услышанное распознаванием, с уверенностью 0…1
public struct HeardWord: Sendable, Hashable {
    public var text: String
    public var confidence: Float
    public init(text: String, confidence: Float) { self.text = text; self.confidence = confidence }
}

public enum Grade: String, Codable, Sendable { case good, unsure, bad }

public struct SpokenWord: Codable, Hashable, Sendable {
    public var word: String
    public var heard: String?
    public var grade: Grade
    public init(word: String, heard: String?, grade: Grade) { self.word = word; self.heard = heard; self.grade = grade }
}

// Попытка произнести фразу — журнал для статистики и ночного разбора
public struct SpeechAttempt: Codable, Hashable, Sendable {
    public var t: Date
    public var id: String
    public var lang: String
    public var score: Int
    public var heard: String
    // Слова, которые не распознались или распознались неуверенно
    public var weak: [String]
    // Разбор по звукам (если модель есть): сколько раз звук встретился и какие замены услышаны
    public var tested: [String: Int]?
    public var slips: [SoundSlip]?

    public init(t: Date, id: String, lang: String, score: Int, heard: String, weak: [String], tested: [String: Int]? = nil, slips: [SoundSlip]? = nil) {
        self.t = t; self.id = id; self.lang = lang; self.score = score; self.heard = heard; self.weak = weak
        self.tested = tested; self.slips = slips
    }
}

// Оценка произношения по распознаванию: совпали ли слова эталона и насколько уверенно
public enum Pronunciation {
    public static let passScore = 70
    public static let sureConfidence: Float = 0.7
    public static let logLimit = 5000

    // Фраза вспомнена: все слова, кроме артиклей, прозвучали
    public static func recalled(_ words: [SpokenWord]) -> Bool {
        words.allSatisfy { AnswerCheck.articles.contains($0.word) || $0.grade != .bad }
    }

    // То же по распознанному тексту: «I am» засчитывается за «I'm», артикли не важны
    public static func recalled(expected: String, heard: String) -> Bool {
        let exp = AnswerCheck.core(AnswerCheck.normalize(expected))
        let got = AnswerCheck.core(AnswerCheck.normalize(heard))
        return !exp.isEmpty && AnswerCheck.align(exp, got).allSatisfy { $0 != nil }
    }

    public static func score(expected: String, heard: [HeardWord], lang: String) -> (score: Int, words: [SpokenWord]) {
        let cjk = lang.hasPrefix("zh")
        // Для китайского сверяем по иероглифам, иначе по словам
        let units: (String) -> [String] = { s in
            cjk ? AnswerCheck.normalize(s).joined().map(String.init) : AnswerCheck.normalize(s)
        }
        let exp = units(expected)
        var got: [String] = []
        var conf: [Float] = []
        for h in heard {
            let u = units(h.text)
            got += u
            conf += Array(repeating: h.confidence, count: u.count)
        }
        guard !exp.isEmpty else { return (0, []) }
        let aligned = AnswerCheck.align(exp, got)
        // Уверенность совпавшего слова: ищем его позицию в услышанном по порядку
        var j = 0
        var words: [SpokenWord] = []
        var sum = 0.0
        for (i, e) in exp.enumerated() {
            guard let g = aligned[i] else { words.append(SpokenWord(word: e, heard: nil, grade: .bad)); continue }
            while j < got.count && got[j] != g { j += 1 }
            let c = j < conf.count ? conf[j] : 1
            j += 1
            let grade: Grade = c >= sureConfidence ? .good : .unsure
            sum += grade == .good ? 1 : 0.6
            words.append(SpokenWord(word: e, heard: g, grade: grade))
        }
        return (Int((100 * sum / Double(exp.count)).rounded()), words)
    }
}
