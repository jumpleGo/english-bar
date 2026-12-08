import Foundation

public enum PairMatchingTask: Sendable {
    case matching(PairMatchingState)
    case fallback(Question)
    case nothingToShow
}

public struct PairMatchingResult: Sendable {
    public let item: Item
    public let ok: Bool
}

// Обе колонки связаны ID исходного Item, а не позицией после перемешивания.
public struct PairMatchingState: Sendable {
    public let items: [Item]
    public let wordIDs: [String]
    public let translationIDs: [String]
    public private(set) var selectedWordID: String?
    public private(set) var matchedIDs: Set<String> = []
    public private(set) var mistakenIDs: Set<String> = []
    // Последняя пара, собранная без ошибки методом исключения: в память не пишется
    public private(set) var forcedID: String?
    private var resultTaken = false

    fileprivate init(items: [Item]) {
        self.items = items
        wordIDs = items.map(\.id).shuffled()
        let translations = items.map(\.id).shuffled()
        translationIDs = translations == wordIDs ? Array(translations.reversed()) : translations
    }

    public var isFinished: Bool { matchedIDs.count == items.count }

    public mutating func selectWord(_ id: String) {
        guard !isFinished, wordIDs.contains(id), !matchedIDs.contains(id) else { return }
        selectedWordID = id
    }

    // nil — нет допустимого выбора; ошибка остаётся у выбранного слова даже после исправления.
    @discardableResult
    public mutating func selectTranslation(_ id: String) -> Bool? {
        guard !isFinished, let word = selectedWordID,
              translationIDs.contains(id), !matchedIDs.contains(id) else { return nil }
        guard word == id else {
            mistakenIDs.insert(word)
            return false
        }
        if matchedIDs.count == items.count - 1, !mistakenIDs.contains(word) { forcedID = word }
        matchedIDs.insert(word)
        selectedWordID = nil
        return true
    }

    public mutating func dontKnow() {
        guard !isFinished else { return }
        mistakenIDs.formUnion(wordIDs.filter { !matchedIDs.contains($0) })
        matchedIDs.formUnion(wordIDs)
        selectedWordID = nil
    }

    // Единственная выдача итогов для записи ответов по исходным Item.
    public mutating func takeResult() -> [PairMatchingResult]? {
        guard isFinished, !resultTaken else { return nil }
        resultTaken = true
        return items.map { PairMatchingResult(item: $0, ok: !mistakenIDs.contains($0.id)) }
    }

    // Тот же путь повторения, что у обычного ответа; интерфейс затем сохраняет Store.
    public mutating func recordResult(in store: Store, now: Date = Date()) -> [PairMatchingResult]? {
        guard let result = takeResult() else { return nil }
        let tutor = Tutor(store: store)
        for answer in result where answer.item.id != forcedID {
            tutor.record(itemId: answer.item.id, correct: answer.ok, skill: "matching",
                         picked: answer.ok ? answer.item.ru : "—", now: now)
        }
        return result
    }
}

extension QuizBuilder {
    public func matchingTask(for item: Item, count: Int = 4,
                             fallback: QuestionKind = .meaning) -> PairMatchingTask {
        matchingTask(for: item, count: count, fallback: fallback, now: Date())
    }

    public func matchingTask(for item: Item, count: Int = 4,
                             fallback: QuestionKind = .meaning, now: Date) -> PairMatchingTask {
        guard isQuizEligible(item.id, now: now) else { return .nothingToShow }
        let minimumPairCount = 4
        func isPairCandidate(_ candidate: Item) -> Bool {
            candidate.kind == .word && store.profile.customSets[candidate.topic] != nil
        }
        guard count >= minimumPairCount, let anchor = store.items.first(where: { $0.id == item.id }), isPairCandidate(anchor) else {
            return .fallback(question(fallback, for: item))
        }
        var ids = Set<String>(), words = Set<[String]>(), translations = Set<[String]>()
        var pairs: [Item] = []
        let candidates = [anchor] + store.items.filter {
            $0.id != anchor.id && isPairCandidate($0) && isQuizEligible($0.id, now: now)
        }.shuffled()
        for candidate in candidates {
            let en = AnswerCheck.normalize(candidate.en), ru = AnswerCheck.normalize(candidate.ru)
            guard !en.isEmpty, !ru.isEmpty, !ids.contains(candidate.id),
                  !words.contains(en), !translations.contains(ru) else { continue }
            ids.insert(candidate.id); words.insert(en); translations.insert(ru)
            pairs.append(candidate)
            if pairs.count == count { break }
        }
        guard pairs.count >= minimumPairCount, pairs.first?.id == anchor.id else {
            return .fallback(question(fallback, for: item))
        }
        return .matching(PairMatchingState(items: pairs))
    }

    public func matchingForQuiz(_ questions: [Question]) -> PairMatchingState? {
        matchingForQuiz(questions, now: Date())
    }

    public func matchingForQuiz(_ questions: [Question], at index: Int, now: Date = Date()) -> PairMatchingState? {
        guard index == questions.count else { return nil }
        return matchingForQuiz(questions, now: now)
    }

    // Дополнительное задание обычного теста; порог и фильтрация остаются в matchingTask.
    private func matchingForQuiz(_ questions: [Question], now: Date) -> PairMatchingState? {
        guard questions.contains(where: { $0.kind != .grammar }) else { return nil }
        var seen = Set<String>()
        for item in questions.map(\.item) + store.items
            where item.kind == .word && store.profile.customSets[item.topic] != nil && seen.insert(item.id).inserted {
            if case .matching(let state) = matchingTask(for: item, now: now) { return state }
        }
        return nil
    }
}
