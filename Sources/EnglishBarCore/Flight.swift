import Foundation

// Режим «Полёт»: длинная сессия без интернета только по своим материалам.
// Сессия идёт кругами по 10 вопросов. Элемент не повторяется, пока не пройдена вся база (проход).
// Вид вопроса не повторяется подряд и не совпадает с прошлым видом для того же элемента.
// Задания, которым нужен интернет (Claude), сюда не входят.
public struct FlightSession: Sendable {
    public static let roundSize = 10
    // Упражнений на правила в круге
    public static let drillsPerRound = 2

    public let started: Date
    // Показанные в текущем проходе: элементы и упражнения
    public private(set) var shown: Set<String> = []
    public private(set) var lap = 1
    public private(set) var round = 0
    private var lastKind: String?

    public init(started: Date = Date()) { self.started = started }

    // Пул: свои наборы (без встроенных); если своего меньше 4 — добавляем включённые наборы
    public static func pool(_ store: Store) -> [Item] {
        let own = store.items.filter { store.profile.customSets[$0.topic] != nil && !$0.en.isEmpty && !$0.ru.isEmpty }
        if own.count >= 4 { return own }
        let enabled = store.items.filter { store.profile.enabledSets.contains($0.topic) && !$0.en.isEmpty && !$0.ru.isEmpty }
        var seen = Set<String>()
        return (own + enabled).filter { seen.insert($0.id).inserted }
    }

    // Следующий круг. hasAudio — есть ли звук для фразы без сети; voice — можно ли говорить в микрофон
    public mutating func nextRound(store: Store, now: Date = Date(), voice: Bool,
                                   hasAudio: (String) -> Bool) -> [Question] {
        let builder = QuizBuilder(store: store)
        let pool = Self.pool(store)
        let drills = store.drills.filter { $0.options.count >= 3 }
        // Упражнения на правила — только если хватает разных, иначе один и тот же круг за кругом
        let drillCount = drills.count >= 4 ? Self.drillsPerRound : 0
        let items = take(Self.roundSize - drillCount, from: order(pool, store: store, now: now))
        let pickedDrills = takeDrills(drillCount, from: drills)
        round += 1

        var lastSkill: [String: String] = [:]
        for a in store.log.reversed() where lastSkill[a.id] == nil { lastSkill[a.id] = a.skill }

        var out: [Question] = []
        for (i, item) in items.enumerated() {
            guard let q = question(for: item, position: i, builder: builder, voice: voice, hasAudio: hasAudio,
                                   previous: lastSkill[item.id]) else { continue }
            out.append(q)
            lastKind = q.skill
        }
        // Правила — в середину и в конец круга, чтобы не шли подряд
        for (n, d) in pickedDrills.enumerated() {
            let at = n == 0 ? min(out.count, out.count / 2) : out.count
            out.insert(builder.grammarQuestion(d), at: at)
        }
        return out
    }

    // Порядок внутри прохода: просроченное, затем с ошибками, затем новое, затем остальное; внутри групп — случайно
    func order(_ pool: [Item], store: Store, now: Date) -> [Item] {
        var due: [Item] = [], weak: [Item] = [], fresh: [Item] = [], rest: [Item] = []
        for item in pool {
            guard let m = store.memory[item.id] else { fresh.append(item); continue }
            if m.due <= now { due.append(item) } else if m.lapses > 0 && !m.isMastered { weak.append(item) } else { rest.append(item) }
        }
        return due.shuffled() + weak.shuffled() + fresh.shuffled() + rest.shuffled()
    }

    // Берём ещё не показанные; база кончилась — новый проход, только что взятые в этом круге не повторяем
    private mutating func take(_ count: Int, from ordered: [Item]) -> [Item] {
        guard count > 0, !ordered.isEmpty else { return [] }
        var out: [Item] = []
        var inRound = Set<String>()
        for item in ordered where !shown.contains(item.id) && out.count < count {
            out.append(item); inRound.insert(item.id)
        }
        if out.count < count {
            lap += 1
            let ids = Set(ordered.map(\.id))
            shown = shown.filter { !ids.contains($0) }
            for item in ordered where !inRound.contains(item.id) && out.count < count {
                out.append(item); inRound.insert(item.id)
            }
        }
        shown.formUnion(inRound)
        return out
    }

