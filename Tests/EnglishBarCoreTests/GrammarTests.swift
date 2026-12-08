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

@Test func grammarQuizDefersAfterThreeCorrectUntilDue() throws {
    let store = Store(url: FileManager.default.temporaryDirectory
        .appendingPathComponent("eb-\(UUID().uuidString)/s.json"), starter: [])
    let parsed = Grammar.parse(sample)
    let drill = try #require(parsed.drills.first)
    store.addGrammar(rules: parsed.rules, drills: [drill])
    let builder = QuizBuilder(store: store)
    let tutor = Tutor(store: store)
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    for _ in 0..<3 {
        tutor.record(itemId: drill.id, correct: true, skill: "grammar", now: now)
    }
    let memory = try #require(store.memory[drill.id])
    #expect(builder.grammarQuiz(ruleId: drill.ruleId, count: 1, now: now).isEmpty)
    #expect(builder.quiz(scope: .learned, count: 1, now: now).isEmpty)
    #expect(builder.grammarQuiz(ruleId: drill.ruleId, count: 1, now: memory.due).map(\.item.id) == [drill.id])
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

@Test func findMistakeRevealShowsCorrection() {
    let store = Store(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json"))
    let d = Drill(id: "d:1", ruleId: "r:so", prompt: "Найди ошибку: «Anna has finished her part, and so did Mark.»", options: ["so did", "her part", "has finished", "ошибки нет"], answer: "so did", explain: "", full: "Anna has finished her part, and so has Mark.")
    let q = QuizBuilder(store: store).grammarQuestion(d)
    #expect(QuizBuilder.reveal(q) == "Ошибка в «so did». Верно: Anna has finished her part, and so has Mark.")
}

@Test func drillsWithBrokenOptionsAreDropped() {
    let raw = #"{"drills":[{"rule":"a","prompt":"p1","options":["x","y","w"],"answer":"z"},{"rule":"a","prompt":"p2","options":["x","X","w"],"answer":"x"},{"rule":"a","prompt":"p3","options":["x","y","w"],"answer":"x"}]}"#
    #expect(Grammar.parse(raw).drills.map(\.prompt) == ["p3"])
}

@Test func drillsWithTwoOptionsAreDropped() {
    let raw = #"{"drills":[{"rule":"a","prompt":"p1","options":["x","y"],"answer":"x"}]}"#
    #expect(Grammar.parse(raw).drills.isEmpty)
}

@Test func everyStarterQuestionHasItsAnswerAmongOptions() {
    let store = Store(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json"))
    let b = QuizBuilder(store: store)
    for it in store.items {
        for k in [QuestionKind.meaning, .listening, .reverse] {
            let q = b.question(k, for: it)
            #expect(q.options.filter { $0 == q.answer }.count == 1)
            #expect(Set(q.options.map { AnswerCheck.normalize($0) }).count == q.options.count)
        }
    }
}
