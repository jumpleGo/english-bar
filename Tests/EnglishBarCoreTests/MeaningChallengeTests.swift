import Foundation
import Testing
@testable import EnglishBarCore

private func mc() -> (Store, String) {
  let s = Store(url: FileManager.default.temporaryDirectory.appendingPathComponent("mc-\(UUID())/s.json"), starter: [])
  var i = Item(id: "i", kind: .phrase, en: "café", ru: "ru", example: "ex", topic: "old", level: .b2, tr: "tr", lit: "lit", exRu: "exRu")
  i.traps = ["a","b"]; i.trapsRu = ["c","d"]; i.trapsV = 2
  let k = s.addSet(title: "M", items: [i])
  s.addGrammar(rules: [.init(id: "r", title: "t", summary: "s", examples: ["a","b"])], drills: [.init(id: "d", ruleId: "r", prompt: "p", options: ["a","b"], answer: "a", explain: "e", full: "f", ru: "ru", how: "how")])
  return (s,k)
}
private func take(_ s: Store, _ k: String, _ kind: String = "i", _ fields: [String] = []) throws -> SourceCopy {
  try capture(kind == "i" ? .items(set:k,ids:["i"],using:fields.compactMap(ItemText.init)) : .grammar(ruleID:"r",drillID:"d",using:fields.compactMap(DrillText.init)),in:s)
}
private func enc<T: Encodable>(_ v: T) throws -> Data {
  let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]; return try e.encode(v)
}
private func state(_ s: Store) throws -> Data {
  try JSONSerialization.data(withJSONObject: JSONSerialization.jsonObject(with: #require(s.exportData())), options: [.sortedKeys])
}
private func bad(_ s: Store, _ id: String, _ run: () throws -> Void) throws {
  let b = try state(s)
  do { try run(); Issue.record("Expected refusal: \(id)") }
  catch let e as SourceError { #expect(e.record == id); #expect(!e.reason.isEmpty) }
  #expect(try state(s) == b)
}
private func rec(_ s: Store, _ kind: String) throws -> Data {
  try kind == "i" ? enc(s.items[0]) : kind == "r" ? enc(s.rules[0]) : enc(s.drills[0])
}
private func edit(_ s: Store, _ kind: String, _ field: String, _ value: Any) throws {
  var o = try JSONSerialization.jsonObject(with: rec(s,kind)) as! [String:Any]; o[field] = value
  let d = try JSONSerialization.data(withJSONObject:o), decoder = JSONDecoder()
  switch kind {
  case "i": s.items[0] = try decoder.decode(Item.self,from:d)
  case "r": s.rules[0] = try decoder.decode(GrammarRule.self,from:d)
  default: s.drills[0] = try decoder.decode(Drill.self,from:d)
  }
}
private func frozen(_ c: SourceCopy) throws -> [Data] { try [enc(c.items),enc(c.rule),enc(c.drill)] }
@Test func meaningChallengeSetSelectionDuplicatesItemLink() throws {
  let (s,k) = mc(); #expect(try take(s,k).items.count == 1)
  s.profile.enabledSets.remove(k); _ = try take(s,k)
  try bad(s,k) { _ = try capture(.items(set:k,ids:[],using:[]),in:s) }
  try bad(s,"i") { _ = try capture(.items(set:k,ids:["i","i"],using:[.en,.example]),in:s) }
  s.items[0].topic = s.addSet(title:"Other",items:[])
  try bad(s,"i") { _ = try take(s,k) }
  for key in [Content.topicTitles.keys.first!,"M",k] {
    s.profile.customSets = [:]; s.profile.enabledSets.insert(key); s.items[0].topic = key
    try bad(s,key) { _ = try take(s,key) }
  }
}
@Test(arguments: ["i","r","d"], [0,1,2])
func meaningChallengeItemCountRuleCountDrillCount(_ kind: String, _ n: Int) throws {
  let (s,k) = mc()
  switch kind {
  case "i": s.items = Array(repeating:s.items[0],count:n)
  case "r": s.rules = Array(repeating:s.rules[0],count:n)
  default: s.drills = Array(repeating:s.drills[0],count:n)
  }
  if n == 1 {
    var d = s.drills[0]; d.id = "other"; s.addGrammar(rules:[],drills:[d])
    _ = try take(s,k,kind)
  } else { try bad(s,kind) { _ = try take(s,k,kind) } }
}
@Test(arguments: ["i","d"])
func meaningChallengeTexts(_ kind: String) throws {
  let fields = kind == "i" ? ItemText.allCases.map(\.rawValue) : DrillText.allCases.map(\.rawValue)
  for f in fields {
    var values: [Any] = [""," \t\n\u{00a0}\u{2003}"]
    if ["traps","trapsRu","options"].contains(f) { values = [[""],[" \n"],[]] }
    if ["tr","lit","exRu","traps","trapsRu","ru","how"].contains(f) && !(kind == "i" && f == "ru") { values.append(NSNull()) }
    for v in values {
      let (s,k) = mc(); try edit(s,kind,f,v)
      try bad(s,kind) { _ = try take(s,k,kind,[f]) }
      _ = try take(s,k,kind)
    }
  }
}
@Test func meaningChallengeSummaryDrillLink() throws {
  for text in [""," \n\u{00a0}"] {
    let (s,k) = mc(); s.rules[0].summary = text
    try bad(s,"r") { _ = try take(s,k,"r") }
  }
  let (s,k) = mc(); s.drills[0].ruleId = "other"
  try bad(s,"d") { _ = try take(s,k,"d") }
}
@Test func meaningChallengeFullCopyRecheckReadOnly() throws {
  let (s,k) = mc(); let b = try state(s)
  let c = try take(s,k,"i",ItemText.allCases.map(\.rawValue))
  let g = try take(s,k,"d",DrillText.allCases.map(\.rawValue))
  #expect(try enc(c.items) == enc(s.items)); #expect(c.items[0].topic == k)
  #expect(try enc(g.rule) == enc(s.rules[0])); #expect(try enc(g.drill) == enc(s.drills[0]))
  #expect(g.drill?.ruleId == g.rule?.id)
  try c.recheck(in:s); try g.recheck(in:s)
  #expect(try state(s) == b)
}
@Test(arguments: ["key","i","r","d"])
func meaningChallengeDeletedFrozen(_ kind: String) throws {
  let (s,k) = mc(); let c = try take(s,k,kind == "key" ? "i" : kind)
  let old = try frozen(c)
  try c.recheck(in:s)
  switch kind {
  case "key": s.profile.customSets.removeValue(forKey:k)
  case "i": s.items = []; case "r": s.rules = []; default: s.drills = []
  }
  try bad(s,kind == "key" ? k : kind) { try c.recheck(in:s) }
  #expect(try frozen(c) == old)
}
@Test(arguments: ["i","r","d"])
func meaningChallengeChangedRelinked(_ kind: String) throws {
  let (base,_) = mc(); let obj = try JSONSerialization.jsonObject(with:rec(base,kind)) as! [String:Any]
  for (f,v) in obj where f != "id" {
    let (s,k) = mc(); let c = try take(s,k,kind)
    try edit(s,kind,f,f == "kind" ? "word" : f == "level" ? "c1" : v is [String] ? ["b","a"] : v is String ? "changed " : 3)
    try bad(s,kind) { try c.recheck(in:s) }
  }
  for text in ["café ","cafe\u{0301}"," \n"] {
    let (s,k) = mc(); let c = try take(s,k,"i",["en"])
    s.items[0].en = text; try bad(s,"i") { try c.recheck(in:s) }
  }
}
