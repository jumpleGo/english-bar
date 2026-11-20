import Foundation

// Выбор того, что показывать и спрашивать, по памяти и уровню
public struct Tutor {
    public let store: Store

    public init(store: Store) { self.store = store }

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

    // Новые элементы: сначала свой уровень, потом соседние
    public func fresh() -> [Item] {
        let unseen = pool.filter { store.memory[$0.id] == nil }
        let order: [Level] = [level, level.up, level.down] + Level.allCases
        var out: [Item] = []
        for l in order { out += unseen.filter { $0.level == l && !out.contains($0) } }
        return out
    }

    // excluding — недавно показанные, чтобы «Дальше» не возвращала ту же фразу
    public func nextForBar(now: Date, excluding: Set<String> = []) -> Item {
        let dueList = due(now: now).filter { !excluding.contains($0.id) }
        if let d = dueList.first(where: { pool.contains($0) }) ?? dueList.first { return d }
        if let f = fresh().first(where: { !excluding.contains($0.id) }) { return f }
        // Всё выучено и не просрочено — ближайшее по сроку среди активных
        let active = pool.filter { !(store.memory[$0.id]?.isMastered ?? false) && !excluding.contains($0.id) }
        if let a = active.min(by: { (store.memory[$0.id]?.due ?? now) < (store.memory[$1.id]?.due ?? now) }) { return a }
        return pool.min { (store.memory[$0.id]?.due ?? now) < (store.memory[$1.id]?.due ?? now) } ?? store.items.first ?? Item(id: "empty", kind: .phrase, en: "EnglishBar", ru: "Нет фраз — пополните базу", example: "", topic: "calls", level: .b1)
    }

    // Элемент показан в статус-баре: попадает в «пройденное»
    public func markShown(_ item: Item, now: Date) {
        if store.memory[item.id] == nil {
            var m = Memory.new(now: now)
            m.due = now.addingTimeInterval(3600)
            store.memory[item.id] = m
        }
    }

    public func record(itemId: String, correct: Bool, now: Date = Date()) {
        let m = store.memory[itemId] ?? Memory.new(now: now)
        store.memory[itemId] = SRS.review(m, quality: correct ? 4 : 1, now: now)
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

    public func markKnown(_ itemId: String, now: Date = Date()) {
        store.memory[itemId] = SRS.markKnown(store.memory[itemId] ?? Memory.new(now: now), now: now)
        adapt(known: true)
    }

    // «Сложно»: фраза скоро вернётся, а частые «сложно» понижают уровень
    public func markHard(_ itemId: String, now: Date = Date()) {
        let m = store.memory[itemId] ?? Memory.new(now: now)
        store.memory[itemId] = SRS.review(m, quality: 1, now: now)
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
