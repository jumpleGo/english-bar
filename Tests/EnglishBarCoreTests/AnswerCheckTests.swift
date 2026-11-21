import Foundation
import Testing
@testable import EnglishBarCore

@Test func typedIgnoresCaseApostrophesPunctuation() {
    let r = AnswerCheck.typed("im running late", expected: "I’m running late.")
    #expect(r.ok)
    #expect(!r.typo)
}

@Test func typedForgivesOneTypo() {
    let r = AnswerCheck.typed("I'm runing late", expected: "I’m running late.")
    #expect(r.ok)
    #expect(r.typo)
}

@Test func typedMarksWrongWords() {
    let r = AnswerCheck.typed("I am late", expected: "I’m running late.")
    #expect(!r.ok)
    #expect(r.words.map(\.ok) == [false, false, true])
}

@Test func typedEmptyIsWrong() {
    #expect(!AnswerCheck.typed("  ", expected: "Hello").ok)
}

@Test func typingQuestionShowsRussian() {
    let s = Store(url: FileManager.default.temporaryDirectory.appendingPathComponent("eb-\(UUID().uuidString)/s.json"))
    let it = Item(id: "t1", kind: .phrase, en: "I'm late", ru: "Я опаздываю", example: "", topic: "x", level: .b1)
    let q = QuizBuilder(store: s).question(.typing, for: it)
    #expect(q.prompt == "Я опаздываю")
    #expect(q.answer == "I'm late")
    #expect(q.options.isEmpty)
}
