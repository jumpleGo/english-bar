import Foundation

public enum QuestionKind: String, Codable, Sendable {
    case meaning   // англ → выбрать перевод
    case reverse   // рус → выбрать английский
    case listening // услышать → выбрать перевод
    case build     // собрать фразу из слов
    case speaking  // ответить голосом в ситуации
    case grammar   // упражнение на правило
}

public struct Question: Identifiable, Sendable {
    public let id = UUID()
    public var kind: QuestionKind
    public var item: Item
    public var prompt: String
    public var options: [String]
    public var answer: String
}

public enum QuizScope: Sendable, Equatable {
    case learned
    case topic(String)
}

public struct QuizBuilder {
    public let store: Store
    public var speakingEnabled = true
    public var listeningEnabled = true

    public init(store: Store) { self.store = store }

    public func quiz(scope: QuizScope, count: Int, now: Date = Date()) -> [Question] {
        let tutor = Tutor(store: store)
        var items: [Item]
        switch scope {
        case .learned:
            items = tutor.due(now: now) + tutor.weakest(limit: count) + tutor.learned().shuffled()
            if items.count < count { items += tutor.fresh() }
        case .topic(let t):
            let all = store.items.filter { $0.topic == t }
            items = all.filter { store.memory[$0.id] != nil }.shuffled() + all.shuffled()
        }
        var seen = Set<String>()
        items = items.filter { seen.insert($0.id).inserted }
        let picked = Array(items.prefix(count))
        // Чередуем виды вопросов, упор на слух и речь
        let cycle: [QuestionKind] = speakingEnabled
            ? [.listening, .meaning, .build, .speaking, .reverse, .listening]
            : [.listening, .meaning, .build, .reverse, .listening]
        let grammar = scope == .learned ? grammarQuiz(ruleId: nil, count: 2, now: now) : []
        return picked.prefix(max(0, count - grammar.count)).enumerated().map { i, item in
            var kind = cycle[i % cycle.count]
            if kind == .build && item.en.split(separator: " ").count < 3 { kind = .meaning }
            if kind == .speaking && item.kind == .word { kind = .reverse }
            if kind == .listening && !listeningEnabled { kind = .meaning }
            return question(kind, for: item)
        } + grammar
    }

    // Тест по правилам: просроченные и с ошибками — первыми, потом новые
    public func grammarQuiz(ruleId: String?, count: Int, now: Date = Date()) -> [Question] {
        let pool = store.drills.filter { ruleId == nil || $0.ruleId == ruleId }
        let mem = store.memory
        let due = pool.filter { (mem[$0.id]?.due ?? .distantFuture) <= now }.shuffled()
        let fresh = pool.filter { mem[$0.id] == nil }.shuffled()
        let rest = pool.filter { mem[$0.id] != nil }.sorted { (mem[$0.id]?.lapses ?? 0) > (mem[$1.id]?.lapses ?? 0) }
        var seen = Set<String>()
        let picked = (due + fresh + rest).filter { seen.insert($0.id).inserted }.prefix(count)
        return picked.map { grammarQuestion($0) }
    }

    public func grammarQuestion(_ d: Drill) -> Question {
        let title = store.rules.first { $0.id == d.ruleId }?.title ?? ""
        // Упражнение как элемент: id — для памяти, en — полное предложение для озвучки
        let item = Item(id: d.id, kind: .phrase, en: d.full, ru: d.explain, example: title, topic: "grammar", level: .b1)
        return Question(kind: .grammar, item: item, prompt: d.prompt, options: d.options.shuffled(), answer: d.answer)
    }

    public func question(_ kind: QuestionKind, for item: Item) -> Question {
        switch kind {
        case .meaning, .listening:
            let opts = options(correct: item.ru, from: store.items.filter { $0.kind == item.kind }.map(\.ru))
            let prompt = kind == .meaning ? item.en : "Прослушайте и выберите перевод"
            return Question(kind: kind, item: item, prompt: prompt, options: opts, answer: item.ru)
        case .reverse:
            let opts = options(correct: item.en, from: store.items.filter { $0.kind == item.kind }.map(\.en))
            return Question(kind: kind, item: item, prompt: item.ru, options: opts, answer: item.en)
        case .build:
            let words = item.en.split(separator: " ").map(String.init)
            var shuffled = words.shuffled()
            if shuffled == words && words.count > 1 { shuffled.reverse() }
            return Question(kind: kind, item: item, prompt: item.ru, options: shuffled, answer: item.en)
        case .grammar:
            if let d = store.drills.first(where: { $0.id == item.id }) { return grammarQuestion(d) }
            return question(.meaning, for: item)
        case .speaking:
            let prompt = "Скажите по-английски: «\(item.ru)»"
            return Question(kind: kind, item: item, prompt: prompt, options: [], answer: item.en)
        }
    }

    private func options(correct: String, from all: [String]) -> [String] {
        let others = Array(Set(all.filter { $0 != correct })).shuffled().prefix(3)
        return ([correct] + others).shuffled()
    }
}
