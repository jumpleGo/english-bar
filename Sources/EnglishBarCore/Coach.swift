import Foundation

// Один ответ ученика: из него тренер понимает слабые темы и навыки
public struct Answer: Codable, Hashable, Sendable {
    public var t: Date
    public var id: String
    // Навык: listening/meaning/reverse/build/speaking/grammar или card (карточка «знаю/сложно»)
    public var skill: String
    public var ok: Bool
    public var picked: String?

    public init(t: Date, id: String, skill: String, ok: Bool, picked: String? = nil) {
        self.t = t; self.id = id; self.skill = skill; self.ok = ok; self.picked = picked
    }
}

// Цель, которую ученик ставит сам: тема с занятия, набор слов или правило
public struct Goal: Codable, Equatable, Sendable {
    public var title: String
    public var topics: [String]
    public var rules: [String]
    public var start: Date
    public var end: Date
    // Доля цели в карточках и тестах
    public var share: Double
    public var active: Bool
    public var updated: Date

    public var id: String { "\(title)|\(Int(start.timeIntervalSince1970))" }

    public init(title: String, topics: [String], rules: [String], days: Int = 7, share: Double = 0.6, now: Date = Date()) {
        self.title = title; self.topics = topics; self.rules = rules
        start = now; end = now.addingTimeInterval(Double(days) * 86_400)
        self.share = share; active = true; updated = now
    }
}

// Ежедневный разбор от Claude
public struct CoachPlan: Codable, Equatable, Sendable {
    public var date: Date
    public var summary: String
    public var focus: [String]
    // Отдельный разбор произношения
    public var speaking: String?
    // Разбор английского из переписки с Claude Code
    public var writing: String?

    public init(date: Date, summary: String, focus: [String], speaking: String? = nil, writing: String? = nil) {
        self.date = date; self.summary = summary; self.focus = focus; self.speaking = speaking; self.writing = writing
    }
}

public struct Stat: Sendable {
    public var ok = 0
    public var total = 0
    public var accuracy: Double { total == 0 ? 1 : Double(ok) / Double(total) }
}

// Тренер: анализ журнала и решения, что качать, а что пропускать
public struct Coach {
    public let store: Store
    public init(store: Store) { self.store = store }

    public static let logLimit = 20000
    static let window = 400

    // Тема ответа: тема фразы или правило упражнения
    public func topic(of id: String) -> String? {
        if let d = store.drills.first(where: { $0.id == id }) { return "rule:" + d.ruleId }
        return store.item(id)?.topic
    }

    var recent: ArraySlice<Answer> { store.log.suffix(Coach.window) }

    // Точность по темам — по последним 20 ответам в каждой
    public func topicStats() -> [String: Stat] {
        var byTopic: [String: [Bool]] = [:]
        let topics = Dictionary(store.items.map { ($0.id, $0.topic) }, uniquingKeysWith: { a, _ in a })
        let rules = Dictionary(store.drills.map { ($0.id, "rule:" + $0.ruleId) }, uniquingKeysWith: { a, _ in a })
        for a in recent {
            // Просмотр карточки, эхо и повтор после ошибки не говорят о знании темы
            let tier = Tutor.tier(of: a.skill)
            guard tier != .none, tier != .exposure else { continue }
            guard let t = topics[a.id] ?? rules[a.id] else { continue }
            byTopic[t, default: []].append(a.ok)
        }
        return byTopic.mapValues { list in
            let l = list.suffix(20)
            return Stat(ok: l.filter { $0 }.count, total: l.count)
        }
    }

    public func skillStats() -> [String: Stat] {
        var out: [String: Stat] = [:]
        for a in recent where a.skill != "card" && a.skill != "retry" {
            out[a.skill, default: Stat()].total += 1
            if a.ok { out[a.skill, default: Stat()].ok += 1 }
        }
        return out
    }

    // Уверенно знает тему: её можно почти пропускать
    public func strongTopics() -> Set<String> {
        Set(topicStats().filter { $0.value.total >= 10 && $0.value.accuracy >= 0.9 }.keys)
    }

