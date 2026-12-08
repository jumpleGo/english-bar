import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit
import EnglishBarCore

// Мини-тест в Dynamic Island: вопрос и ответы прямо во всплывашке, без перехода в приложение
struct IslandQuizAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var itemId: String
        var prompt: String
        var options: [String]
        var answer: String
        var picked: String?
        var correct: Int
        var total: Int
        // Прошлый вопрос: фраза и перевод, верно ли ответили
        var prev: String? = nil
        var prevOk: Bool? = nil
        var lastAnswer: Date? = nil
        // Режим острова (тест / напоминание / перевёртыш) и слово ленты; экран блокировки всегда показывает тест
        var mode: String? = nil
        var word: String? = nil
        var flipped: Bool? = nil
    }
}

enum IslandQuiz {
    typealias State = IslandQuizAttributes.ContentState

    static var enabled: Bool {
        get { Shared.defaults.object(forKey: "islandQuiz") as? Bool ?? true }
        set { Shared.defaults.set(newValue, forKey: "islandQuiz") }
    }

    // Что в свёрнутом острове: тест, напоминание пройти тест или слово, которое само переворачивается
    enum Mode: String, CaseIterable { case quiz, remind, cards }
    static var mode: Mode {
        get { Mode(rawValue: Shared.defaults.string(forKey: "islandMode") ?? "") ?? .quiz }
        set { Shared.defaults.set(newValue.rawValue, forKey: "islandMode") }
    }

    // Влезает в свёрнутый остров слева от камеры
    static let shortLimit = 12
    static func isShort(_ it: Item) -> Bool { it.en.count <= shortLimit && it.ru.count <= shortLimit }

    static func shortPool() -> [Item] {
        Shared.upcoming(Shared.store(), count: 400).filter(isShort)
    }

    static func makeState(in store: Store, correct: Int, total: Int, avoiding: String? = nil, now: Date = Date()) -> State? {
        let builder = QuizBuilder(store: store)
        let pool = builder.upcoming(count: 10, now: now)
        // Не спрашиваем то, на что отвечали меньше 10 минут назад
        let since = now.addingTimeInterval(-600)
        let recent = Set(store.log.filter { $0.t >= since }.map(\.id))
        let fresh = pool.filter { !recent.contains($0.id) && $0.id != avoiding }
        guard let it = fresh.randomElement() ?? pool.filter({ $0.id != avoiding }).randomElement() ?? pool.first else { return nil }
        let q = builder.question(.reverse, for: it)
        // Русская фраза, английские варианты. Три варианта (с ловушками, если есть) — влезают в остров
        var opts = [q.answer] + q.options.filter { $0 != q.answer }.prefix(2)
        opts.shuffle()
        return State(itemId: it.id, prompt: q.prompt, options: opts, answer: q.answer, picked: nil, correct: correct, total: total, mode: mode.rawValue)
    }

    // Запуск из приложения (системе нужно, чтобы приложение было на экране)
    static func start() {
        guard enabled, ActivityAuthorizationInfo().areActivitiesEnabled,
              Activity<IslandQuizAttributes>.activities.isEmpty,
              let s = makeState(in: Shared.store(), correct: 0, total: 0) else { return }
        _ = try? Activity.request(attributes: IslandQuizAttributes(), content: .init(state: s, staleDate: nil))
    }

    static func stopAll() async {
        for a in Activity<IslandQuizAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
    }

    static func endUnavailable(in store: Store, now: Date = Date()) async {
        let builder = QuizBuilder(store: store)
        for activity in Activity<IslandQuizAttributes>.activities {
            let itemId = activity.content.state.itemId
            if itemId.isEmpty || !builder.isQuizEligible(itemId, now: now) {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    // Был хотя бы один ответ и 2 минуты тишины — убираем; без ответов остров живёт
    static let idle: TimeInterval = 120
    // Приложение подставляет фоновую проверку (BGTaskScheduler недоступен в виджете)
    nonisolated(unsafe) static var scheduleSweep: () -> Void = {}

    static func sweep(now: Date = Date()) async {
        for a in Activity<IslandQuizAttributes>.activities {
            let s = a.content.state
            if s.total > 0, let t = s.lastAnswer, now.timeIntervalSince(t) >= idle {
                await a.end(nil, dismissalPolicy: .immediate)
            }
        }
        if !Activity<IslandQuizAttributes>.activities.isEmpty {
            await endUnavailable(in: Shared.store(), now: now)
        }
    }
}

struct IslandAnswerIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Ответить в острове"
    @Parameter(title: "Вариант") var index: Int
    @Parameter(title: "Фраза") var itemId: String

    init() {}
    init(index: Int, itemId: String) { self.index = index; self.itemId = itemId }

    func perform() async throws -> some IntentResult {
        for a in Activity<IslandQuizAttributes>.activities {
            let cur = a.content.state
            // Двойной тап или устаревший экран — ответ к другому вопросу не применяем
            guard cur.itemId == itemId, cur.options.indices.contains(index) else { continue }
            let store = Shared.store()
            let now = Date()
            guard QuizBuilder(store: store).isQuizEligible(cur.itemId, now: now) else {
                await a.end(nil, dismissalPolicy: .immediate)
                continue
            }
            let picked = cur.options[index]
            let ok = picked == cur.answer
            Tutor(store: store).record(itemId: cur.itemId, correct: ok, skill: "reverse", picked: picked, now: now)
            store.save()
            Stats.bump(correct: ok)
            WidgetCenter.shared.reloadAllTimelines()
            // Сразу следующий вопрос, а сверху — перевод прошлого
            let correct = cur.correct + (ok ? 1 : 0), total = cur.total + 1
            guard var s = IslandQuiz.makeState(in: store, correct: correct, total: total, avoiding: cur.itemId, now: now) else {
                await a.end(nil, dismissalPolicy: .immediate)
                continue
            }
            s.prev = "\(cur.prompt) — \(cur.answer)"
            s.prevOk = ok
            s.lastAnswer = now
            // Слово в острове не сбивается ответом с экрана блокировки
            s.word = cur.word; s.flipped = cur.flipped
            await a.update(.init(state: s, staleDate: now.addingTimeInterval(IslandQuiz.idle)))
        }
        IslandQuiz.scheduleSweep()
        return .result()
    }
}
