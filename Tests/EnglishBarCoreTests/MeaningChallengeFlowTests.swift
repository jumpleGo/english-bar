import Foundation
import Testing
@testable import EnglishBarCore

typealias Flow = MeaningChallengeFlow
private func check(_ meaning: Bool? = true, _ content: Bool? = true, _ language: Bool? = true) -> Flow.Check {
  .init(content: content, meaning: meaning, language: language)
}

private let rows: [([String], [Bool?], Flow.Check, Bool)] = [
  (["If I send you my file now, you will receive it immediately.",
   "If I had sent you your file at 4:55 p.m. yesterday, you would have received it before five.",
   "No. Could I send my file to you now? Please send your file to me at 4:55 p.m. today."],
   [false, false], check(), true),
  (["If I leave at 8:30 today, I'll get to the station after 9:00 and miss the train.",
   "If I'd left at 8:30 yesterday, I'd have arrived at 9:10 and missed the train.",
   "Yesterday I left at 8:50 and arrived at 9:10. If I had left at 8:30, I would have arrived at 8:50, in time for the train."],
   [false, false], check(), true),
  (["Would it be all right if I sent you my file now?",
   "Please send your file to me at 4:55 p.m. today.",
   "No. Would it be all right if I sent you my file now? Could you send your file to me at 4:55 p.m. today?"],
   [nil, true], check(nil, true, nil), true),
  (["Could I send my file to you now?",
   "Could you send your file to me at 4:55 p.m. today?",
   "No. Could you send my file to me now? Could I send your file to you at 4:55 p.m. today?"],
   [true, true], check(false), true),
  (["If I leave at 8:30 today, I'll reach the station at 8:50 and catch the train.",
   "If I'd left at 8:30 yesterday, I'd have reached the station at 8:50 and caught the train.", ""],
   [true, true], check(nil, false, nil), false)
]

@discardableResult
private func send(_ flow: inout Flow, _ text: String, _ check: Flow.Check) -> UUID {
  let id = flow.submit(text, at: flow.stage)!
  flow.apply(check, to: id)
  return id
}

private func ready(_ texts: [String], _ sense: [Bool?]) -> Flow {
  var flow = Flow()
  for i in 0..<2 {
    send(&flow, texts[i], check(sense[i]))
  }
  return flow
}

@Test(arguments: rows)
func meaningChallengeFlowCases(_ texts: [String], _ sense: [Bool?], _ fix: Flow.Check, _ open: Bool) {
  var flow = ready(texts, sense)
  send(&flow, texts[2], fix)
  #expect(flow.reviewOpen == open)
  #expect(flow.attempts.map(\.text) == texts)
  #expect(flow.attempts.compactMap(\.check) == sense.map { check($0) } + [fix])
}

@Test func meaningChallengeFlowEmpty() {
  var flow = ready(rows[4].0, rows[4].1)
  for text in ["", " \t\n", "No", "нет", "Это неверно"] {
    send(&flow, text, check(nil, false, nil))
    #expect(!flow.reviewOpen)
  }
}

@Test func meaningChallengeFlowOrder() {
  var flow = Flow()
  let id = send(&flow, rows[2].0[0], check(nil, nil, nil))
  let saved = flow.attempts
  flow.submit("repeat", at: .first, id: id)
  flow.apply(check(), to: UUID())
  #expect(flow.stage == .first && flow.attempts == saved)
  flow.apply(check(nil), to: id)
  #expect(flow.answers.count == 1 && !flow.misunderstandingOpen && !flow.reviewOpen)
  flow.submit("repeat", at: .first)
  flow.submit("repeat", at: .second, id: id)
  send(&flow, "B", check())
  #expect(flow.answers.count == 2 && flow.misunderstandingOpen && !flow.reviewOpen)
  let answers = flow.answers
  flow.apply(check(), to: id)
  #expect(flow.stage == .correction && flow.answers == answers)
  send(&flow, "Wrong attempt", check(false, true, false))
  #expect(flow.reviewOpen && flow.answers == answers)
}
