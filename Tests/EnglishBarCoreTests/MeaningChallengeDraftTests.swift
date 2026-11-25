import Foundation
import Testing
@testable import EnglishBarCore

private typealias D = MeaningChallengeDraft
// №1152: workspaces/vera/1152/difficulty-design-1152.md; эпизоды воображаемые.
private var episodes: [[String: Any]] { [
  ["version": 1, "topic": "поездка",
   "construction": "if + present simple → will + V; if + past perfect → would have + V3; сокращения.",
   "circumstances": "поезд 09:00, дорога ровно 20 мин; до 09:00 посадка гарантирована. Без задержек.",
   "conditions": ["сегодня 08:20, можешь выехать в 08:30. Сообщи результат.",
     "вчера выехал в 08:50, прибыл в 09:10, опоздал. Сообщи, что было бы при выезде в 08:30."],
   "misunderstanding": "Вчера выехал в 08:30 и опоздал? Когда прибыл реально и когда прибыл бы при выезде в 08:30?",
   "samples": ["If I leave at 8:30 today, I will catch the train.",
     "If I had left at 8:30 yesterday, I would have caught the train.",
     "I left at 8:50 and arrived at 9:10 yesterday. If I had left at 8:30, I would have arrived at 8:50, before the train left."]],
  ["version": 1, "topic": "файлы", "construction": "can/could + подлежащее + V в вопросе, please + V.",
   "circumstances": "сегодня 16:50; свой файл у тебя, другой — только у собеседника. Отправка мгновенная, без сбоев.",
   "conditions": ["хочешь отправить ему свой файл сейчас; согласия нет. Спроси разрешение, не объявляй отправку решённой.",
     "его файл нужен тебе до 17:00. Попроси его отправить файл тебе в 16:55; сам отправить его не можешь."],
   "misunderstanding": "Сейчас я отправляю тебе твой файл, а в 16:55 ты отправишь мне мой?",
   "samples": ["Can I send you my file now?", "Can you send me your file at 4:55?",
     "No. Can I send you my file now? Please send me your file at 4:55."]]
] }
private func fixture(_ grammar: Bool = false) throws -> (Store, SourceCopy) {
  let s = Store(url: FileManager.default.temporaryDirectory.appendingPathComponent("draft-\(UUID()).json"), starter: [])
  let key = s.addSet(title: "Lesson", items: [
    Item(id: "i", kind: .phrase, en: "  Original\n", ru: "Материал", example: "", topic: "old", level: .b2)])
  s.addGrammar(rules: [.init(id: "r", title: "Rule", summary: "  summary\n", examples: ["example"])],
    drills: [.init(id: "d", ruleId: "r", prompt: "prompt", options: ["option"], answer: "answer", explain: "explain", full: "full")])
  Tutor(store: s).record(itemId: "i", correct: true)
  return (s, try capture(grammar ? .grammar(ruleID: "r", drillID: "d", using: [.prompt]) :
    .items(set: key, ids: ["i"], using: [.en]), in: s))
}
private func json(_ o: [String: Any]) throws -> String {
  String(decoding: try JSONSerialization.data(withJSONObject: o), as: UTF8.self)
}
private func frozen(_ c: SourceCopy) throws -> [Data] {
  let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
  return try [e.encode(c.items), e.encode(c.rule), e.encode(c.drill)]
}
private func state(_ s: Store) throws -> NSDictionary {
  try JSONSerialization.jsonObject(with: #require(s.exportData())) as! NSDictionary
}
private func reject(_ text: String, _ reason: String) throws {
  let (s, c) = try fixture()
  let before = try state(s), copy = try frozen(c)
  do { _ = try D.parse(text, source: c, in: s); Issue.record("Expected refusal") }
  catch let e as MeaningChallengeDraftError { #expect(e.reason.hasPrefix(reason)) }
  #expect(try state(s) == before); #expect(try frozen(c) == copy)
}
@Test(arguments: [0, 1], [false, true])
func meaningChallengeDraftEpisodes(_ n: Int, _ grammar: Bool) throws {
  let (s, c) = try fixture(grammar), o = episodes[n]
  let before = try state(s), copy = try frozen(c)
  let d = try D.parse(json(o), source: c, in: s)
  #expect(d.status == .unapproved && d.version == 1)
  #expect(d.topic == o["topic"] as? String && d.construction == o["construction"] as? String)
  #expect(d.circumstances == o["circumstances"] as? String && d.misunderstanding == o["misunderstanding"] as? String)
  #expect(d.conditions == o["conditions"] as? [String] && d.samples == o["samples"] as? [String])
  #expect(try frozen(d.source) == copy); #expect(try state(s) == before)
}
@Test(arguments: [1, 2, 3], [2, 3, 4])
func meaningChallengeDraftCounts(_ conditions: Int, _ samples: Int) throws {
  var o = episodes[0]
  o["conditions"] = Array(repeating: "условие", count: conditions)
  o["samples"] = Array(repeating: "sample", count: samples)
  if conditions == 2 && samples == 3 {
    let (s, c) = try fixture()
    #expect(try D.parse(json(o), source: c, in: s).status == .unapproved)
  } else { try reject(json(o), conditions != 2 ? "expected exactly 2 conditions" : "expected exactly 3 samples") }
}
@Test func meaningChallengeDraftMalformedFields() throws {
  for text in ["", "{", "[]", "null", "{\"version\":1} trailing", "```json\n{}\n```"] {
    try reject(text, "invalid JSON object")
  }
  for key in episodes[0].keys {
    var o = episodes[0]; o.removeValue(forKey: key); try reject(json(o), "missing field:")
    for value: Any in [NSNull(), true, 1.5, ["x": 1],
      key == "version" || key == "conditions" || key == "samples" ? "bad" : []] {
      o = episodes[0]; o[key] = value; try reject(json(o), "invalid field type")
    }
  }
  for key in ["conditions", "samples"] {
    let texts = episodes[0][key] as! [String]
    for i in texts.indices {
      for value: Any in [NSNull(), true, 1, [], ["x": 1]] {
        var o = episodes[0], changed: [Any] = texts
        changed[i] = value; o[key] = changed
        try reject(json(o), "invalid field type")
      }
    }
  }
  for value: Any in [0, 2, -1] {
    var o = episodes[0]; o["version"] = value; try reject(json(o), "unsupported version")
  }
  for key in ["approved", "status", "source", "extra"] {
    var o = episodes[0]; o[key] = true; try reject(json(o), "unknown field:")
  }
}
@Test func meaningChallengeDraftBlankAndLiteralText() throws {
  for key in ["topic", "construction", "circumstances", "misunderstanding", "conditions", "samples"] {
    for text in ["", " \t\n\u{00a0}\u{2003}"] {
      var o = episodes[0]
      if let a = o[key] as? [String] {
        for i in a.indices {
          var changed = a; changed[i] = text; o[key] = changed
          try reject(json(o), "blank text")
        }
      } else { o[key] = text; try reject(json(o), "blank text") }
    }
  }
  var o = episodes[0]
  for key in ["topic", "construction", "circumstances", "misunderstanding"] { o[key] = " \t café\n " }
  o["conditions"] = ["  A\n", "\tB "]; o["samples"] = [" A ", " B ", " C "]
  let (s, c) = try fixture(), d = try D.parse(json(o), source: c, in: s)
  #expect(d.topic == " \t café\n " && d.construction == d.topic && d.circumstances == d.topic && d.misunderstanding == d.topic)
  #expect(d.conditions == ["  A\n", "\tB "] && d.samples == [" A ", " B ", " C "])
}
@Test(arguments: ["item", "rule", "drill", "set"], [false, true])
func meaningChallengeDraftSource(_ kind: String, _ deletion: Bool) throws {
  let (s, c) = try fixture(kind == "rule" || kind == "drill"), copy = try frozen(c)
  switch kind {
  case "item": if deletion { s.items = [] } else { s.items[0].ru = "changed" }
  case "rule": if deletion { s.rules = [] } else { s.rules[0].title = "changed" }
  case "drill": if deletion { s.drills = [] } else { s.drills[0].explain = "changed" }
  default: s.profile.customSets = [:]
  }
  let before = try state(s)
  #expect(throws: SourceError.self) { _ = try D.parse(json(episodes[0]), source: c, in: s) }
  #expect(try frozen(c) == copy); #expect(try state(s) == before)
}

@Test func meaningChallengeDraftTrailingComma() throws {
  // №1261: эпизод поездки, отказ 621c8db.
  let bad = [
    #"{"version":1,"topic":"train","construction":"if","circumstances":"road 20m; train 09:00","conditions":["today: leave 08:30","yesterday: left 08:50"],"misunderstanding":"left 08:30?","samples":["I will catch it.","I would have caught it.","I left at 08:50."],}"#,
    #"{"version":1,"topic":"train","construction":"if","circumstances":"road 20m; train 09:00","conditions":["today: leave 08:30","yesterday: left 08:50",],"misunderstanding":"left 08:30?","samples":["I will catch it.","I would have caught it.","I left at 08:50."]}"#,
    #"{"version":1,"topic":"train","construction":"if","circumstances":"road 20m; train 09:00","conditions":["today: leave 08:30","yesterday: left 08:50"],"misunderstanding":"left 08:30?","samples":["I will catch it.","I would have caught it.","I left at 08:50.",]}"#
  ]
  for text in bad { try reject(text, "invalid JSON object") }
  for episode in episodes {
    let (s, c) = try fixture(), before = try state(s), copy = try frozen(c)
    for n in 0...3 {
      var o = episode
      let literal = " \tРусский ,} ,] \" \\\",} \\\\\",] \\\\\\\",} \n " + String(repeating: "\\", count: n)
      o["topic"] = literal
      let text = try json(o), d = try D.parse(text, source: c, in: s)
      #expect(d.status == .unapproved && d.topic == literal)
      #expect(try frozen(d.source) == copy && state(s) == before)
      for whitespace in ["", " ", "\t", "\n", " \t\r\n"] {
        try reject(String(text.dropLast()) + "," + whitespace + "}", "invalid JSON object")
        for key in ["conditions", "samples"] {
          let array = String(decoding: try JSONSerialization.data(withJSONObject: o[key]!), as: UTF8.self)
          try reject(text.replacingOccurrences(of: array, with: String(array.dropLast()) + "," + whitespace + "]"), "invalid JSON object")
        }
      }
    }
  }
}

// №1261: сохранённые входы вставлены буквально, без сериализации повторов.
private let control1261 = #"{"version":1,"topic":"train","construction":"if","circumstances":"road 20m; train 09:00","conditions":["today: leave 08:30","yesterday: left 08:50"],"misunderstanding":"left 08:30?","samples":["I will catch it.","I would have caught it.","I left at 08:50."]}"#
private func refuse1261(_ text: String) throws {
  let (s, c) = try fixture(), before = try state(s), copy = try frozen(c)
  #expect(throws: MeaningChallengeDraftError.self) { _ = try D.parse(text, source: c, in: s) }
  #expect(try state(s) == before && frozen(c) == copy)
}
@Test(arguments: [
  #"{"version":1.0000000000000001,"topic":"train","construction":"if","circumstances":"road 20m; train 09:00","conditions":["today: leave 08:30","yesterday: left 08:50"],"misunderstanding":"left 08:30?","samples":["I will catch it.","I would have caught it.","I left at 08:50."]}"#,
  #"{"version":1,"version":2,"topic":"train","construction":"if","circumstances":"road 20m; train 09:00","conditions":["today: leave 08:30","yesterday: left 08:50"],"misunderstanding":"left 08:30?","samples":["I will catch it.","I would have caught it.","I left at 08:50."]}"#,
  #"{"version":2,"version":1,"topic":"train","construction":"if","circumstances":"road 20m; train 09:00","conditions":["today: leave 08:30","yesterday: left 08:50"],"misunderstanding":"left 08:30?","samples":["I will catch it.","I would have caught it.","I left at 08:50."]}"#,
  #"{"version":1,"topic":"train","topic":null,"construction":"if","circumstances":"road 20m; train 09:00","conditions":["today: leave 08:30","yesterday: left 08:50"],"misunderstanding":"left 08:30?","samples":["I will catch it.","I would have caught it.","I left at 08:50."]}"#,
  #"{"version":1,"topic":null,"topic":"train","construction":"if","circumstances":"road 20m; train 09:00","conditions":["today: leave 08:30","yesterday: left 08:50"],"misunderstanding":"left 08:30?","samples":["I will catch it.","I would have caught it.","I left at 08:50."]}"#,
  #"{"version":1,"topic":"train","construction":"if","circumstances":"road 20m; train 09:00","conditions":["today: leave 08:30","yesterday: left 08:50"],"conditions":["today: leave 08:30"],"misunderstanding":"left 08:30?","samples":["I will catch it.","I would have caught it.","I left at 08:50."]}"#,
  #"{"version":1,"topic":"train","construction":"if","circumstances":"road 20m; train 09:00","conditions":["today: leave 08:30"],"conditions":["today: leave 08:30","yesterday: left 08:50"],"misunderstanding":"left 08:30?","samples":["I will catch it.","I would have caught it.","I left at 08:50."]}"#,
  #"{"version":1,"topic":"train","construction":"if","circumstances":"road 20m; train 09:00","conditions":["today: leave 08:30","yesterday: left 08:50"],"misunderstanding":"left 08:30?","samples":["I will catch it.","I would have caught it.","I left at 08:50."],"samples":["I will catch it.","I would have caught it."]}"#,
  #"{"version":1,"topic":"train","construction":"if","circumstances":"road 20m; train 09:00","conditions":["today: leave 08:30","yesterday: left 08:50"],"misunderstanding":"left 08:30?","samples":["I will catch it.","I would have caught it."],"samples":["I will catch it.","I would have caught it.","I left at 08:50."]}"#])
func meaningChallengeDraftAmbiguousJSON(_ text: String) throws { try refuse1261(text) }
@Test(arguments: [
  #""version":1"#, #""topic":"train""#, #""construction":"if""#,
  #""circumstances":"road 20m; train 09:00""#,
  #""conditions":["today: leave 08:30","yesterday: left 08:50"]"#,
  #""misunderstanding":"left 08:30?""#,
  #""samples":["I will catch it.","I would have caught it.","I left at 08:50."]"#
])
func meaningChallengeDraftIdenticalFields(_ field: String) throws {
  try refuse1261(control1261.replacingOccurrences(of: field, with: field + "," + field))
}
@Test func meaningChallengeDraftEscapedName() throws {
  try refuse1261(control1261.replacingOccurrences(of: #""topic":"train""#,
    with: #""topic":"train","\u0074opic":null"#))
}
@Test func meaningChallengeDraftTokenControls() throws {
  let (s, c) = try fixture(), before = try state(s), copy = try frozen(c)
  let literal = #" { "samples":["A","B","C"],"misunderstanding":"x","conditions":["a","b"],"circumstances":"c","construction":"if","\u0076ersion":1.0,"topic":" \"topic\":null, \uD83D\uDE80\\ " } "#
  for text in [control1261, literal] {
    let d = try D.parse(text, source: c, in: s)
    #expect(d.status == .unapproved && d.version == 1 && d.conditions.count == 2 && d.samples.count == 3)
    #expect(d.topic == (text == control1261 ? "train" : " \"topic\":null, 🚀\\ "))
    #expect(try frozen(d.source) == copy && state(s) == before)
  }
}

@Test(arguments: ["version", "topic", "conditions", "samples"], [false, true])
func meaningChallengeDraftUnicodeDuplicate(_ key: String, _ reverse: Bool) throws {
  let escaped = "\\u" + String(format: "%04x", key.utf8.first!) + key.dropFirst()
  let names = reverse ? [escaped, key] : [key, escaped]
  let duplicate = names.map { "\"" + $0 + "\":null" }.joined(separator: ",")
  try reject("{" + duplicate + "," + control1261.dropFirst(), "duplicate field: " + key)
}