    public func weakTopics() -> [String] {
        topicStats().filter { $0.value.total >= 4 && $0.value.accuracy < 0.7 }
            .sorted { $0.value.accuracy < $1.value.accuracy }.map(\.key)
    }

    public func weakSkills() -> [QuestionKind] {
        skillStats().filter { $0.value.total >= 5 && $0.value.accuracy < 0.7 }
            .sorted { $0.value.accuracy < $1.value.accuracy }
            .compactMap { QuestionKind(rawValue: $0.key) }
    }

    // MARK: цель

    public func activeGoals(now: Date = Date()) -> [Goal] {
        store.goals.filter { $0.active && now < $0.end }
    }

    // Все активные цели одной общей целью: темы и правила вместе, общая доля 60%
    public func activeGoal(now: Date = Date()) -> Goal? {
        let list = activeGoals(now: now)
        guard let first = list.first else { return nil }
        if list.count == 1 { return first }
        var g = first
        g.title = list.map(\.title).joined(separator: " + ")
        g.topics = Array(Set(list.flatMap(\.topics)))
        g.rules = Array(Set(list.flatMap(\.rules)))
        g.share = list.map(\.share).max() ?? 0.6
        g.start = list.map(\.start).min() ?? first.start
        g.end = list.map(\.end).max() ?? first.end
        return g
    }

    // Похожи ли цели: общие темы/правила или общие слова в названии
    public func related(_ a: Goal, _ b: Goal) -> Bool {
        if !Set(a.topics).isDisjoint(with: b.topics) || !Set(a.rules).isDisjoint(with: b.rules) { return true }
        let words: (String) -> Set<String> = { Set($0.lowercased().split { !$0.isLetter }.map(String.init).filter { $0.count > 3 }) }
        return !words(a.title).isDisjoint(with: words(b.title))
    }

    public func inGoal(_ item: Item, _ g: Goal) -> Bool { g.topics.contains(item.topic) }

    public func goalItems(_ g: Goal) -> [Item] { store.items.filter { g.topics.contains($0.topic) } }
    public func goalDrills(_ g: Goal) -> [Drill] { store.drills.filter { g.rules.contains($0.ruleId) } }

    // Прогресс цели 0…1: половина — сколько выучено, половина — точность последних ответов по цели
    public func goalProgress(_ g: Goal) -> Double {
        let ids = Set(goalItems(g).map(\.id) + goalDrills(g).map(\.id))
        guard !ids.isEmpty else { return 0 }
        let learned = ids.filter { store.memory[$0]?.isConsolidated == true }.count
        // Точность цели — только по самостоятельной выдаче
        let answers = store.log.filter {
            ids.contains($0.id) && $0.t >= g.start && Tutor.tier(of: $0.skill) == .production
        }.suffix(20)
        let acc = answers.isEmpty ? 0 : Double(answers.filter(\.ok).count) / Double(answers.count)
        let coverage = Double(learned) / Double(ids.count)
        return min(1, 0.5 * coverage + 0.5 * acc * min(1, Double(answers.count) / 10))
    }

    public func daysLeft(_ g: Goal, now: Date = Date()) -> Int {
        max(0, Int(ceil(g.end.timeIntervalSince(now) / 86_400)))
    }

    // MARK: подсказка без ИИ

    public func title(ofTopic t: String) -> String {
        if t.hasPrefix("rule:") {
            let id = String(t.dropFirst(5))
            return store.rules.first { $0.id == id }?.title ?? "правило"
        }
        return store.topics[t] ?? Coach.extraTitles[t] ?? t
    }

    // Темы «Полиглота», которых нет в английской базе
    public static let extraTitles = ["cafe": "Кафе и еда", "travel": "Путешествия", "everyday": "Повседневное"]

    public static func skillTitle(_ k: QuestionKind) -> String {
        switch k {
        case .listening: "на слух"
        case .meaning: "понимание фраз"
        case .reverse: "как сказать"
        case .build: "сборка фраз"
        case .cloze: "пропущенное слово"
        case .speaking: "говорение"
        case .grammar: "грамматика"
        case .typing: "перевод письменно"
        case .echo: "произношение"
        }
    }

