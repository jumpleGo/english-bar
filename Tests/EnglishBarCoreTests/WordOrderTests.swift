import Foundation
import Testing
@testable import EnglishBarCore

private func orderItem(_ en: String, id: String = UUID().uuidString, ru: String = "Учебный перевод", kind: ItemKind = .phrase) -> Item {
    Item(id: id, kind: kind, en: en, ru: ru, example: "", topic: "lesson", level: .b1)
}

private func orderStore(_ items: [Item], title: String = "Материалы урока") -> Store {
    let store = Store(
        url: FileManager.default.temporaryDirectory
            .appendingPathComponent("eb-word-order-\(UUID().uuidString)/store.json"),
        starter: []
    )
    if !items.isEmpty { store.addSet(title: title, items: items) }
    return store
}

private func orderQuestion(_ en: String) throws -> Question {
    try #require(QuizBuilder(store: orderStore([orderItem(en)])).wordOrderQuiz().first)
}

@Test func wordOrderSeriesIsShortUniqueAndOnlyBuild() {
    var items = (1...14).map { orderItem("Lesson number \($0) starts today") }
    items.append(orderItem("lesson number 1 starts today!"))
    let store = orderStore(items)
    let all = QuizBuilder(store: store).wordOrderQuiz(count: 100)
    #expect(all.count == 14)
    let qs = QuizBuilder(store: store).wordOrderQuiz()
    #expect(qs.count == 10)
    #expect(Set(qs.map(\.item.id)).count == 10)
    #expect(qs.allSatisfy { $0.kind == .build && $0.wordOrder && $0.skill == "build" })
}

@Test func wordOrderUsesOnlyLearnerMaterials() {
    let store = orderStore([orderItem("We cook dinner together")])
    var builtin = orderItem("They travel every summer")
    builtin.topic = "builtin"
    store.add([builtin])
    store.addSet(title: "Фокус от тренера", items: [orderItem("She reads before bed")])
    #expect(QuizBuilder(store: store).wordOrderQuiz().map(\.item.en) == ["We cook dinner together"])
}

@Test func wordOrderNeedsThreeWords() {
    let store = orderStore([orderItem("Good morning"), orderItem("Wait — here"), orderItem("Birds can fly")])
    #expect(QuizBuilder(store: store).wordOrderQuiz().map(\.item.en) == ["Birds can fly"])
}

@Test func wordOrderEmptySetGivesEmptySeriesAndHint() {
    for items in [[], [orderItem("Good morning")]] {
        let builder = QuizBuilder(store: orderStore(items))
        #expect(builder.wordOrderQuiz().isEmpty)
        #expect(builder.wordOrderEmptyText().contains("Добавьте в материалы предложения от трёх слов"))
    }
}

@Test func wordOrderRestingSentencesHaveTheirOwnHint() throws {
    let store = orderStore([orderItem("Birds can fly")])
    let id = try #require(store.items.first?.id), now = Date()
    var memory = Memory.new(now: now)
    memory.reps = 3
    memory.due = now.addingTimeInterval(86400)
    store.memory[id] = memory
    let builder = QuizBuilder(store: store)
    #expect(builder.wordOrderQuiz(now: now).isEmpty)
    #expect(builder.wordOrderEmptyText().contains("уже повторены"))
    #expect(builder.wordOrderQuiz(now: now.addingTimeInterval(86401)).count == 1)
}

@Test func wordOrderTilesAreExactlySentenceWords() throws {
    var item = orderItem("Well, I'm reading\n“old” books!")
    item.traps = ["I was writing new letters"]
    let store = orderStore([item, orderItem("Another king is singing")])
    let q = try #require(QuizBuilder(store: store).wordOrderQuiz().first { $0.item.en.hasPrefix("Well") })
    #expect(q.options.sorted() == ["I'm", "books", "old", "reading", "well"])
    #expect(q.options.count == q.buildLength)
    #expect(q.buildIsCorrect("well I'm reading old books"))
}

@Test func wordOrderEqualWordsAreInterchangeable() throws {
    let q = try orderQuestion("The cat saw the dog")
    let same = q.options.indices.filter { q.options[$0] == "the" }
    #expect(same.count == 2)
    let cat = try #require(q.options.firstIndex(of: "cat")), saw = try #require(q.options.firstIndex(of: "saw"))
    let dog = try #require(q.options.firstIndex(of: "dog"))
    for order in [[same[0], cat, saw, same[1], dog], [same[1], cat, saw, same[0], dog]] {
        #expect(q.buildIsCorrect(order.map { q.options[$0] }.joined(separator: " ")))
    }
}

@Test func wordOrderSwappedDifferentWordsAreWrong() throws {
    let q = try orderQuestion("The cat saw the dog")
    #expect(!q.buildIsCorrect("the dog saw the cat"))
    // Слова, которые различает только апостроф
    let close = try orderQuestion("We're where we were")
    #expect(close.buildIsCorrect("we’re where we were"))
    #expect(!close.buildIsCorrect("were where we we're"))
}

@Test func wordOrderNeverStartsSolved() {
    // У палиндрома разворот совпадает с исходным порядком
    for tiles in [["home", "sweet", "home"], ["birds", "can", "fly"]] {
        for _ in 0..<200 {
            let out = QuizBuilder.wordOrderShuffle(tiles)
            #expect(out != tiles)
            #expect(out.sorted() == tiles.sorted())
        }
    }
    #expect(QuizBuilder.wordOrderShuffle(["go", "go", "go"]) == ["go", "go", "go"])
}

@Test func wordOrderShowsTranslationAndLearnerOrder() throws {
    let store = orderStore([orderItem("Birds can fly.", ru: "Птицы умеют летать.")])
    let builder = QuizBuilder(store: store)
    let q = try #require(builder.wordOrderQuiz().first)
    #expect(q.prompt == "Птицы умеют летать.")
    #expect(QuizBuilder.reveal(q) == "Правильно: Birds can fly.")
    #expect(builder.retryQuestion(for: q) == nil)
}

@Test func wordOrderLeavesOrdinaryBuildAsIs() throws {
    var item = orderItem("The meeting starts at noon")
    item.traps = ["The meetings started at noon"]
    let builder = QuizBuilder(store: orderStore([item]))
    let q = try #require(builder.buildQuestion())
    #expect(!q.wordOrder)
    #expect(q.options.count == q.buildLength + 2)
    #expect(q.buildIsCorrect("the meeting starts at noon"))
    #expect(builder.retryQuestion(for: q)?.kind == .typing)
}
