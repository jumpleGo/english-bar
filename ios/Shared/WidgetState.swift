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
    var recent: [String]? = []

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
        if let c = cardId { recent = Array(((recent ?? []) + [c]).suffix(15)) }
        let it = t.nextForBar(now: Date(), excluding: Set(recent ?? []))
        t.markShown(it, now: Date())
        store.save()
        cardId = it.id
        flipped = false
        return it
    }

    mutating func quiz(in store: Store) -> Item? {
        let now = Date()
        if let id = quizItemId, let it = store.item(id),
           QuizBuilder(store: store).isQuizEligible(id, now: now) { return it }
        return nextQuiz(in: store, now: now)
    }

    mutating func nextQuiz(in store: Store, now: Date = Date()) -> Item? {
        var b = QuizBuilder(store: store)
        guard let it = b.upcoming(count: 6, now: now).randomElement() else {
            quizItemId = nil
            quizOptions = []
            quizAnswer = ""
            quizPicked = nil
            return nil
        }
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
        guard QuizBuilder(store: store).isQuizEligible(id, now: Date()) else { return .result() }
        Tutor(store: store).record(itemId: id, correct: picked == s.quizAnswer, skill: "meaning", picked: picked)
        store.save()
        Stats.bump(correct: picked == s.quizAnswer)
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

// Статистика для виджета «Прогресс»: ответы за сегодня и серия дней подряд
enum Stats {
    private static var d: UserDefaults { Shared.defaults }
    private static func key(_ date: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.string(from: date)
    }

    static func bump(correct: Bool) {
        let today = key(Date())
        if d.string(forKey: "statsDay") != today {
            d.set(today, forKey: "statsDay"); d.set(0, forKey: "answersToday"); d.set(0, forKey: "correctToday")
        }
        d.set(d.integer(forKey: "answersToday") + 1, forKey: "answersToday")
        if correct { d.set(d.integer(forKey: "correctToday") + 1, forKey: "correctToday") }
        var days = Set(d.stringArray(forKey: "activeDays") ?? [])
        days.insert(today)
        d.set(Array(Array(days).sorted().suffix(400)), forKey: "activeDays")
    }

    static var answersToday: Int { d.string(forKey: "statsDay") == key(Date()) ? d.integer(forKey: "answersToday") : 0 }
    static var correctToday: Int { d.string(forKey: "statsDay") == key(Date()) ? d.integer(forKey: "correctToday") : 0 }

    // Дней подряд с ответами (сегодня можно ещё не отвечать — серия не сгорает до конца дня)
    static var streak: Int {
        let days = Set(d.stringArray(forKey: "activeDays") ?? [])
        var n = 0
        var day = Date()
        if !days.contains(key(day)) { day = day.addingTimeInterval(-86_400) }
        while days.contains(key(day)) { n += 1; day = day.addingTimeInterval(-86_400) }
        return n
    }
}

// Ситуация: по-русски → выбрать английскую фразу
struct SituationState: Codable {
    var itemId: String?
    var questionToken: String?
    var options: [String] = []
    var answer = ""
    var picked: String?
    static let key = "situationState"
    static let language = "en"

    static func load() -> SituationState {
        guard let d = Shared.defaults.data(forKey: key), let s = try? JSONDecoder().decode(SituationState.self, from: d) else { return SituationState() }
        return s
    }
    func save() { if let d = try? JSONEncoder().encode(self) { Shared.defaults.set(d, forKey: SituationState.key) } }

    mutating func current(in store: Store, now: Date = Date()) -> Item? {
        if let id = itemId, let it = store.item(id),
           QuizBuilder(store: store).isQuizEligible(id, now: now) {
            if questionToken == nil { questionToken = UUID().uuidString }
            return it
        }
        return next(in: store, now: now)
    }

    mutating func next(in store: Store, now: Date = Date()) -> Item? {
        let candidates = QuizBuilder(store: store).upcoming(count: 10, now: now)
        let phrases = candidates.filter { $0.kind == .phrase }
        guard let it = phrases.randomElement() ?? candidates.first else {
            self = SituationState()
            return nil
        }
        let others = store.items.filter { $0.kind == it.kind && $0.id != it.id && $0.en.count < 40 }.shuffled().prefix(2).map(\.en)
        itemId = it.id
        questionToken = UUID().uuidString
        answer = it.en
        options = ([it.en] + others).shuffled()
        picked = nil
        return it
    }
}

struct AnswerSituationIntent: AppIntent {
    static var title: LocalizedStringResource = "Ответить на ситуацию"
    @Parameter(title: "Вариант") var index: Int
    @Parameter(title: "Вопрос") var questionToken: String?
    @Parameter(title: "Язык") var language: String?

    init() {}
    init(index: Int, questionToken: String?, language: String) {
        self.index = index
        self.questionToken = questionToken
        self.language = language
    }

    func perform() async throws -> some IntentResult {
        guard language == SituationState.language, let questionToken else { return .result() }
        var s = SituationState.load()
        guard s.questionToken == questionToken, s.picked == nil,
              s.options.indices.contains(index), let id = s.itemId else { return .result() }
        let store = Shared.store()
        let now = Date()
        guard store.item(id) != nil, QuizBuilder(store: store).isQuizEligible(id, now: now) else { return .result() }

        let picked = s.options[index]
        let ok = picked == s.answer
        s.picked = picked
        Tutor(store: store).record(itemId: id, correct: ok, skill: "reverse", picked: picked, now: now)
        store.save()
        Stats.bump(correct: ok)
        s.save()
        return .result()
    }
}

struct NextSituationIntent: AppIntent {
    static var title: LocalizedStringResource = "Следующая ситуация"
    func perform() async throws -> some IntentResult {
        var s = SituationState.load()
        _ = s.next(in: Shared.store())
        s.save()
        return .result()
    }
}

// Подборка фраз
struct RefreshListIntent: AppIntent {
    static var title: LocalizedStringResource = "Обновить подборку"
    func perform() async throws -> some IntentResult {
        let ids = Shared.upcoming(Shared.store(), count: 12).shuffled().prefix(5).map(\.id)
        Shared.defaults.set(ids, forKey: "listIds")
        return .result()
    }
}