    // Короткий вывод о том, куда сейчас двигаться
    public func insight() -> String {
        var parts: [String] = []
        // Пары учитываются в подсказке отдельно от подбора обычных вопросов.
        let stats = skillStats()
        let ordinarySkill = weakSkills().first
        let ordinaryAccuracy = ordinarySkill.flatMap { stats[$0.rawValue]?.accuracy } ?? 1
        if let matching = stats["matching"], matching.total >= 5, matching.accuracy < 0.7,
           matching.accuracy < ordinaryAccuracy {
            let acc = Int(matching.accuracy * 100)
            parts.append("Слабее всего сопоставление слов и переводов (\(acc)%) — повторите слова, в которых были ошибки.")
        } else if let s = ordinarySkill {
            let acc = Int((stats[s.rawValue]?.accuracy ?? 0) * 100)
            parts.append("Слабее всего \(Coach.skillTitle(s)) (\(acc)%) — таких заданий будет больше.")
        }
        if let w = weakTopics().first { parts.append("Подтянуть: «\(title(ofTopic: w))».") }
        if let s = strongTopics().first { parts.append("«\(title(ofTopic: s))» почти освоено — показываю реже.") }
        if parts.isEmpty {
            return store.log.count < 10 ? "Пройдите пару тестов — подстрою под вас." : "Идёт ровно — продолжаем в том же темпе."
        }
        return parts.joined(separator: " ")
    }

    // MARK: произношение

    public struct SpeechStats: Sendable {
        public var count: Int
        public var avg: Int
        public var weak: [(word: String, misses: Int)]
        // Фраза, в которой слово чаще всего не распозналось — для понятной подписи
        public var phrase: [String: String] = [:]
        public var solid: [String]
    }

    // За 14 дней: средняя оценка, слова со сбоями (≥2), слова без сбоев (≥3 попыток)
    public func speechStats(now: Date = Date()) -> SpeechStats {
        // Только английский: попытки Полиглота на других языках тут не к месту
        let recent = store.speech.filter { now.timeIntervalSince($0.t) < 14 * 86_400 && $0.lang.hasPrefix("en") }
        let avg = recent.isEmpty ? 0 : recent.map(\.score).reduce(0, +) / recent.count
        var miss: [String: Int] = [:]
        var phrase: [String: String] = [:]
        // Одиночные буквы («w», «s» из сокращений) ничего не говорят о произношении
        for a in recent { for w in Set(a.weak) where w.count >= 2 || w == "i" || w == "a" {
            miss[w, default: 0] += 1
            if phrase[w] == nil, let en = store.item(a.id)?.en { phrase[w] = en }
        } }
        let weak = miss.filter { $0.value >= 2 }.sorted { $0.value > $1.value }.prefix(20).map { (word: $0.key, misses: $0.value) }
        var said: [String: Int] = [:]
        for a in recent where a.score >= Pronunciation.passScore {
            for w in Set(AnswerCheck.normalize(a.heard)) where miss[w] == nil { said[w, default: 0] += 1 }
        }
        let solid = said.filter { $0.value >= 3 }.sorted { $0.value > $1.value }.prefix(20).map(\.key)
        return SpeechStats(count: recent.count, avg: avg, weak: Array(weak), phrase: phrase, solid: solid)
    }

    // MARK: переписка на английском (хук Claude Code пишет chat.jsonl рядом со store.json)

    public struct ChatMessage: Codable, Sendable {
        public var t: Date
        public var text: String
    }

    public var chatURL: URL { store.url.deletingLastPathComponent().appendingPathComponent("chat.jsonl") }

    public func chatMessages(days: Double = 14, now: Date = Date()) -> [ChatMessage] {
        guard let raw = try? String(contentsOf: chatURL, encoding: .utf8) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        return raw.split(separator: "\n").compactMap { try? dec.decode(ChatMessage.self, from: Data($0.utf8)) }
            .filter { now.timeIntervalSince($0.t) < days * 86_400 }
    }