    private mutating func takeDrills(_ count: Int, from drills: [Drill]) -> [Drill] {
        guard count > 0 else { return [] }
        var fresh = drills.filter { !shown.contains($0.id) }.shuffled()
        if fresh.count < count {
            for d in drills { shown.remove(d.id) }
            fresh = drills.shuffled()
        }
        let out = Array(fresh.prefix(count))
        shown.formUnion(out.map(\.id))
        return out
    }

    // Виды по ступени: сначала узнать, потом вспомнить, потом сказать или написать самому
    static func kinds(for stage: Stage) -> [String] {
        switch stage {
        case .recognize: ["meaning", "listening", "reverse", "cloze", "build", "echo"]
        case .recall: ["reverse", "build", "cloze", "listening", "typing", "echo"]
        case .produce: ["typing", "speaking", "cloze-typed", "build", "echo", "reverse"]
        }
    }

    private func question(for item: Item, position: Int, builder: QuizBuilder, voice: Bool,
                          hasAudio: (String) -> Bool, previous: String?) -> Question? {
        let list = Self.kinds(for: builder.stage(of: item.id))
        // Сдвиг по номеру — соседние элементы одной ступени получают разные виды
        let shift = (position + round) % list.count
        let rotated = Array(list[shift...] + list[..<shift])
        let fallback = [rotated, ["meaning", "reverse"]].flatMap { $0 }
        for skill in fallback where skill != lastKind && skill != previous {
            if let q = make(skill, item: item, builder: builder, voice: voice, hasAudio: hasAudio) { return q }
        }
        // Всё совпало с прошлым видом — лучше повтор вида, чем пустое место
        return make("meaning", item: item, builder: builder, voice: voice, hasAudio: hasAudio)
            ?? builder.question(.reverse, for: item)
    }

    private func make(_ skill: String, item: Item, builder: QuizBuilder, voice: Bool,
                      hasAudio: (String) -> Bool) -> Question? {
        let words = item.en.split(separator: " ").count
        switch skill {
        case "listening": return hasAudio(item.en) ? builder.question(.listening, for: item) : nil
        case "echo": return voice && hasAudio(item.en) ? builder.question(.echo, for: item) : nil
        case "speaking": return voice && item.kind != .word ? builder.question(.speaking, for: item) : nil
        case "build": return words >= 3 ? builder.question(.build, for: item) : nil
        case "cloze": return builder.clozeQuestion(for: item)
        case "cloze-typed": return builder.clozeQuestion(for: item, typed: true)
        case "meaning", "reverse":
            let q = builder.question(skill == "meaning" ? .meaning : .reverse, for: item)
            return q.options.count >= 3 ? q : nil
        case "typing": return builder.question(.typing, for: item)
        default: return nil
        }
    }
}

// Готовность к полёту: что будет работать без интернета
public struct FlightReadiness: Sendable, Equatable {
    public var items: Int
    public var drills: Int
    public var audioReady: Int
    public var audioTotal: Int
    public var speechReady: Bool

    public static let minItems = 4

    // Можно лететь: хватает материалов. Звук и речь — желательно, но не обязательно
    public var canFly: Bool { items >= Self.minItems }
    public var audioComplete: Bool { audioReady >= audioTotal }

    public static func check(store: Store, speechReady: Bool, hasAudio: (String) -> Bool) -> FlightReadiness {
        let pool = FlightSession.pool(store)
        let texts = Set(pool.map(\.en))
        return FlightReadiness(items: pool.count, drills: store.drills.count,
                               audioReady: texts.filter(hasAudio).count, audioTotal: texts.count,
                               speechReady: speechReady)
    }
}

// Итог полёта: по журналу ответов с начала сессии
public struct FlightSummary: Sendable, Equatable {
    public var answers: Int
    public var correct: Int
    public var items: Int
    // Сам вспомнил: верные ответы вводом и голосом
    public var produced: Int
    // С ошибками — повторить после посадки
    public var mistakes: [String]

    public static func from(store: Store, since: Date) -> FlightSummary {
        let log = store.log.filter { $0.t >= since && Tutor.tier(of: $0.skill) != .none && $0.skill != "card" }
        let wrong = log.filter { !$0.ok }.map(\.id)
        var seen = Set<String>()
        return FlightSummary(answers: log.count, correct: log.filter(\.ok).count,
                             items: Set(log.map(\.id)).count,
                             produced: log.filter { $0.ok && Tutor.tier(of: $0.skill) == .production }.count,
                             mistakes: wrong.filter { seen.insert($0).inserted })
    }
}
