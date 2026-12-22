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
    // Набор из ролика → id видео YouTube (чтобы скачать ролик на телефон)
    public var setVideos: [String: String] = [:]
    // Последние оценки «знаю» (true) / «сложно» (false) — для подстройки уровня
    public var feedback: [Bool] = []

    public init() {}

    enum CodingKeys: String, CodingKey { case level, enabledSets, rotationMinutes, silenceUntil, showTranslationInBar, voice, customSets, sources, setVideos, feedback }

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
        setVideos = try c.decodeIfPresent([String: String].self, forKey: .setVideos) ?? [:]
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
    // goal — старый формат (одна цель), goals — до трёх активных и история
    var goal: Goal?
    var goals: [Goal] = []
    var plan: CoachPlan?
    var stats: [String: [String: Int]] = [:]
    var speech: [SpeechAttempt] = []

    init(items: [Item], memory: [String: Memory], profile: Profile, rules: [GrammarRule], drills: [Drill], log: [Answer], goals: [Goal], plan: CoachPlan?, stats: [String: [String: Int]], speech: [SpeechAttempt]) {
        self.items = items; self.memory = memory; self.profile = profile; self.rules = rules; self.drills = drills
        self.log = log; self.goals = goals; self.plan = plan; self.stats = stats; self.speech = speech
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
        goals = try c.decodeIfPresent([Goal].self, forKey: .goals) ?? goal.map { [$0] } ?? []
        goal = nil
        plan = try c.decodeIfPresent(CoachPlan.self, forKey: .plan)
        stats = try c.decodeIfPresent([String: [String: Int]].self, forKey: .stats) ?? [:]
        speech = try c.decodeIfPresent([SpeechAttempt].self, forKey: .speech) ?? []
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
    // Все цели: активные (до трёх) и прошлые — прошлые не удаляются
    public var goals: [Goal] = []
    public static let maxGoals = 3

    public var activeGoals: [Goal] { goals.filter { $0.active && $0.end > Date() } }

    // Совместимость: первая активная цель; присвоение заменяет активные
    public var goal: Goal? {
        get { activeGoals.first }
        set { if let g = newValue { addGoal(g, replace: true) } else { endGoals() } }
    }

    public func addGoal(_ g: Goal, replace: Bool) {
        if replace { endGoals() }
        goals.append(g)
        // Больше трёх активных — старейшая уходит в историю
        while activeGoals.count > Store.maxGoals, let old = activeGoals.first { endGoal(old.id) }
    }

    public func endGoal(_ id: String) {
        for i in goals.indices where goals[i].id == id && goals[i].active {
            goals[i].active = false
            goals[i].updated = Date()
        }
    }

    public func endGoals() { for g in activeGoals { endGoal(g.id) } }
    public var plan: CoachPlan?
    // Статистика по дням навсегда: ключ «устройство|день» → счётчики (ответы, карточки, видео…)
    public var stats: [String: [String: Int]] = [:]
    // Журнал попыток произношения (телефон и Полиглот)
    public var speech: [SpeechAttempt] = []
    // Чьи счётчики пишем: мак и телефон считают отдельно, при синхронизации не задваиваются
    nonisolated(unsafe) public static var device = "mac"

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
                log = snap.log; goals = snap.goals; plan = snap.plan; stats = snap.stats; speech = snap.speech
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
    public func addSet(title: String, items new: [Item], video: String? = nil) -> String {
        let key = profile.customSets.first { $0.value == title }?.key ?? "mine:\(UUID().uuidString.prefix(8))"
        profile.customSets[key] = title
        if let video { profile.setVideos[key] = video }
        profile.enabledSets.insert(key)
        let known = Set(items.map { $0.en.lowercased() })
        for var it in new {
            it.topic = key
            it.materialId = key
            if known.contains(it.en.lowercased()) {
                // Уже есть в базе — переносим в свой набор, прогресс сохраняется
                if let i = items.firstIndex(where: { $0.en.lowercased() == it.en.lowercased() }) {
                    items[i].topic = key
                    if items[i].materialId == nil { items[i].materialId = key }
                }
            } else {
                items.append(it)
            }
        }
        return key
    }

    // Ролик набора: сохранённый id или, для старых наборов «Видео: …», поиск по названию в закреплённых каналах
    public func videoID(forSet key: String) -> String? {
        if let id = profile.setVideos[key] { return id }
        guard let title = profile.customSets[key], title.hasPrefix("Видео: ") else { return nil }
        let name = String(title.dropFirst("Видео: ".count))
        return profile.sources.flatMap(\.videos).first { String($0.title.prefix(40)) == name }?.id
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
        profile.setVideos.removeValue(forKey: key)
        profile.enabledSets.remove(key)
        items.removeAll { $0.topic == key }
    }

    // MARK: синхронизация мак ↔ iPhone

    public func exportData() -> Data? {
        try? JSONEncoder().encode(Snapshot(items: items, memory: memory, profile: profile, rules: rules, drills: drills, log: log, goals: goals, plan: plan, stats: stats, speech: speech))
    }

    // Объединение: элементы и наборы — союз, прогресс — у того, кто повторял больше
    public func merge(_ data: Data) {
        guard let remote = try? JSONDecoder().decode(Snapshot.self, from: data) else { return }
        mergeVolatile(remote)
        let known = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for it in remote.items where known[it.id] == nil { items.append(it) }
        for it in remote.items where it.lit != nil || it.exRu != nil || it.traps != nil || it.materialId != nil {
            guard let i = items.firstIndex(where: { $0.id == it.id }) else { continue }
            if items[i].lit == nil { items[i].lit = it.lit }
            if items[i].exRu == nil { items[i].exRu = it.exRu }
            if items[i].materialId == nil { items[i].materialId = it.materialId }
            // Ловушки берём, если своих нет или у удалённых версия новее
            if it.traps != nil, items[i].traps == nil || (it.trapsV ?? 0) > (items[i].trapsV ?? 0) {
                items[i].traps = it.traps; items[i].trapsRu = it.trapsRu; items[i].trapsV = it.trapsV
            }
        }
        for (k, t) in remote.profile.customSets where profile.customSets[k] == nil {
            profile.customSets[k] = t
            profile.enabledSets.insert(k)
        }
        for (k, v) in remote.profile.setVideos where profile.setVideos[k] == nil { profile.setVideos[k] = v }
        if profile.level == nil { profile.level = remote.profile.level }
        addGrammar(rules: remote.rules, drills: remote.drills)
        // Каналы и видео: союз по ссылке, у совпадающих — более свежий список роликов
        for src in remote.profile.sources {
            if let i = profile.sources.firstIndex(where: { $0.url == src.url }) {
                if src.updated >= profile.sources[i].updated { profile.sources[i] = src }
            } else {
                profile.sources.append(src)
            }
        }
    }

    // Прогресс, журнал, цель, разбор и статистика: объединяем, ничего не теряя
    private func mergeVolatile(_ remote: Snapshot) {
        for (id, rm) in remote.memory {
            if let lm = memory[id] {
                if rm.seen > lm.seen || (rm.seen == lm.seen && rm.due > lm.due) { memory[id] = rm }
            } else {
                memory[id] = rm
            }
        }
        var seenLog = Set(log.map { "\($0.t.timeIntervalSince1970)|\($0.id)" })
        log += remote.log.filter { seenLog.insert("\($0.t.timeIntervalSince1970)|\($0.id)").inserted }
        log.sort { $0.t < $1.t }
        if log.count > Coach.logLimit { log.removeFirst(log.count - Coach.logLimit) }
        for g in remote.goals {
            if let i = goals.firstIndex(where: { $0.id == g.id }) {
                if g.updated > goals[i].updated { goals[i] = g }
            } else {
                goals.append(g)
            }
        }
        var seenSpeech = Set(speech.map { "\($0.t.timeIntervalSince1970)|\($0.id)" })
        speech += remote.speech.filter { seenSpeech.insert("\($0.t.timeIntervalSince1970)|\($0.id)").inserted }
        speech.sort { $0.t < $1.t }
        if speech.count > Pronunciation.logLimit { speech.removeFirst(speech.count - Pronunciation.logLimit) }
        if let p = remote.plan, p.date > (plan?.date ?? .distantPast) { plan = p }
        for (k, counters) in remote.stats {
            for (name, v) in counters where v > (stats[k]?[name] ?? 0) { stats[k, default: [:]][name] = v }
        }
    }

    public static func dayKey(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public func bump(_ name: String, by n: Int = 1, now: Date = Date()) {
        stats["\(Store.device)|\(Store.dayKey(now))", default: [:]][name, default: 0] += n
    }

    // Сумма по всем устройствам за день
    public func day(_ d: Date) -> [String: Int] {
        let key = Store.dayKey(d)
        var out: [String: Int] = [:]
        for (k, c) in stats where k.hasSuffix("|" + key) { for (n, v) in c { out[n, default: 0] += v } }
        return out
    }

    public func item(_ id: String) -> Item? { items.first { $0.id == id } }

    public func save() {
        // Файл мог изменить кто-то ещё (виджет, остров, синхронизация) — сначала подмешиваем его
        if let data = try? Data(contentsOf: url), let disk = try? JSONDecoder().decode(Snapshot.self, from: data) { mergeVolatile(disk) }
        let snap = Snapshot(items: items, memory: memory, profile: profile, rules: rules, drills: drills, log: log, goals: goals, plan: plan, stats: stats, speech: speech)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(snap) { try? data.write(to: url, options: .atomic) }
    }
}