    // Добирает живые английские сообщения из всех переписок Claude Code (~/.claude/projects/*/*.jsonl),
    // которых ещё нет в chat.jsonl: хук пишет только из проекта EnglishBar
    @discardableResult
    public func syncClaudeChats(projects: URL = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent(".claude/projects"), days: Double = 14, now: Date = Date()) -> Int {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil) else { return 0 }
        var have = Set(chatMessages(days: days + 1, now: now).map(\.text))
        let iso = ISO8601DateFormatter(), isoMs = ISO8601DateFormatter()
        isoMs.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var found: [ChatMessage] = []
        for dir in dirs {
            let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            for f in files where f.pathExtension == "jsonl" {
                let mod = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                guard now.timeIntervalSince(mod) < days * 86_400, let raw = try? String(contentsOf: f, encoding: .utf8) else { continue }
                for line in raw.split(separator: "\n") where line.contains("\"human\"") {
                    guard let d = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                          d["type"] as? String == "user", d["isMeta"] as? Bool != true,
                          (d["origin"] as? [String: Any])?["kind"] as? String == "human",
                          let text = ((d["message"] as? [String: Any])?["content"] as? String)?
                              .trimmingCharacters(in: .whitespacesAndNewlines),
                          let stamp = d["timestamp"] as? String, let ts = isoMs.date(from: stamp) ?? iso.date(from: stamp),
                          now.timeIntervalSince(ts) < days * 86_400,
                          Self.isLiveEnglish(text), !have.contains(text) else { continue }
                    have.insert(text)
                    found.append(ChatMessage(t: ts, text: String(text.prefix(2000))))
                }
            }
        }
        guard !found.isEmpty else { return 0 }
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        let add = found.sorted { $0.t < $1.t }.compactMap { try? enc.encode($0) }
            .compactMap { String(data: $0, encoding: .utf8) }.joined(separator: "\n") + "\n"
        if let h = try? FileHandle(forWritingTo: chatURL) {
            h.seekToEndOfFile()
            h.write(Data(add.utf8))
            try? h.close()
        } else {
            try? fm.createDirectory(at: chatURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? add.write(to: chatURL, atomically: true, encoding: .utf8)
        }
        return found.count
    }

    // Те же правила, что у хука log-english.py
    static func isLiveEnglish(_ text: String) -> Bool {
        let latin = text.unicodeScalars.filter { ("a"..."z").contains($0) || ("A"..."Z").contains($0) }.count
        let cyr = text.unicodeScalars.filter { ("а"..."я").contains($0) || ("А"..."Я").contains($0) || $0 == "ё" || $0 == "Ё" }.count
        return text.split(whereSeparator: \.isWhitespace).count >= 3 && latin >= 10 && latin >= cyr * 4
            && !text.contains("```") && !text.hasPrefix("<") && !text.hasPrefix("[")
    }

    // MARK: разбор от Claude (только на маке)

