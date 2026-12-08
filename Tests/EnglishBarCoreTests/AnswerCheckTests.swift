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

@Test func typedIgnoresArticlesAndContractions() {
    #expect(AnswerCheck.typed("I need car", expected: "I need a car.").ok)
    #expect(AnswerCheck.typed("i do not know", expected: "I don't know").ok)
    #expect(AnswerCheck.typed("I don't know", expected: "I do not know").ok)
    #expect(!AnswerCheck.typed("I know", expected: "I don't know").ok)
}

@Test func quizAlwaysHasTypingShare() {
    let s = Store(url: FileManager.default.temporaryDirectory.appendingPathComponent("eb-\(UUID().uuidString)/s.json"))
    let t = Tutor(store: s)
    for it in s.items.prefix(30) { t.record(itemId: it.id, correct: true, skill: "meaning") }
    for voice in [false, true] {
        var b = QuizBuilder(store: s)
        b.speakingEnabled = false
        b.phoneVoice = voice
        let qs = b.quiz(scope: .learned, count: 8).filter { $0.kind != .grammar }
        let typing = qs.filter { $0.kind == .typing }
        #expect(typing.count >= 1)
        #expect(typing.count >= Int((Double(qs.count) * QuizBuilder.typingShare).rounded()))
        #expect(typing.allSatisfy { $0.prompt == $0.item.ru && $0.answer == $0.item.en })
    }
}

@Test func confusableWordsAreNotTypos() {
    #expect(!AnswerCheck.typed("I went it", expected: "I want it").ok)
    #expect(!AnswerCheck.typed("they walks", expected: "they walk").ok)
    #expect(!AnswerCheck.typed("bigger then me", expected: "bigger than me").ok)
    let r = AnswerCheck.typed("I'm runing late", expected: "I'm running late.")
    #expect(r.ok && r.typo)
}

@Test func missingArticleIsSlipAndRed() {
    let r = AnswerCheck.typed("I need car", expected: "I need a car")
    #expect(r.ok)
    #expect(r.articleSlip)
    #expect(r.words.first { $0.word == "a" }?.ok == false)
    let rest = r.words.filter { $0.word != "a" }
    #expect(rest.allSatisfy { $0.ok })
    #expect(!AnswerCheck.typed("I need a car", expected: "I need a car").articleSlip)
}
