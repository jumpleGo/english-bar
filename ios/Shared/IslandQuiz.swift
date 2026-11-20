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
    }
}

enum IslandQuiz {
    typealias State = IslandQuizAttributes.ContentState

    static var enabled: Bool {
        get { Shared.defaults.object(forKey: "islandQuiz") as? Bool ?? true }
        set { Shared.defaults.set(newValue, forKey: "islandQuiz") }
    }

    static func makeState(correct: Int, total: Int, excluding: String? = nil) -> State? {
        let store = Shared.store()
        let pool = Shared.upcoming(store, count: 10).filter { $0.id != excluding }
        guard let it = pool.randomElement() else { return nil }
        let q = QuizBuilder(store: store).question(.meaning, for: it)
        // Три коротких варианта — влезают в остров
        var opts = [q.answer] + q.options.filter { $0 != q.answer }.prefix(2)
        opts.shuffle()
        return State(itemId: it.id, prompt: it.en, options: opts, answer: q.answer, picked: nil, correct: correct, total: total)
    }

    // Запуск из приложения (системе нужно, чтобы приложение было на экране)
    static func start() {
        guard enabled, ActivityAuthorizationInfo().areActivitiesEnabled,
              Activity<IslandQuizAttributes>.activities.isEmpty,
              let s = makeState(correct: 0, total: 0) else { return }
        guard let a = try? Activity.request(attributes: IslandQuizAttributes(), content: .init(state: s, staleDate: nil)) else { return }
        // Раскрыть остров всплывашкой с вариантами — через пару секунд, когда приложение уже свёрнуто
        Task {
            try? await Task.sleep(for: .seconds(2))
            await a.update(.init(state: s, staleDate: nil), alertConfiguration: alert(s))
        }
    }

    static func alert(_ s: State) -> AlertConfiguration {
        AlertConfiguration(title: "Мини-тест", body: "\(s.prompt)", sound: .default)
    }

    // Показать вопрос заново всплывашкой (из приложения)
    static func popUp() async {
        for a in Activity<IslandQuizAttributes>.activities {
            await a.update(a.content, alertConfiguration: alert(a.content.state))
        }
    }

    static func stopAll() async {
        for a in Activity<IslandQuizAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
    }
}

struct IslandAnswerIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Ответить в острове"
    @Parameter(title: "Вариант") var index: Int

    init() {}
    init(index: Int) { self.index = index }

    func perform() async throws -> some IntentResult {
        for a in Activity<IslandQuizAttributes>.activities {
            var s = a.content.state
            guard s.picked == nil, index < s.options.count else { continue }
            s.picked = s.options[index]
            let ok = s.picked == s.answer
            s.total += 1
            if ok { s.correct += 1 }
            let store = Shared.store()
            Tutor(store: store).record(itemId: s.itemId, correct: ok, skill: "meaning", picked: s.picked)
            store.save()
            Stats.bump(correct: ok)
            await a.update(.init(state: s, staleDate: nil))
        }
        return .result()
    }
}

struct IslandNextIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Следующий вопрос"
    func perform() async throws -> some IntentResult {
        for a in Activity<IslandQuizAttributes>.activities {
            let cur = a.content.state
            if let s = IslandQuiz.makeState(correct: cur.correct, total: cur.total, excluding: cur.itemId) {
                await a.update(.init(state: s, staleDate: nil), alertConfiguration: IslandQuiz.alert(s))
            }
        }
        return .result()
    }
}

struct IslandStopIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Убрать мини-тест"
    func perform() async throws -> some IntentResult {
        await IslandQuiz.stopAll()
        return .result()
    }
}
