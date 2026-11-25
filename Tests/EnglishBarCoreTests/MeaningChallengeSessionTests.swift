import Foundation
import Testing
@testable import EnglishBarCore

private typealias S=MeaningChallengeSession
private typealias C=MeaningChallengeFlow.Check
private let yes=C(content:true),empty=C(content:false)
private let wrong=C(content:true,meaning:false,language:false,grammar:true)
private let correct=C(content:true,meaning:true,language:true,grammar:true)
private let phrase="Would it be all right if I sent you my file now?"
private struct Episode {
  let first,second,wrong:String; let samples:[String]
}
// Эпизоды №1152 воображаемые.
private let train="Поезд в 09:00, дорога ровно 20 мин; до 09:00 посадка гарантирована. Без задержек. "
private let files="Сегодня 16:50; свой файл у тебя, другой — только у собеседника. Отправка мгновенная, без сбоев. "
private let rows=[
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
private func session(_ c:SourceCopy,_ e:Episode,_ db:Store) throws -> S {
  try S(source:c,firstCondition:e.first,secondCondition:e.second,
    misunderstanding:e.wrong,samples:e.samples,in:db)
}
private func fixture(_ n:Int,grammar:Bool=false) throws -> (Store,SourceCopy,S) {
  let e=rows[n]
  let db=Store(url:FileManager.default.temporaryDirectory.appendingPathComponent("session-\(UUID()).json"),starter:[])
  let key=db.addSet(title:"Lesson",items:[
    Item(id:"i",kind:.phrase,en:e.samples[0],ru:"Материал ученика",example:e.samples[1],topic:"old",level:.b2)
  ])
  db.addGrammar(rules:[.init(id:"r",title:"Правило",summary:"rule",examples:e.samples)],
    drills:[.init(id:"d",ruleId:"r",prompt:"prompt",options:e.samples,
      answer:e.samples[0],explain:"explain",full:"full")])
  let c=try capture(grammar ? .grammar(ruleID:"r",drillID:"d",using:[.prompt]) :
    .items(set:key,ids:["i"],using:[.en,.example]),in:db)
  return (db,c,try session(c,e,db))
}
private func only(_ s:S,_ text:String) {
  guard case .condition(let shown)=s.presentation else {
    Issue.record("Condition"); return
  }
  #expect(shown==text)
}
@discardableResult
private func answer(_ s:inout S,_ text:String,_ check:C) throws -> UUID {
  let stage=try #require(s.stage); let sent=s.submit(text,at:stage); let id=try #require(sent)
  let applied=s.apply(check,to:id); #expect(applied)
  return id
}
private func enc<T:Encodable>(_ value:T) throws -> Data {
  let e=JSONEncoder(); e.outputFormatting=[.sortedKeys]
  return try e.encode(value)
}

private func snap(_ c:SourceCopy) throws -> [Data] {
  try [enc(c.items),enc(c.rule),enc(c.drill)]
}

@Test(arguments:[0,1])
func meaningChallengeSessionEpisodes(_ n:Int) throws {
  let (db,c,base)=try fixture(n); let e=rows[n]
  var s=base
  #expect(s.stage==nil&&s.presentation==nil&&s.attempts.isEmpty); let early=s.submit("early",at:.first)
  let earlyCheck=s.apply(yes,to:UUID()); #expect(early==nil && !earlyCheck); try s.start(in:db)
  only(s,e.first)
  try answer(&s,e.samples[0],yes); #expect(s.stage == .second&&s.answers.count==1)
  only(s,e.second)
  try answer(&s,e.samples[1],correct)
  guard case .correction(let shown)=s.presentation else { Issue.record("Misunderstanding"); return }
  #expect(shown==e.wrong&&s.stage == .correction); let saved=s.answers; try s.start(in:db)
  #expect(s.answers==saved&&s.stage == .correction); let fix=n==0 ? "I left at 8:30 and arrived at 9:10 yesterday." :
    "No. Could you send my file to me now? Could I send your file to you at 4:55?"
  try answer(&s,fix,wrong)
  guard case .review(let frozen,let samples)=s.presentation else { Issue.record("Review"); return }
  #expect(samples==e.samples&&s.stage == .review); #expect(try snap(frozen)==snap(c)); #expect(s.answers==saved)
  #expect(s.attempts.map(\.text)==[e.samples[0],e.samples[1],fix]); #expect(s.answers[0].check==yes)
  #expect(s.attempts.last?.check==wrong)
}

@Test(arguments:[0,1,2],[""," \t\n","No","Это неверно"])
func meaningChallengeSessionNonContent(_ step:Int,_ text:String) throws {
  let (db,_,base)=try fixture(0)
  var s=base
  try s.start(in:db)
  for i in 0..<step { try answer(&s,rows[0].samples[i],yes) }
  let before=try #require(s.stage); let saved=s.answers; try answer(&s,text,empty)
  #expect(s.stage==before&&s.answers==saved); #expect(s.attempts.last?.text==text); #expect(s.attempts.last?.check==empty)
  switch step {
  case 0:only(s,rows[0].first)
  case 1:only(s,rows[0].second)
  default:
    guard case .correction(let shown)=s.presentation else { Issue.record("Samples"); return }
    #expect(shown==rows[0].wrong)
  }
}

@Test func meaningChallengeSessionOrder() throws {
  let (db,_,base)=try fixture(1)
  var s=base
  try s.start(in:db); let id=try answer(&s,phrase,.init(content:nil))
  only(s,rows[1].first)
  let history=s.attempts; let blocked=s.submit("repeat",at:.first); let alien=s.apply(yes,to:UUID())
  #expect(blocked==nil && !alien&&s.attempts==history); let accepted=s.apply(.init(content:true,grammar:true),to:id)
  #expect(accepted&&s.stage == .second); let duplicate=s.submit("repeat",at:.second,id:id)
  let stale=s.submit("late",at:.first); #expect(duplicate==nil&&stale==nil); let next=s.submit(rows[1].samples[1],at:.second)
  let nextID=try #require(next); let pending=s.attempts[1]; let late=s.apply(.init(content:nil,meaning:false),to:id)
  #expect(late&&s.stage == .second&&s.attempts[1]==pending)
  #expect(s.answers[0].check == .init(content:true,meaning:false,grammar:true)); let second=s.apply(yes,to:nextID)
  #expect(second&&s.stage == .correction); #expect(s.answers.map(\.text)==[phrase,rows[1].samples[1]])
}

@Test(arguments:["item","rule","drill","set"],[false,true])
func meaningChallengeSessionSource(_ kind:String,_ deletion:Bool) throws {
  let (db,c,base)=try fixture(0,grammar:kind=="rule"||kind=="drill")
  let items=db.items,rules=db.rules,drills=db.drills,sets=db.profile.customSets
  var s=base
  switch kind {
  case "item":
    if deletion { db.items=[] } else { db.items[0].ru="Изменено" }
  case "rule":
    if deletion { db.rules=[] } else { db.rules[0].title="Изменено" }
  case "drill":
    if deletion { db.drills=[] } else { db.drills[0].explain="changed" }
  default:db.profile.customSets=[:]
  }
  #expect(throws:SourceError.self) { _=try session(c,rows[0],db) }
  #expect(throws:SourceError.self) { try s.start(in:db) }
  #expect(s.stage==nil&&s.presentation==nil&&s.attempts.isEmpty)
  db.items=items; db.rules=rules; db.drills=drills; db.profile.customSets=sets
  try s.start(in:db)
  for text in rows[0].samples { try answer(&s,text,yes) }
  guard case .review(let frozen,_)=s.presentation else { Issue.record("Review"); return }
  #expect(try snap(frozen)==snap(c))
}
