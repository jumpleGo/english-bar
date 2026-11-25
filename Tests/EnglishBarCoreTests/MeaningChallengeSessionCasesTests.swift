import Foundation
import Testing
@testable import EnglishBarCore
private typealias S=MeaningChallengeSession
private typealias C=MeaningChallengeFlow.Check
// №1189/№1202: repos/english-bar/Tests/EnglishBarCoreTests/MeaningChallengeFlowTests.swift (4420 байт).
// SHA-256: 7b04874fb7458866d22a794ef03eff48ee0834ff54d67cbabb78caf7bd180cf4; 14 строк, затем "".
private func check(_ c:Bool?,_ m:Bool?,_ l:Bool?,_ g:Bool?) -> C {
  .init(content:c,meaning:m,language:l,grammar:g)
}
private let ok=check(true,true,true,true)
private let rows: [([String], [C], C, Bool)] = [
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
// Условия и отдельные образцы: workspaces/vera/1152/difficulty-design-1152.md, оба воображаемых эпизода.
private struct Episode { let first,second,wrong:String; let samples:[String] }
private let train="Поезд в 09:00, дорога ровно 20 мин; до 09:00 посадка гарантирована. Без задержек. "
private let files="Сегодня 16:50; свой файл у тебя, другой — только у собеседника. Отправка мгновенная, без сбоев. "
private let episodes=[
  Episode(first:train + "Сегодня 08:20, можешь выехать в 08:30. Сообщи результат.",
    second:train + "Вчера выехал в 08:50, прибыл в 09:10, опоздал. Сообщи, что было бы при выезде в 08:30.",
    wrong:"Вчера выехал в 08:30 и опоздал? Когда прибыл реально и когда прибыл бы при выезде в 08:30?",
    samples:["If I leave at 8:30 today, I will catch the train.",
      "If I had left at 8:30 yesterday, I would have caught the train.",
      "I left at 8:50 and arrived at 9:10 yesterday. If I had left at 8:30, I would have arrived at 8:50, before the train left."]),
  Episode(first:files + "Хочешь отправить ему свой файл сейчас; согласия нет. Спроси разрешение, не объявляй отправку решённой.",
    second:files + "Его файл нужен тебе до 17:00. Попроси его отправить файл тебе в 16:55; сам отправить его не можешь.",
    wrong:"Сейчас я отправляю тебе твой файл, а в 16:55 ты отправишь мне мой?",
    samples:["Can I send you my file now?","Can you send me your file at 4:55?",
      "No. Can I send you my file now? Please send me your file at 4:55."])
]
private func audit(_ s:inout S,_ id:UUID,_ c:C) {
  let history=s.attempts,answers=s.answers,stage=s.stage!
  for (at,token) in [(stage,id),(.first,UUID())] {
    let r=s.submit("repeat",at:at,id:token)
    #expect(r==nil && s.attempts==history && s.answers==answers && s.stage==stage)
  }
  for (token,value) in [(id,c),(id,C(content:!(c.content!),grammar:false)),(UUID(),ok)] {
    let r=s.apply(value,to:token)
    #expect(!r && s.attempts==history && s.answers==answers && s.stage==stage)
  }
}
@Test(arguments:0..<5)
func meaningChallengeSessionCases(_ n:Int) throws {
  let (texts,checks,fix,open)=rows[n],e=episodes[[1,0,1,1,0][n]]
  let db=Store(url:URL(fileURLWithPath:".build/cases-\(UUID()).json"),starter:[])
  let key=db.addSet(title:"Урок",items:[Item(id:"i",kind:.phrase,en:e.samples[0],ru:e.first,example:e.samples[1],topic:"",level:.b2)])
  let source=try capture(.items(set:key,ids:["i"],using:[.en,.example]),in:db)
  var s=try S(source:source,firstCondition:e.first,secondCondition:e.second,misunderstanding:e.wrong,samples:e.samples,in:db)
  try s.start(in:db)
  var history:[MeaningChallengeFlow.Attempt]=[]
  let all=checks+[fix]
  for i in 0..<3 {
    let stage=try #require(s.stage)
    switch s.presentation {
    case .condition(let text): #expect(i<2 && text==(i==0 ? e.first:e.second))
    case .correction(let text): #expect(i==2 && text==e.wrong)
    default: Issue.record("Образцы открыты преждевременно")
    }
    let sent=s.submit(texts[i],at:stage),id=try #require(sent)
    history.append(.init(id:id,stage:stage,text:texts[i],check:nil))
    #expect(s.attempts==history)
    if i>0 {
      let old=history[i-1]
      let r=s.apply(all[i-1],to:old.id)
      history[i-1] = .init(id:old.id,stage:old.stage,text:old.text,check:all[i-1])
      #expect(r==(all[i-1].grammar != nil) && s.attempts==history && s.stage==stage)
      audit(&s,old.id,all[i-1])
    }
    let c=i<2 ? check(true,all[i].meaning,all[i].language,nil):fix
    let r=s.apply(c,to:id)
    history[i] = .init(id:id,stage:stage,text:texts[i],check:c)
    #expect(r && s.attempts==history)
    audit(&s,id,c)
  }
  #expect(s.attempts==history && s.answers==Array(history.prefix(2)))
  switch s.presentation {
  case .review(let frozen,let samples):
    #expect(open && s.stage == .review && samples==e.samples)
    let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
    #expect(try encoder.encode(frozen.items)==encoder.encode(source.items))
  case .correction(let text): #expect(!open && s.stage == .correction && text==e.wrong)
  default: Issue.record("Разбор")
  }
  #expect(db.memory.isEmpty && db.log.isEmpty)
  print("CASE \(n+1): stage=\(s.stage!), history=\(s.attempts.count), checks=\(s.attempts.compactMap(\.check)), penalty=\(db.memory.count)/\(db.log.count)")
}
