import ActivityKit
import AppIntents
import SwiftUI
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

    static func makeState(correct: Int, total: Int, excluding: String? = nil) -> State? {
        let store = Shared.store()
        let pool = Shared.upcoming(store, count: 10).filter { $0.id != excluding }
        guard let it = pool.randomElement() else { return nil }
        let q = QuizBuilder(store: store).question(.meaning, for: it)
        // Три варианта (с ловушками, если есть) — влезают в остров
        var opts = [q.answer] + q.options.filter { $0 != q.answer }.prefix(2)
        opts.shuffle()
        return State(itemId: it.id, prompt: it.en, options: opts, answer: q.answer, picked: nil, correct: correct, total: total, mode: mode.rawValue)
    }

    // Запуск из приложения (системе нужно, чтобы приложение было на экране)
    static func start() {
        guard enabled, ActivityAuthorizationInfo().areActivitiesEnabled,
              Activity<IslandQuizAttributes>.activities.isEmpty,
              let s = makeState(correct: 0, total: 0) else { return }
        _ = try? Activity.request(attributes: IslandQuizAttributes(), content: .init(state: s, staleDate: nil))
    }

    static func stopAll() async {
        for a in Activity<IslandQuizAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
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
            guard cur.itemId == itemId, index < cur.options.count else { continue }
            let picked = cur.options[index]
            let ok = picked == cur.answer
            let store = Shared.store()
            Tutor(store: store).record(itemId: cur.itemId, correct: ok, skill: "meaning", picked: picked)
            store.save()
            Stats.bump(correct: ok)
            // Сразу следующий вопрос, а сверху — перевод прошлого
            let correct = cur.correct + (ok ? 1 : 0), total = cur.total + 1
            let now = Date()
            var s = IslandQuiz.makeState(correct: correct, total: total, excluding: cur.itemId) ?? cur
            s.prev = "\(cur.prompt) — \(cur.answer)"
            s.prevOk = ok
            s.lastAnswer = now
            s.correct = correct; s.total = total
            // Слово в острове не сбивается ответом с экрана блокировки
            s.word = cur.word; s.flipped = cur.flipped
            await a.update(.init(state: s, staleDate: now.addingTimeInterval(IslandQuiz.idle)))
        }
        IslandQuiz.scheduleSweep()
        return .result()
    }
}
