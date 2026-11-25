import Foundation

/// Оценки независимы; nil означает «нужна проверка», а не ошибку.
public struct MeaningChallengeFlow {
    public enum Stage: Sendable { case first, second, correction, review }
    public struct Check: Equatable, Sendable {
        public let content: Bool?
        public let meaning: Bool?
        public let language: Bool?

        public init(content: Bool?, meaning: Bool? = nil, language: Bool? = nil) {
            self.content = content
            self.meaning = meaning
            self.language = language
        }
    }
    public struct Attempt: Equatable, Sendable {
        public let id: UUID
        public let stage: Stage
        public let text: String
        public fileprivate(set) var check: Check?
    }

    public private(set) var stage: Stage = .first
    public private(set) var attempts: [Attempt] = []
    private var pending: UUID?

    public init() {}

    public var answers: [Attempt] {
        attempts.filter {
            ($0.stage == .first || $0.stage == .second) && $0.check?.content == true
        }
    }
    public var corrections: [Attempt] { attempts.filter { $0.stage == .correction } }
    public var misunderstandingOpen: Bool { answers.count == 2 }
    public var reviewOpen: Bool { stage == .review }

    /// Текст не определяет оценку. ID и этап защищают от повторов.
    @discardableResult
    public mutating func submit(_ text: String, at stage: Stage, id: UUID = UUID()) -> UUID? {
        guard stage == self.stage, stage != .review, pending == nil,
              !attempts.contains(where: { $0.id == id }) else { return nil }
        attempts.append(Attempt(id: id, stage: stage, text: text))
        pending = id
        return id
    }

    /// Неизвестная содержательность ждёт проверки; прошлый результат игнорируется.
    @discardableResult
    public mutating func apply(_ check: Check, to id: UUID) -> Bool {
        guard pending == id, let index = attempts.firstIndex(where: { $0.id == id }),
              attempts[index].stage == stage else { return false }
        attempts[index].check = check
        guard let content = check.content else { return true }
        pending = nil
        if content {
            switch stage {
            case .first: stage = .second
            case .second: stage = .correction
            case .correction: stage = .review
            case .review: break
            }
        }
        return true
    }
}