    public func reviewPrompt(language: String = "English", now: Date = Date(), chat: [ChatMessage]? = nil) -> String {
        let stats = topicStats().sorted { $0.value.accuracy < $1.value.accuracy }.prefix(12)
            .map { "\(title(ofTopic: $0.key)): \(Int($0.value.accuracy * 100))% of \($0.value.total)" }
        let skills = skillStats().map { "\($0.key): \(Int($0.value.accuracy * 100))% of \($0.value.total)" }
        let mistakes = store.log.suffix(300).filter { !$0.ok }.suffix(40).compactMap { a -> String? in
            if let d = store.drills.first(where: { $0.id == a.id }) {
                return "grammar \"\(d.prompt)\" answered \"\(a.picked ?? "?")\", correct \"\(d.answer)\""
            }
            guard let it = store.item(a.id) else { return nil }
            return "\(a.skill) \"\(it.en)\" (\(it.ru))" + (a.picked.map { " answered \"\($0)\"" } ?? "")
        }
        var goalText = "No goal set."
        if let g = activeGoal(now: now) {
            let sample = goalItems(g).prefix(25).map(\.en) + goalDrills(g).prefix(10).map(\.full)
            let rules = store.rules.filter { g.rules.contains($0.id) }.map { "\($0.title) (key \($0.id.dropFirst(2)))" }
            goalText = "Learner's own goal for this week: \"\(g.title)\", \(daysLeft(g, now: now)) days left, progress \(Int(goalProgress(g) * 100))%. Rules: \(rules.joined(separator: "; ")). Sample material: \(sample.joined(separator: " | "))"
        }
        let sp = speechStats(now: now)
        var speakText = ""
        var speakFormat = ""
        if sp.count >= 5 {
            speakText = "Speaking (on-device speech recognition, 0-100, \(sp.count) attempts in 14 days): avg \(sp.avg); often misheard: \(sp.weak.map { "\($0.word) ×\($0.misses)" }.joined(separator: ", ")); solid: \(sp.solid.joined(separator: ", "))"
            speakFormat = #", "speaking":{"summary":"2-3 sentences in Russian: which words sound wrong, which sound is the likely cause, how to practise it, what improved","items":[{"kind":"phrase"|"word","en":"...","ru":"...","ex":"..."}]}"#
        }
        let msgs = (chat ?? (language == "English" ? chatMessages(now: now) : [])).suffix(60)
        var chatText = ""
        var chatFormat = ""
        if !msgs.isEmpty {
            chatText = "Free English the learner wrote to an AI assistant in the last 14 days (dictated or typed, newest last; ignore code, names and typos from speech-to-text):\n" + msgs.map { "- " + String($0.text.prefix(500)).replacingOccurrences(of: "\n", with: " ") }.joined(separator: "\n")
            chatFormat = #", "writing":"3-5 sentences in Russian: recurring grammar/word-choice mistakes in the learner's own messages with 2-3 short corrected examples (wrong → right), what got better""#
        }
        return """
        You are a personal \(language) tutor for a Russian speaker (level \((store.profile.level ?? .b1).title)) whose aim is to speak freely on work calls and understand videos without subtitles.
        Analyse their recent results and decide what to drill next.
        Accuracy by topic: \(stats.joined(separator: "; "))
        Accuracy by skill: \(skills.joined(separator: "; "))
        Recent mistakes: \(mistakes.joined(separator: "; "))
        \(speakText)
        \(chatText)
        \(goalText)
        Reply ONLY with JSON:
        {"summary":"2-3 short sentences in Russian addressed to the learner: what is weak, what to focus on today, what can be skipped",
         "focus":["2-4 short focus labels in Russian"],
         "items":[{"kind":"phrase"|"word","en":"...","ru":"...","ex":"example sentence"}],
         "rules":[...], "drills":[...]\(speakFormat)\(chatFormat)}
        items: 10-15 NEW items that target exactly the weak spots and the goal (not repeating material above)\(chatText.isEmpty ? "" : "; include 3-5 correct versions of phrases the learner got wrong in their own messages").
        \(speakFormat.isEmpty ? "" : "speaking.items: 6-10 short items with the same difficult sounds/words, taken from the learner's topics where possible.")
        rules/drills: for weak grammar or the goal rules write 8-12 new drills, reusing existing rule keys where they fit; may be empty.
        \(Grammar.format.replacingOccurrences(of: "Reply ONLY with JSON:", with: "Format for rules and drills:"))
        """
    }

    // Применяет ответ Claude: план, новые фразы в набор «Фокус», упражнения к правилам
    @discardableResult
    public func apply(_ raw: String, now: Date = Date()) -> Bool {
        guard let data = Claude.extractJSON(raw),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let summary = obj["summary"] as? String else { return false }
        let speaking = obj["speaking"] as? [String: Any]
        store.plan = CoachPlan(date: now, summary: summary, focus: (obj["focus"] as? [String]) ?? [], speaking: speaking?["summary"] as? String, writing: obj["writing"] as? String)
        if let rows = speaking?["items"], let rd = try? JSONSerialization.data(withJSONObject: rows) {
            let items = ContentGenerator.parse(String(decoding: rd, as: UTF8.self), level: store.profile.level ?? .b1, topic: "")
            if !items.isEmpty { store.addSet(title: "Произношение от тренера", items: items) }
        }
        if let rows = obj["items"], let rd = try? JSONSerialization.data(withJSONObject: rows) {
            let level = store.profile.level ?? .b1
            let items = ContentGenerator.parse(String(decoding: rd, as: UTF8.self), level: level, topic: "")
            if !items.isEmpty { store.addSet(title: "Фокус от тренера", items: items) }
        }
        let g = Grammar.parse(String(decoding: data, as: UTF8.self))
        let known = Set(store.rules.map(\.id) + g.rules.map(\.id))
        store.addGrammar(rules: g.rules, drills: g.drills.filter { known.contains($0.ruleId) })
        return true
    }

