import Foundation

public struct Profile: Codable, Sendable {
    public var level: Level?
    public var enabledSets: Set<String> = Set(Content.topicTitles.keys)
    public var rotationMinutes: Int = 10
    public var silenceUntil: Date?
    public var showTranslationInBar: Bool = true
    public var voice: String = "af_heart"
    public var customSets: [String: String] = [:]
    public var sources: [VideoSource] = []
    // Последние оценки «знаю» (true) / «сложно» (false) — для подстройки уровня
    public var feedback: [Bool] = []

    public init() {}

    enum CodingKeys: String, CodingKey { case level, enabledSets, rotationMinutes, silenceUntil, showTranslationInBar, voice, customSets, sources, feedback }

    // Отсутствующие ключи берут значения по умолчанию, чтобы обновления не стирали прогресс
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        level = try c.decodeIfPresent(Level.self, forKey: .level)
        enabledSets = try c.decodeIfPresent(Set<String>.self, forKey: .enabledSets) ?? Set(Content.topicTitles.keys)
        rotationMinutes = try c.decodeIfPresent(Int.self, forKey: .rotationMinutes) ?? 10
        silenceUntil = try c.decodeIfPresent(Date.self, forKey: .silenceUntil)
        showTranslationInBar = try c.decodeIfPresent(Bool.self, forKey: .showTranslationInBar) ?? true
        voice = try c.decodeIfPresent(String.self, forKey: .voice) ?? "af_heart"
        customSets = try c.decodeIfPresent([String: String].self, forKey: .customSets) ?? [:]
        sources = try c.decodeIfPresent([VideoSource].self, forKey: .sources) ?? []
        feedback = try c.decodeIfPresent([Bool].self, forKey: .feedback) ?? []
    }
}

// Закреплённый канал, плейлист или видео
public struct VideoSource: Codable, Hashable, Sendable {
    public var url: String
    public var title: String
    public var videos: [YouTube.Video]
    public var enabled: Bool = true
    public var updated: Date = Date()

    public init(url: String, title: String, videos: [YouTube.Video]) {
        self.url = url; self.title = title; self.videos = videos
    }
}

private struct Snapshot: Codable {
    var items: [Item]
    var memory: [String: Memory]
    var profile: Profile
    var rules: [GrammarRule] = []
    var drills: [Drill] = []
    var log: [Answer] = []
    var goal: Goal?
    var plan: CoachPlan?

    init(items: [Item], memory: [String: Memory], profile: Profile, rules: [GrammarRule], drills: [Drill], log: [Answer], goal: Goal?, plan: CoachPlan?) {
        self.items = items; self.memory = memory; self.profile = profile; self.rules = rules; self.drills = drills
        self.log = log; self.goal = goal; self.plan = plan
    }

    // Старые файлы без правил тоже читаются
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decode([Item].self, forKey: .items)
        memory = try c.decode([String: Memory].self, forKey: .memory)
        profile = try c.decode(Profile.self, forKey: .profile)
        rules = try c.decodeIfPresent([GrammarRule].self, forKey: .rules) ?? []
        drills = try c.decodeIfPresent([Drill].self, forKey: .drills) ?? []
        log = try c.decodeIfPresent([Answer].self, forKey: .log) ?? []
        goal = try c.decodeIfPresent(Goal.self, forKey: .goal)
        plan = try c.decodeIfPresent(CoachPlan.self, forKey: .plan)
    }
}

public final class Store: @unchecked Sendable {
    public let url: URL
    public var items: [Item]
    public var memory: [String: Memory]
    public var profile: Profile
    public var rules: [GrammarRule] = []
    public var drills: [Drill] = []
    // Журнал ответов, цель и разбор тренера
    public var log: [Answer] = []
    public var goal: Goal?
    public var plan: CoachPlan?

