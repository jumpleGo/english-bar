import Foundation
import Testing
@testable import EnglishBarCore

private func store() -> Store {
    Store(url: FileManager.default.temporaryDirectory.appendingPathComponent("eb-\(UUID().uuidString)/s.json"))
}

private let sample = #"""
Вот результат:
{"rules":[{"key":"present-simple","title":"Present Simple","summary":"Регулярные действия: he/she/it + -s.","examples":["She works every day."]}],
 "drills":[
  {"rule":"present-simple","prompt":"She ___ (work) every day.","options":["works","work","is working"],"answer":"works","explain":"he/she/it → -s","full":"She works every day."},
  {"rule":"present-simple","prompt":"Найдите ошибку: He go to school.","options":["He goes to school.","He going to school.","He goed to school."],"answer":"He goes to school.","explain":"he → goes","full":"He goes to school."},
  {"rule":"present-simple","prompt":"битое","options":["a"],"answer":"b"}
 ]}
"""#

@Test func grammarParseSkipsBrokenDrills() {
    let r = Grammar.parse(sample)
    #expect(r.rules.count == 1)
    #expect(r.drills.count == 2)
    #expect(r.drills.allSatisfy { $0.options.contains($0.answer) })
    #expect(r.drills[0].ruleId == r.rules[0].id)
}

@Test func grammarQuizAndMemory() {
    let s = store()
    let r = Grammar.parse(sample)
    s.addGrammar(rules: r.rules, drills: r.drills)
    let quiz = QuizBuilder(store: s).grammarQuiz(ruleId: nil, count: 5)
    #expect(quiz.count == 2)
    #expect(quiz.allSatisfy { $0.kind == .grammar && $0.options.contains($0.answer) })
    Tutor(store: s).record(itemId: quiz[0].item.id, correct: false)
    #expect(s.memory[quiz[0].item.id]?.lapses == 1)
}

@Test func grammarSurvivesSaveAndSync() throws {
    let mac = store(), phone = store()
    let r = Grammar.parse(sample)
    mac.addGrammar(rules: r.rules, drills: r.drills)
    mac.save()
    let reloaded = Store(url: mac.url)
    #expect(reloaded.rules.count == 1 && reloaded.drills.count == 2)
    phone.merge(try #require(mac.exportData()))
    #expect(phone.rules.count == 1 && phone.drills.count == 2)
    phone.merge(try #require(mac.exportData()))
    #expect(phone.drills.count == 2)
}

@Test func oldStoreWithoutGrammarLoads() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("eb-\(UUID().uuidString)/s.json")
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(#"{"items": [], "memory": {}, "profile": {"level": "b1"}}"#.utf8).write(to: url)
    let s = Store(url: url)
    #expect(s.profile.level == .b1)
    #expect(s.rules.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: url.path + ".bak"))
}