    // Сколько ответов нужно для разбора и сколько уже набрано с прошлого
    public static let reviewThreshold = 20
    public static let reviewHour = 0

    public var answersSinceReview: Int {
        let since = store.plan?.date ?? .distantPast
        // Сообщения на английском тоже повод для разбора
        let chat = chatMessages(days: 30).filter { $0.t > since }.count
        return store.log.filter { $0.t > since && $0.skill != "card" }.count + chat
    }

    // Разбор ночью (0:00–6:00), если набралось достаточно ответов
    public func needsReview(now: Date = Date()) -> Bool {
        let hour = Calendar.current.component(.hour, from: now)
        // Без прошлого разбора отсчёт идёт от первого ответа, иначе разбор запускался сразу
        let since = store.plan?.date ?? store.log.first?.t ?? now
        guard answersSinceReview >= Coach.reviewThreshold else { return false }
        // Мак спал ночью — разбираем при пробуждении, если прошлый был больше 30 часов назад
        return ((Coach.reviewHour..<6).contains(hour) && now.timeIntervalSince(since) > 12 * 3600)
            || now.timeIntervalSince(since) > 30 * 3600
    }

    public func review(language: String = "English") async -> Bool {
        if language == "English" { syncClaudeChats() }
        guard let raw = try? await Claude.ask(reviewPrompt(language: language), timeout: 300) else { return false }
        return apply(raw)
    }
}

// Перевод и разбор «как построено» для упражнений и фраз, у которых их ещё нет
public enum Explainer {
    public static func drillsPrompt(_ ds: [Drill]) -> String {
        let rows = ds.map { "{\"id\":\"\($0.id)\",\"sentence\":\"\($0.full)\"}" }.joined(separator: ",\n")
        return """
        For each English sentence give a natural Russian translation and a short Russian breakdown of how it is built
        (structure with the grammar, e.g. "I + have + already + sent (V3 от send)"), so a Russian learner understands it.
        Sentences: [\(rows)]
        Reply ONLY with a JSON array of {"id":"...","ru":"...","how":"..."}.
        """
    }

    public static func itemsPrompt(_ items: [Item], language: String = "English") -> String {
        let rows = items.map { "{\"id\":\"\($0.id)\",\"text\":\"\($0.en)\",\"ru\":\"\($0.ru)\",\"example\":\"\($0.example)\"}" }.joined(separator: ",\n")
        return """
        For each \(language) phrase write a very short Russian breakdown of how it is built: word-by-word literal meaning
        and the key grammar, e.g. "I'm running late" → "я + бегу + поздно (am running — Present Continuous): «я опаздываю»".
        Keep each under 120 characters. Also translate the example sentence into natural Russian (exRu; empty if no example).
        Phrases: [\(rows)]
        Reply ONLY with a JSON array of {"id":"...","lit":"...","exRu":"..."}.
        """
    }

    static func rows(_ raw: String) -> [[String: String]] {
        guard let data = Claude.extractJSON(raw),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return arr.map { $0.compactMapValues { $0 as? String } }
    }

    public static func applyDrills(_ raw: String, to store: Store) -> Int {
        var n = 0
        for r in rows(raw) {
            guard let id = r["id"], let ru = r["ru"], let i = store.drills.firstIndex(where: { $0.id == id }) else { continue }
            store.drills[i].ru = ru
            store.drills[i].how = r["how"]
            n += 1
        }
        return n
    }

    public static func applyItems(_ raw: String, to store: Store) -> Int {
        var n = 0
        for r in rows(raw) {
            guard let id = r["id"], let lit = r["lit"], let i = store.items.firstIndex(where: { $0.id == id }) else { continue }
            store.items[i].lit = lit
            if let ex = r["exRu"], !ex.isEmpty { store.items[i].exRu = ex }
            n += 1
        }
        return n
    }

