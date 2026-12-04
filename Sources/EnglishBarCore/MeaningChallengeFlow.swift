import Foundation
/// language — применение, grammar — форма; nil — неизвестность.
public struct MeaningChallengeFlow {
  public enum Stage: Sendable { case first, second, correction, review }
  public struct Check: Equatable, Sendable {
    public let content, meaning, language, grammar: Bool?
    public init(content: Bool?, meaning: Bool? = nil, language: Bool? = nil, grammar: Bool? = nil) {
      self.content = content
      self.meaning = meaning
      self.language = language
      self.grammar = grammar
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
    attempts.filter { ($0.stage == .first || $0.stage == .second) && $0.check?.content == true }
  }
  public var corrections: [Attempt] { attempts.filter { $0.stage == .correction } }
  public var misunderstandingOpen: Bool { answers.count == 2 }
  public var reviewOpen: Bool { stage == .review }
  @discardableResult
  public mutating func submit(_ text: String, at stage: Stage, id: UUID = UUID()) -> UUID? {
    guard stage == self.stage, stage != .review, pending == nil,
       !attempts.contains(where: { $0.id == id }) else { return nil }
    attempts.append(Attempt(id: id, stage: stage, text: text))
    pending = id
    return id
  }
  /// UUID дополняет nil; переход только ожидающему.
  @discardableResult
  public mutating func apply(_ check: Check, to id: UUID) -> Bool {
    guard let index = attempts.firstIndex(where: { $0.id == id }) else { return false }
    let old = attempts[index].check
    let comparisons: [(Bool?, Bool?)] = [
      (old?.content, check.content), (old?.meaning, check.meaning),
      (old?.language, check.language), (old?.grammar, check.grammar)
    ]
    guard comparisons.allSatisfy({
      $0.0 == nil || $0.1 == nil || $0.0 == $0.1
    }) else { return false }
    let result = Check(content: old?.content ?? check.content, meaning: old?.meaning ?? check.meaning,
             language: old?.language ?? check.language, grammar: old?.grammar ?? check.grammar)
    guard result != old else { return false }
    attempts[index].check = result
    guard pending == id, attempts[index].stage == stage, let content = result.content else { return true }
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
