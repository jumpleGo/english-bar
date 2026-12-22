import Foundation

// Как объяснить звук: название, что сделать ртом
public struct SoundTip: Sendable {
    public let title: String
    public let how: String
}

public enum SoundGuide {
    public static let tips: [String: SoundTip] = [
        "TH": SoundTip(title: "th как в think", how: "Кончик языка между зубами, дуйте без голоса. Язык не прячьте за зубы."),
        "DH": SoundTip(title: "th как в this", how: "Кончик языка между зубами, но с голосом: зубы и язык слегка дрожат."),
        "W": SoundTip(title: "w как в we", how: "Губы трубочкой, как для «у», и сразу раскройте. Зубы губу не трогают."),
        "V": SoundTip(title: "v как в very", how: "Верхние зубы касаются нижней губы, голос включён до самого конца."),
        "IH": SoundTip(title: "короткое i как в ship", how: "Звук между «и» и «э»: коротко, рот расслаблен, без улыбки."),
        "IY": SoundTip(title: "долгое ee как в sheep", how: "Растяните губы в улыбке и тяните «и» подольше."),
        "AE": SoundTip(title: "a как в bad", how: "Откройте рот широко, как для «а», и скажите «э». Челюсть вниз."),
        "NG": SoundTip(title: "ng как в working", how: "Задняя часть языка прижата к нёбу, звук идёт в нос. В конце нет «г» и «к»."),
        "HH": SoundTip(title: "h как в have", how: "Просто выдох, как на стекло. Горло не скребёт, это не русское «х»."),
        "R": SoundTip(title: "r как в right", how: "Язык оттянут назад и ничего не касается. Он не дрожит, губы чуть округлены."),
        "ER": SoundTip(title: "er как в work", how: "Губы почти неподвижны, язык оттянут назад. Это один ровный звук, а не «ё» или «о»."),
        "AH": SoundTip(title: "u как в but", how: "Короткое расслабленное «а», рот едва открыт."),
        "UH": SoundTip(title: "короткое u как в good", how: "Коротко и расслабленно, губы не вытягивайте."),
        "UW": SoundTip(title: "долгое oo как в food", how: "Губы округлите и тяните «у» подольше."),
        "EY": SoundTip(title: "ay как в day", how: "Два звука слитно: «э», затем лёгкое «й»."),
        "OW": SoundTip(title: "o как в go", how: "Два звука слитно: «о», затем губы сужаются к «у»."),
        "D": SoundTip(title: "d на конце слова", how: "Не глушите в «т»: голос звучит до конца, а гласная перед ним длиннее."),
        "Z": SoundTip(title: "z на конце слова", how: "Не глушите в «с»: пусть в конце слышно жужжание."),
        "B": SoundTip(title: "b на конце слова", how: "Не глушите в «п»: голос звучит до смыкания губ."),
        "G": SoundTip(title: "g на конце слова", how: "Не глушите в «к»: голос звучит до конца, гласная длиннее."),
    ]

    private static let heardAs: [String: String] = [
        "s": "«с»", "t": "«т»", "f": "«ф»", "z": "«з»", "d": "«д»", "v": "«в»", "ʋ": "«в»", "w": "w", "iː": "долгое «и»", "i": "«и»",
        "ɪ": "короткое i", "ɛ": "«э»", "e": "«э»", "ʌ": "«а»", "n": "«н»", "nɡ": "«нг»", "nk": "«нк»", "x": "русское «х»", "r": "русское «р»",
        "ɛr": "«эр»", "ɛɹ": "«эр»", "ɔː": "«о»", "ɔːɹ": "«ор»", "ɔ": "«о»", "ɑː": "«а»", "a": "«а»", "uː": "долгое «у»", "u": "«у»",
        "ʊ": "короткое «у»", "p": "«п»", "k": "«к»",
    ]

    // «think: вместо th слышно «с»»
    public static func explain(_ s: SoundSlip) -> String {
        if s.sound.isEmpty { return "Слово «\(s.word)» не\u{00A0}разобрать. Послушайте эталон и\u{00A0}повторите медленно" }
        let name = (tips[s.sound]?.title ?? s.sound).components(separatedBy: " как в ")[0].components(separatedBy: " на конце")[0]
        return "В\u{00A0}«\(s.word)» вместо\u{00A0}\(name) слышно\u{00A0}\(heardAs[s.got] ?? s.got)"
    }
}

// Профиль акцента: какие звуки сбиваются и становится ли лучше
public struct AccentProfile: Sendable {
    public struct Row: Identifiable, Sendable, Equatable {
        public var id: String { sound }
        public let sound: String
        public let tried: Int
        public let missed: Int
        // Чистота в процентах за период и за предыдущий такой же (nil — данных мало)
        public let clean: Int
        public let before: Int?
    }

