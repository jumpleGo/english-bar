import Foundation
import AppIntents
import WidgetKit
import EnglishBarCore

// Состояние интерактивных виджетов — в общем UserDefaults группы
struct WidgetState: Codable {
    var cardId: String?
    var flipped = false
    var quizItemId: String?
    var quizOptions: [String] = []
    var quizAnswer = ""
    var quizPicked: String?

    static let key = "widgetState"

    static func load() -> WidgetState {
        guard let d = Shared.defaults.data(forKey: key), let s = try? JSONDecoder().decode(WidgetState.self, from: d) else { return WidgetState() }
        return s
    }

    func save() {
        if let d = try? JSONEncoder().encode(self) { Shared.defaults.set(d, forKey: WidgetState.key) }
    }

    // Текущая карточка: если нет — берём следующую по памяти
    mutating func card(in store: Store) -> Item? {
        if let id = cardId, let it = store.item(id) { return it }
        return nextCard(in: store)
    }

    mutating func nextCard(in store: Store) -> Item? {
        let t = Tutor(store: store)
        let it = t.nextForBar(now: Date())
        t.markShown(it, now: Date())
        store.save()
        cardId = it.id
        flipped = false
        return it
    }

    mutating func quiz(in store: Store) -> Item? {
        if let id = quizItemId, let it = store.item(id) { return it }
        return nextQuiz(in: store)
    }

    mutating func nextQuiz(in store: Store) -> Item? {
        guard let it = Shared.upcoming(store, count: 6).randomElement() else { return nil }
        var b = QuizBuilder(store: store)
        b.speakingEnabled = false
        // Короткие варианты, чтобы влезали в кнопки виджета
        let q = b.question(.meaning, for: it)
        quizItemId = it.id
        quizOptions = Array(q.options.prefix(3)).contains(q.answer) ? Array(q.options.prefix(3)) : [q.answer] + q.options.filter { $0 != q.answer }.prefix(2)
        quizOptions.shuffle()
        quizAnswer = q.answer
        quizPicked = nil
        return it
    }
}

struct FlipCardIntent: AppIntent {
    static var title: LocalizedStringResource = "Перевернуть карточку"
    func perform() async throws -> some IntentResult {
        var s = WidgetState.load()
        s.flipped.toggle()
        s.save()
        return .result()
    }
}

struct NextCardIntent: AppIntent {
    static var title: LocalizedStringResource = "Следующая фраза"
    func perform() async throws -> some IntentResult {
        var s = WidgetState.load()
        _ = s.nextCard(in: Shared.store())
        s.save()
        return .result()
    }
}

struct KnowCardIntent: AppIntent {
    static var title: LocalizedStringResource = "Уже знаю"
    func perform() async throws -> some IntentResult {
        let store = Shared.store()
        var s = WidgetState.load()
        if let id = s.cardId { Tutor(store: store).markKnown(id); store.save() }
        _ = s.nextCard(in: store)
        s.save()
        return .result()
    }
}

struct AnswerQuizIntent: AppIntent {
    static var title: LocalizedStringResource = "Ответить"
    @Parameter(title: "Вариант") var index: Int

    init() {}
    init(index: Int) { self.index = index }

    func perform() async throws -> some IntentResult {
        var s = WidgetState.load()
        guard s.quizPicked == nil, index < s.quizOptions.count, let id = s.quizItemId else { return .result() }
        let picked = s.quizOptions[index]
        s.quizPicked = picked
        let store = Shared.store()
        Tutor(store: store).record(itemId: id, correct: picked == s.quizAnswer)
        store.save()
        s.save()
        return .result()
    }
}

struct NextQuizIntent: AppIntent {
    static var title: LocalizedStringResource = "Следующий вопрос"
    func perform() async throws -> some IntentResult {
        var s = WidgetState.load()
        _ = s.nextQuiz(in: Shared.store())
        s.save()
        return .result()
    }
}

// Темы оформления виджетов
enum WidgetTheme: String, AppEnum {
    case gelato, night, mint, sunset, lavender

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Тема"
    static var caseDisplayRepresentations: [WidgetTheme: DisplayRepresentation] = [
        .gelato: "Gelato", .night: "Ночь", .mint: "Мята", .sunset: "Закат", .lavender: "Лаванда",
    ]
}

struct ThemeConfig: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Оформление"
    @Parameter(title: "Тема", default: .gelato) var theme: WidgetTheme
}
