import Foundation

public enum PairMatchingTask: Sendable {
    case matching(PairMatchingState)
    case fallback(Question)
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
}

extension QuizBuilder {
    // Шаг ядра: интерфейс позже обработает matching; при нехватке пар получит прежний вопрос.
    public func matchingTask(for item: Item, count: Int = 4,
                             fallback: QuestionKind = .meaning) -> PairMatchingTask {
        let minimumPairCount = 4
        func eligible(_ candidate: Item) -> Bool {
            candidate.kind == .word && store.profile.customSets[candidate.topic] != nil
        }
        guard count >= minimumPairCount, let anchor = store.items.first(where: { $0.id == item.id }), eligible(anchor) else {
            return .fallback(question(fallback, for: item))
        }
        var ids = Set<String>(), words = Set<[String]>(), translations = Set<[String]>()
        var pairs: [Item] = []
        let candidates = [anchor] + store.items.filter { $0.id != anchor.id && eligible($0) }.shuffled()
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
}