    // Версия промпта ловушек: поднять — и старые ловушки перегенерируются пачками в step
    public static let trapsVersion = 3

    public static func trapsPrompt(_ items: [Item], language: String = "English") -> String {
        let rows = items.map { "{\"id\":\"\($0.id)\",\"text\":\"\($0.en)\",\"ru\":\"\($0.ru)\",\"topic\":\"\($0.topic)\"}" }.joined(separator: ",\n")
        return """
        You write distractors for a multiple-choice vocabulary test for a Russian speaker (B1–B2) learning \(language).
        For each item give 5 WRONG options for both directions. They must be HARD: a learner who only vaguely remembers
        the item should hesitate. Rules for every distractor:
        - same part of speech and same grammatical form as the correct answer (verb phrase → verb phrase, noun → noun, idiom → idiom);
        - similar length and structure (±30% characters, same number of words where possible);
        - close in meaning or topic: near-synonyms, a related idiom with a different nuance, a word that is easy to confuse
          (false friends, similar spelling or sound, typical learner confusions), or the same phrase with one key word changed;
        - each must be a natural, real expression, but definitely NOT a correct translation of this item;
        - never an obviously unrelated phrase, never a paraphrase that is also correct.
        traps: 5 \(language) options (for "choose the \(language) phrase for this Russian").
        trapsRu: 5 Russian options (for "choose the Russian translation"), same style and register as "ru".
        Example: "not a big deal" / "ничего страшного" → traps ["not a big chance","no big surprise","not a good deal","not a big problem to me","no small matter"],
        trapsRu ["ничего особенного","не так уж важно","ничего не поделаешь","ничего страшного не будет","не велика беда"].
        Items: [\(rows)]
        Reply ONLY with a JSON array of {"id":"...","traps":["...","...","...","...","..."],"trapsRu":["...","...","...","...","..."]}.
        """
    }

    public static func applyTraps(_ raw: String, to store: Store) -> Int {
        guard let data = Claude.extractJSON(raw),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return 0 }
        var n = 0
        for r in arr {
            guard let id = r["id"] as? String, let i = store.items.firstIndex(where: { $0.id == id }),
                  let t = r["traps"] as? [String], t.count >= 2 else { continue }
            store.items[i].traps = t
            store.items[i].trapsRu = r["trapsRu"] as? [String] ?? []
            store.items[i].trapsV = trapsVersion
            n += 1
        }
        return n
    }

    // Ловушки нужно (пере)сделать: их нет, нет русских или сделаны старым промптом
    public static func needsTraps(_ it: Item) -> Bool {
        it.traps == nil || it.trapsRu == nil || (it.trapsV ?? 1) < trapsVersion
    }

    // Один шаг дозаполнения: сначала упражнения, потом фразы, которые уже встречались
    public static func step(_ store: Store) async -> Int {
        let ds = store.drills.filter { $0.ru == nil }.prefix(25)
        if !ds.isEmpty {
            guard let raw = try? await Claude.ask(drillsPrompt(Array(ds)), timeout: 240) else { return 0 }
            return applyDrills(raw, to: store)
        }
        let need: (Item) -> Bool = { $0.lit == nil || ($0.exRu == nil && !$0.example.isEmpty) }
        let seen = store.items.filter { need($0) && store.memory[$0.id] != nil }
        let rest = store.items.filter { need($0) && store.memory[$0.id] == nil }
        let batch = Array((seen + rest).prefix(40))
        if !batch.isEmpty {
            guard let raw = try? await Claude.ask(itemsPrompt(batch), timeout: 240) else { return 0 }
            return applyItems(raw, to: store)
        }
        // Ловушки: сначала фразы, которые уже встречались; старые слабые — перегенерируем
        let noTraps = store.items.filter(needsTraps)
        let tb = Array((noTraps.filter { store.memory[$0.id] != nil } + noTraps.filter { store.memory[$0.id] == nil }).prefix(40))
        guard !tb.isEmpty, let raw = try? await Claude.ask(trapsPrompt(tb), timeout: 240) else { return 0 }
        return applyTraps(raw, to: store)
    }
}
