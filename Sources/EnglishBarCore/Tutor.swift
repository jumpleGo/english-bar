import Foundation

// Выбор того, что показывать и спрашивать, по памяти и уровню
public struct Tutor {
    public let store: Store
    // Случай для доли цели; в тестах подменяется
    public var roll: () -> Double = { Double.random(in: 0..<1) }

    public init(store: Store) { self.store = store }

    var coach: Coach { Coach(store: store) }

    var level: Level { store.profile.level ?? .b1 }

    var pool: [Item] {
        let sets = store.profile.enabledSets
        let p = store.items.filter { sets.contains($0.topic) }
        return p.isEmpty ? store.items : p
    }

    public func due(now: Date) -> [Item] {
        store.items.filter { item in
            guard let m = store.memory[item.id] else { return false }
            return m.due <= now
        }.sorted { (store.memory[$0.id]!.due) < (store.memory[$1.id]!.due) }
    }

    // Новые элементы: сначала слабые темы и свой уровень, освоенные темы — в конце
    public func fresh() -> [Item] {
        let unseen = pool.filter { store.memory[$0.id] == nil }
        let order: [Level] = [level, level.up, level.down] + Level.allCases
        var out: [Item] = []
        for l in order { out += unseen.filter { $0.level == l && !out.contains($0) } }
        let weak = Set(coach.weakTopics()), strong = coach.strongTopics()
        let rank: (Item) -> Int = { weak.contains($0.topic) ? 0 : (strong.contains($0.topic) ? 2 : 1) }
        return out.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    // Просроченное, но ещё не показанное после наступления срока.
    // Показанная без ответа карточка не должна крутиться по кругу как вечно просроченная.
    func dueUnshown(now: Date) -> [Item] {
        due(now: now).filter { item in
            guard let m = store.memory[item.id], let s = m.shown else { return true }
            return s < m.due
        }
    }

    // Круг по всей базе: давно не показанные (и ни разу не показанные) первыми, среди ближайших — случайно
    func rotation(excluding: Set<String>) -> Item? {
        let cands = pool.filter { !excluding.contains($0.id) }
            .sorted { (store.memory[$0.id]?.shown ?? .distantPast) < (store.memory[$1.id]?.shown ?? .distantPast) }
        return cands.prefix(5).randomElement()
    }

    // Что показать из цели: просроченное, новое, затем ещё не выученное
    func goalCandidate(now: Date, excluding: Set<String>) -> Item? {
        guard let g = coach.activeGoal(now: now) else { return nil }
        let items = coach.goalItems(g).filter { !excluding.contains($0.id) }
        let ready = Set(dueUnshown(now: now).map(\.id))
        if let d = items.filter({ ready.contains($0.id) }).min(by: { store.memory[$0.id]!.due < store.memory[$1.id]!.due }) { return d }
        if let f = items.first(where: { store.memory[$0.id] == nil }) { return f }
        // Не выученное из цели — давно не показанное первым, чтобы не крутить одни и те же
        return items.filter { !(store.memory[$0.id]?.isMastered ?? false) }
            .sorted { (store.memory[$0.id]?.shown ?? .distantPast) < (store.memory[$1.id]?.shown ?? .distantPast) }
            .prefix(3).randomElement()
    }

    // excluding — недавно показанные, чтобы «Дальше» не возвращала ту же фразу
    public func nextForBar(now: Date, excluding: Set<String> = []) -> Item {
        // Цель недели занимает свою долю показов (по умолчанию 60%)
        if let g = coach.activeGoal(now: now), roll() < g.share, let it = goalCandidate(now: now, excluding: excluding) { return it }
        let dueList = dueUnshown(now: now).filter { !excluding.contains($0.id) }
        if let d = dueList.first(where: { pool.contains($0) }) ?? dueList.first { return d }
        if let f = fresh().first(where: { !excluding.contains($0.id) }) { return f }
        // Просроченное кончилось, новых нет — идём по кругу по всей базе, а не по десятку активных
        if let r = rotation(excluding: excluding) { return r }
        return pool.min { (store.memory[$0.id]?.due ?? now) < (store.memory[$1.id]?.due ?? now) } ?? store.items.first ?? Item(id: "empty", kind: .phrase, en: "EnglishBar", ru: "Нет фраз — пополните базу", example: "", topic: "calls", level: .b1)
    }

    // Элемент показан в статус-баре: попадает в «пройденное»
    public func markShown(_ item: Item, now: Date) {
        store.bump("cards", now: now)
        var m = store.memory[item.id] ?? {
            var n = Memory.new(now: now)
            n.due = now.addingTimeInterval(3600)
            return n
        }()
        m.shown = now
        store.memory[item.id] = m
    }

    // skill — вид задания, picked — что выбрал (для разбора ошибок), hard — верно, но с трудом
    public func record(itemId: String, correct: Bool, skill: String = "card", picked: String? = nil,
                       hard: Bool = false, now: Date = Date()) {
        let tier = Tutor.tier(of: skill)
        defer { log(itemId, skill: skill, ok: correct, picked: picked, now: now) }
        // Эхо и повтор после ошибки не двигают память
        if tier == .none { return }
        var m = store.memory[itemId] ?? Memory.new(now: now)
        switch tier {
        case .none:
            return
        case .exposure:
            // Просмотр карточки: верный ответ только отмечает показ
            if correct {
                m.seen += 1
            } else {
                m = SRS.review(m, quality: 1, now: now)
            }
        case .recognition:
            // Узнавание не уводит фразу дальше потолка — нужно выдать её самому.
            // Но верный ответ не укорачивает паузу, уже заработанную вводом
            m = SRS.review(m, quality: correct ? (hard ? 3 : 4) : 1, now: now,
                           maxInterval: correct ? max(Tutor.recognitionCap, m.interval) : nil)
        case .production:
            // Тема уже освоена — верный ответ отодвигает повтор сильнее
            let strong = coach.topic(of: itemId).map { coach.strongTopics().contains($0) } ?? false
            // Новое выдано самостоятельно с первого раза — знание уже есть, сразу длинная пауза
            let firstTry = ["typing", "speaking", "cloze-typed"].contains(skill) && m.reps == 0 && m.lapses == 0 && (m.produced ?? 0) == 0
                && !store.log.contains { $0.id == itemId && !$0.ok }
            m = SRS.review(m, quality: correct ? (hard ? 3 : (strong ? 5 : 4)) : 1, now: now)
            if correct, !hard, firstTry, m.verify != true {
                m.reps = 2
                m.interval = max(m.interval, 6)
                m.due = now.addingTimeInterval(Double(m.interval) * 86_400)
            }
            if correct {
                m.produced = (m.produced ?? 0) + 1
                if m.verify == true {
                    m.interval = max(m.interval, Tutor.provenInterval)
                    m.due = min(Date.distantFuture, now.addingTimeInterval(Double(m.interval) * 86_400))
                    m.verify = nil
                }
            } else {
                m.verify = nil
            }
        }
        store.memory[itemId] = m
    }

    func log(_ id: String, skill: String, ok: Bool, picked: String? = nil, now: Date) {
        store.log.append(Answer(t: now, id: id, skill: skill, ok: ok, picked: picked))
        if skill == "card" {
            store.bump(ok ? "known" : "hard", now: now)
        } else if skill == "retry" {
            store.bump("skill:retry", now: now)
        } else {
            store.bump("answers", now: now)
            if ok { store.bump("correct", now: now) }
            store.bump("skill:" + skill, now: now)
        }
        if store.log.count > Coach.logLimit { store.log.removeFirst(store.log.count - Coach.logLimit) }
    }

    // Активные: встречались и ещё не выучены (или выученные, но подошёл срок проверки)
    public func learned(now: Date = Date()) -> [Item] {
        store.items.filter { item in
            guard let m = store.memory[item.id] else { return false }
            return !m.isMastered || m.due <= now
        }
    }

    public func mastered() -> [Item] {
        store.items.filter { store.memory[$0.id]?.isMastered ?? false }
    }

    // proven — уже подтверждено вводом: сразу в выученные
    public func markKnown(_ itemId: String, proven: Bool = false, now: Date = Date()) {
        let m = store.memory[itemId] ?? Memory.new(now: now)
        if proven {
            var r = m
            r.seen += 1
            r.reps = max(r.reps, 3)
            r.interval = max(r.interval, Tutor.provenInterval)
            r.ease = max(r.ease, 2.5)
            r.verify = nil
            r.due = now.addingTimeInterval(Double(r.interval) * 86_400)
            store.memory[itemId] = r
        } else {
            store.memory[itemId] = SRS.markKnown(m, now: now)
        }
        log(itemId, skill: "card", ok: true, now: now)
        adapt(known: true)
    }

    // «Сложно»: фраза скоро вернётся, а частые «сложно» понижают уровень
    public func markHard(_ itemId: String, now: Date = Date()) {
        let m = store.memory[itemId] ?? Memory.new(now: now)
        store.memory[itemId] = SRS.review(m, quality: 1, now: now)
        log(itemId, skill: "card", ok: false, now: now)
        adapt(known: false)
    }

    // Подстройка по последним 10 оценкам: 3+ «сложно» — уровень ниже, 7+ «знаю» — выше
    func adapt(known: Bool) {
        var f = store.profile.feedback + [known]
        if f.count > 10 { f.removeFirst(f.count - 10) }
        let level = store.profile.level ?? .b1
        if f.filter({ !$0 }).count >= 3, level != .a2 {
            store.profile.level = level.down
            f = []
        } else if f.filter({ $0 }).count >= 7, level != .c1 {
            store.profile.level = level.up
            f = []
        }
        store.profile.feedback = f
    }

    // Слабые места: больше всего ошибок
    public func weakest(limit: Int) -> [Item] {
        learned().filter { (store.memory[$0.id]?.lapses ?? 0) > 0 }
            .sorted { store.memory[$0.id]!.lapses > store.memory[$1.id]!.lapses }
            .prefix(limit).map { $0 }
    }
}

// Насколько ответ доказывает знание: от простого показа до самостоятельной выдачи
public enum AnswerTier: Sendable, Equatable {
    case none, exposure, recognition, production
}

extension Tutor {
    // Потолок паузы после ответов на узнавание, дней
    public static let recognitionCap = 6
    // Пауза для фразы, подтверждённой вводом, дней
    public static let provenInterval = 21

    public static func tier(of skill: String) -> AnswerTier {
        switch skill {
        case "echo", "retry": return .none
        case "card": return .exposure
        case "typing", "speaking", "story", "grammar", "cloze-typed": return .production
        default: return .recognition
        }
    }
}
