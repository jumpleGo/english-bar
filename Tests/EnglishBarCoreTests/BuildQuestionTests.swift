import Foundation
import Testing
@testable import EnglishBarCore

private func buildExerciseStore(_ items: [Item]) -> Store {
    let store = Store(
        url: FileManager.default.temporaryDirectory
            .appendingPathComponent("eb-build-question-\(UUID().uuidString)/store.json"),
        starter: []
    )
    store.addSet(title: "Материалы урока", items: items)
    return store
}

@Test func buildQuestionUsesLearnerPhraseAndChecksWordOrder() throws {
    let phrase = Item(
        id: "lesson:question",
        kind: .phrase,
        en: "Could you send the report again?",
        ru: "Можете ещё раз отправить отчёт?",
        example: "",
        topic: "lesson",
        level: .b1
    )
    let store = buildExerciseStore([phrase])
    let stored = try #require(store.items.first)
    let question = try #require(QuizBuilder(store: store).buildQuestion())

    #expect(question.kind == .build)
    #expect(question.item.id == stored.id)
    #expect(question.answer == phrase.en)
    #expect(question.prompt == phrase.ru)

    let words = AnswerCheck.normalize(question.answer)
    let tiles = question.options.map { AnswerCheck.normalize($0).joined() }
    #expect(Set(words).isSubset(of: Set(tiles)))
    #expect(question.options != QuizBuilder.buildWords(question.answer))
    #expect(QuizBuilder.buildMatches(words.joined(separator: " "), answer: question.answer))
    #expect(!QuizBuilder.buildMatches(words.reversed().joined(separator: " "), answer: question.answer))
}

@Test func buildQuestionIsNotInventedWithoutLearnerPhrase() {
    let store = Store(
        url: FileManager.default.temporaryDirectory
            .appendingPathComponent("eb-build-empty-\(UUID().uuidString)/store.json"),
        starter: []
    )
    let external = Item(
        id: "external:phrase",
        kind: .phrase,
        en: "Where are you going?",
        ru: "Куда ты идёшь?",
        example: "",
        topic: "builtin",
        level: .b1
    )
    store.add([external])
    #expect(QuizBuilder(store: store).buildQuestion() == nil)

    let word = Item(
        id: "lesson:word",
        kind: .word,
        en: "report",
        ru: "отчёт",
        example: "",
        topic: "lesson",
        level: .b1
    )
    store.addSet(title: "Материалы урока", items: [word])
    #expect(QuizBuilder(store: store).buildQuestion() == nil)
}