    public static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("EnglishBar/store.json")
    }

    // starter — стартовая база языка (по умолчанию английская)
    private let starter: [Item]

    public init(url: URL = Store.defaultURL, starter: [Item]? = nil) {
        self.url = url
        self.starter = starter ?? Content.starter()
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: url) {
            if let snap = try? JSONDecoder().decode(Snapshot.self, from: data) {
                items = snap.items; memory = snap.memory; profile = snap.profile; rules = snap.rules; drills = snap.drills
                log = snap.log; goal = snap.goal; plan = snap.plan
                mergeStarter()
                return
            }
            // Битый файл — сохраняем копию и начинаем заново
            let bak = URL(fileURLWithPath: url.path + ".bak")
            try? fm.removeItem(at: bak)
            try? fm.moveItem(at: url, to: bak)
        }
        items = self.starter; memory = [:]; profile = Profile()
    }

    // Новые элементы стартового набора после обновления приложения
    private func mergeStarter() {
        let known = Set(items.map(\.id))
        items += starter.filter { !known.contains($0.id) }
    }

    public func add(_ new: [Item]) {
        let known = Set(items.map { $0.en.lowercased() })
        items += new.filter { !known.contains($0.en.lowercased()) }
    }

    // Все темы: встроенные и свои наборы
    public var topics: [String: String] { Content.topicTitles.merging(profile.customSets) { a, _ in a } }

    // Свой набор: отдельная тема, сразу включена в показ
    @discardableResult
    public func addSet(title: String, items new: [Item]) -> String {
        let key = profile.customSets.first { $0.value == title }?.key ?? "mine:\(UUID().uuidString.prefix(8))"
        profile.customSets[key] = title
        profile.enabledSets.insert(key)
        let known = Set(items.map { $0.en.lowercased() })
        for var it in new {
            it.topic = key
            if known.contains(it.en.lowercased()) {
                // Уже есть в базе — переносим в свой набор, прогресс сохраняется
                if let i = items.firstIndex(where: { $0.en.lowercased() == it.en.lowercased() }) { items[i].topic = key }
            } else {
                items.append(it)
            }
        }
        return key
    }

    // Правила и упражнения: без дублей, у правил обновляем текст
    public func addGrammar(rules newRules: [GrammarRule], drills newDrills: [Drill]) {
        for r in newRules {
            if let i = rules.firstIndex(where: { $0.id == r.id }) { rules[i] = r } else { rules.append(r) }
        }
        for d in newDrills {
            if let i = drills.firstIndex(where: { $0.id == d.id }) {
                // Дополняем перевод и разбор, если у нас их ещё нет
                if drills[i].ru == nil, d.ru != nil { drills[i].ru = d.ru; drills[i].how = d.how }
            } else {
                drills.append(d)
            }
        }
    }

    public func removeRule(_ id: String) {
        rules.removeAll { $0.id == id }
        drills.removeAll { $0.ruleId == id }
    }

    public func removeSet(_ key: String) {
        profile.customSets.removeValue(forKey: key)
        profile.enabledSets.remove(key)
        items.removeAll { $0.topic == key }
    }

    // MARK: синхронизация мак ↔ iPhone

    public func exportData() -> Data? {
        try? JSONEncoder().encode(Snapshot(items: items, memory: memory, profile: profile, rules: rules, drills: drills, log: log, goal: goal, plan: plan))
    }

    // Объединение: элементы и наборы — союз, прогресс — у того, кто повторял больше
    public func merge(_ data: Data) {
        guard let remote = try? JSONDecoder().decode(Snapshot.self, from: data) else { return }
        let known = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for it in remote.items where known[it.id] == nil { items.append(it) }
        for it in remote.items where it.lit != nil {
            if let i = items.firstIndex(where: { $0.id == it.id }), items[i].lit == nil { items[i].lit = it.lit }
        }
        for (id, rm) in remote.memory {
            if let lm = memory[id] {
                if rm.seen > lm.seen || (rm.seen == lm.seen && rm.due > lm.due) { memory[id] = rm }
            } else {
                memory[id] = rm
            }
        }
        for (k, t) in remote.profile.customSets where profile.customSets[k] == nil {
            profile.customSets[k] = t
            profile.enabledSets.insert(k)
        }
        if profile.level == nil { profile.level = remote.profile.level }
        addGrammar(rules: remote.rules, drills: remote.drills)
        // Журнал — союз без дублей, цель и разбор — более свежие
        var seenLog = Set(log.map { "\($0.t.timeIntervalSince1970)|\($0.id)" })
        log += remote.log.filter { seenLog.insert("\($0.t.timeIntervalSince1970)|\($0.id)").inserted }
        log.sort { $0.t < $1.t }
        if log.count > Coach.logLimit { log.removeFirst(log.count - Coach.logLimit) }
        if let g = remote.goal, g.updated > (goal?.updated ?? .distantPast) { goal = g }
        if let p = remote.plan, p.date > (plan?.date ?? .distantPast) { plan = p }
        // Каналы и видео: союз по ссылке, у совпадающих — более свежий список роликов
        for src in remote.profile.sources {
            if let i = profile.sources.firstIndex(where: { $0.url == src.url }) {
                if src.updated >= profile.sources[i].updated { profile.sources[i] = src }
            } else {
                profile.sources.append(src)
            }
        }
    }

    public func item(_ id: String) -> Item? { items.first { $0.id == id } }

    public func save() {
        let snap = Snapshot(items: items, memory: memory, profile: profile, rules: rules, drills: drills, log: log, goal: goal, plan: plan)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(snap) { try? data.write(to: url, options: .atomic) }
    }
}
