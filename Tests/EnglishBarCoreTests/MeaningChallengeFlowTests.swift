import Foundation
import Testing
@testable import EnglishBarCore
typealias F = MeaningChallengeFlow
private func check(_ c: Bool?, _ m: Bool?, _ l: Bool?, _ g: Bool?) -> F.Check {
  .init(content: c, meaning: m, language: l, grammar: g)
}
private let ok = check(true, true, true, true)
private let rows: [([String], [F.Check], F.Check, Bool)] = [
  (["If I send you my file now, you will receive it immediately.",
   "If I had sent you your file at 4:55 p.m. yesterday, you would have received it before five.",
   "No. Could I send my file to you now? Please send your file to me at 4:55 p.m. today."],
   [check(true, false, false, true), check(true, false, false, true)], ok, true),
  (["If I leave at 8:30 today, I'll get to the station after 9:00 and miss the train.",
   "If I'd left at 8:30 yesterday, I'd have arrived at 9:10 and missed the train.",
   "Yesterday I left at 8:50 and arrived at 9:10. If I had left at 8:30, I would have arrived at 8:50, in time for the train."],
   [check(true, false, true, true), check(true, false, true, true)], ok, true),
  (["Would it be all right if I sent you my file now?",
   "Please send your file to me at 4:55 p.m. today.",
   "No. Would it be all right if I sent you my file now? Could you send your file to me at 4:55 p.m. today?"],
   [check(true, nil, nil, nil), ok], check(true, nil, nil, nil), true),
  (["Could I send my file to you now?",
   "Could you send your file to me at 4:55 p.m. today?",
   "No. Could you send my file to me now? Could I send your file to you at 4:55 p.m. today?"],
   [ok, ok], check(true, false, false, true), true),
  (["If I leave at 8:30 today, I'll reach the station at 8:50 and catch the train.",
   "If I'd left at 8:30 yesterday, I'd have reached the station at 8:50 and caught the train.", ""],
   [ok, ok], check(false, nil, nil, nil), false)
]
@discardableResult
private func send(_ f: inout F, _ text: String, _ check: F.Check) -> UUID {
  let id = f.submit(text, at: f.stage)!
  f.apply(check, to: id)
  return id
}
private func ready(_ texts: [String], _ sense: [F.Check]) -> F {
  var f = F()
  for i in 0..<2 {
    send(&f, texts[i], sense[i])
  }
  return f
}
@Test(arguments: rows)
func meaningChallengeFlowCases(_ texts: [String], _ sense: [F.Check], _ fix: F.Check, _ open: Bool) {
  var f = ready(texts, sense)
  send(&f, texts[2], fix)
  #expect(f.reviewOpen == open)
  #expect(f.attempts.map(\.text) == texts)
  #expect(f.attempts.compactMap(\.check) == sense + [fix])
  if texts == rows[3].0 {
    let r = f.corrections[0].check
    #expect(r?.content == true && r?.meaning == false && r?.language == false && r?.grammar == true)
  }
}
@Test func meaningChallengeFlowEmpty() {
  var f = ready(rows[4].0, rows[4].1)
  for text in ["", " \t\n", "No", "нет", "Это неверно"] {
    send(&f, text, check(false, nil, nil, nil))
    #expect(!f.reviewOpen)
  }
}
@Test func meaningChallengeFlowOrder() {
  var f = F()
  let id = send(&f, rows[2].0[0], check(nil, nil, nil, nil))
  let saved = f.attempts
  f.submit("repeat", at: .first, id: id)
  f.apply(ok, to: UUID())
  #expect(f.stage == .first && f.attempts == saved)
  f.apply(check(true, nil, nil, true), to: id)
  #expect(f.answers.count == 1 && !f.misunderstandingOpen && !f.reviewOpen)
  f.submit("repeat", at: .first)
  f.submit("repeat", at: .second, id: id)
  let next = f.submit("B", at: .second)!
  let pending = f.attempts[1]
  f.apply(check(nil, false, nil, nil), to: id)
  let blocked = f.submit("repeat", at: .second)
  #expect(f.stage == .second && f.attempts[1] == pending && blocked == nil)
  #expect(f.answers[0].check == check(true, false, nil, true))
  let history = f.attempts
  for (target, bad) in [(id, check(nil, true, false, nil)), (id, check(nil, false, nil, nil)), (UUID(), ok)] {
    f.apply(bad, to: target)
    #expect(f.stage == .second && f.attempts == history)
  }
  f.apply(ok, to: next)
  #expect(f.answers.count == 2 && f.misunderstandingOpen && !f.reviewOpen)
  let answers = f.answers
  f.apply(ok, to: id)
  #expect(f.stage == .correction && f.answers == answers)
  send(&f, "Wrong attempt", rows[3].2)
  #expect(f.reviewOpen && f.answers == answers)
  f.apply(check(nil, nil, false, nil), to: id)
  #expect(f.reviewOpen && f.answers[0].check == rows[3].2)
  #expect(f.answers[1] == answers[1] && f.corrections[0].check == rows[3].2)
  #expect(f.attempts.map(\.text) == [rows[2].0[0], "B", "Wrong attempt"])
}