    public static let days = 14.0
    static let minTried = 3
    public let rows: [Row]
    public var weak: [String] { rows.filter { $0.clean < 90 }.map(\.sound) }

    public init(attempts: [SpeechAttempt], now: Date = Date()) {
        func count(_ from: Double, _ to: Double) -> [String: (Int, Int)] {
            var out: [String: (Int, Int)] = [:]
            for a in attempts {
                let age = now.timeIntervalSince(a.t) / 86_400
                guard age >= from, age < to, let tested = a.tested else { continue }
                for (k, n) in tested { out[k, default: (0, 0)].0 += n }
                for s in a.slips ?? [] { out[s.sound, default: (0, 0)].1 += 1 }
            }
            return out.filter { $0.value.0 >= Self.minTried }
        }
        func clean(_ v: (Int, Int)) -> Int { Int((100 * Double(max(0, v.0 - v.1)) / Double(v.0)).rounded()) }
        let old = count(Self.days, Self.days * 2)
        rows = count(-1, Self.days).map { k, v in
            Row(sound: k, tried: v.0, missed: v.1, clean: clean(v), before: old[k].map(clean))
        }.sorted { ($0.clean, -$0.tried, $0.sound) < ($1.clean, -$1.tried, $1.sound) }
    }

    // Фразы тренировки — только из загруженных материалов ученика (нет своих — включённые наборы).
    // Впереди фразы со слабыми звуками, недавно сказанные чисто — в конце
    public func pick(_ count: Int, store: Store, lexicon: SoundLexicon, now: Date = Date()) -> [Item] {
        let fits: (Item) -> Bool = { item in
            let n = SoundLexicon.split(item.en).count
            return (2...12).contains(n) && !item.en.contains("___") && !item.en.contains("\n")
        }
        let own = store.items.filter { store.profile.customSets[$0.topic] != nil && fits($0) }
        let pool = own.count >= 4 ? own : own + store.items.filter { store.profile.enabledSets.contains($0.topic) && store.profile.customSets[$0.topic] == nil && fits($0) }
        // Пока профиля нет — самые частые трудности русского акцента
        let focus = weak.isEmpty ? ["TH", "DH", "W", "IH", "AE", "NG"] : Array(weak.prefix(4))
        let doneRecently = Set(store.speech.filter { $0.score >= 95 && now.timeIntervalSince($0.t) < 3 * 86_400 }.map(\.id))
        let scored = pool.shuffled().map { item -> (Item, Double) in
            let s = lexicon.sounds(in: item.en)
            var v = 0.0
            for (i, k) in focus.enumerated() where s.contains(k) { v += 1 / Double(i + 1) }
            if doneRecently.contains(item.id) { v -= 10 }
            return (item, v)
        }
        return Array(scored.sorted { $0.1 > $1.1 }.map(\.0).prefix(count))
    }
}

// Цикл над одной фразой: фраза → слова с худшими звуками отдельно → снова фраза, пока не чисто
public struct SoundLoop: Sendable, Equatable {
    public enum Step: Sendable, Equatable { case phrase, word(SoundSlip), done(clean: Bool) }
    public static let maxRounds = 4, maxWordTries = 4, wordsPerRound = 2

    public private(set) var step: Step = .phrase
    public private(set) var round = 1
    private var queue: [SoundSlip] = []
    private var tries = 0

    public init() {}

    public mutating func phrase(_ r: SoundReport) {
        guard step == .phrase, !r.offPhrase else { return }
        if r.slips.isEmpty && r.missing.isEmpty { step = .done(clean: true); return }
        if round >= Self.maxRounds { step = .done(clean: false); return }
        round += 1
        var seen = Set<String>()
        // Сначала слова, которые не разобрать, потом звуки; неразборчивые служебные — в конце
        let lost = r.missing.map { SoundSlip(word: $0, sound: "", got: "") }
        let small = lost.filter { SoundCheck.weakWords.contains($0.word) }
        let order = lost.filter { !small.contains($0) } + r.slips + small
        queue = Array(order.filter { seen.insert($0.word).inserted }.prefix(Self.wordsPerRound))
        nextWord()
    }

    // Слово отдельно: чисто — идём дальше, не вышло несколько раз — тоже, чтобы не застрять
    public mutating func word(_ r: SoundReport) {
        guard case .word(let slip) = step else { return }
        tries += 1
        let clean = !r.offPhrase && !r.slips.contains { $0.sound == slip.sound } && r.missing.isEmpty
        if clean || tries >= Self.maxWordTries { nextWord() }
    }

    public mutating func skipWord() { if case .word = step { nextWord() } }

    private mutating func nextWord() {
        tries = 0
        step = queue.isEmpty ? .phrase : .word(queue.removeFirst())
    }
}
