import Foundation

/// Закрытое предъявление.
public struct MeaningChallengeSession {
  public enum Presentation {
    case condition(String)
    case correction(String)
    case review(source:SourceCopy,samples:[String])
  }
  private let source:SourceCopy
  private let tasks:[String]
  private let wrong:String
  private let samples:[String]
  private var flow=MeaningChallengeFlow()
  private var started=false

  public init(source:SourceCopy,firstCondition:String,secondCondition:String,
              misunderstanding:String,samples:[String],in store:Store) throws {
    try source.recheck(in:store)
    self.source=source
    tasks=[firstCondition,secondCondition]
    self.wrong=misunderstanding
    self.samples=samples
  }
  public var stage:MeaningChallengeFlow.Stage? { started ? flow.stage :nil }
  public var attempts:[MeaningChallengeFlow.Attempt] { flow.attempts }
  public var answers:[MeaningChallengeFlow.Attempt] { flow.answers }
  public var presentation:Presentation? {
    guard started else { return nil }
    switch flow.stage {
    case .first:return .condition(tasks[0])
    case .second:return .condition(tasks[1])
    case .correction:return .correction(wrong)
    case .review:return .review(source:source,samples:samples)
    }
  }
  public mutating func start(in store:Store) throws {
    guard !started else { return }
    try source.recheck(in:store)
    started=true
  }
  @discardableResult
  public mutating func submit(_ text:String,at stage:MeaningChallengeFlow.Stage,
                              id:UUID=UUID()) -> UUID? {
    guard started else { return nil }
    return flow.submit(text,at:stage,id:id)
  }
  @discardableResult
  public mutating func apply(_ check:MeaningChallengeFlow.Check,to id:UUID) -> Bool {
    guard started else { return false }
    return flow.apply(check,to:id)
  }
}
