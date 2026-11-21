import Foundation
import Testing
@testable import EnglishBarCore

private func store() -> Store {
    Store(url: FileManager.default.temporaryDirectory.appendingPathComponent("eb-\(UUID().uuidString)/s.json"))
}

@Test func trapsBecomeOptions() {
    let qb = QuizBuilder(store: store())
    let o = qb.options(correct: "I'm running late", traps: ["I was running late", "I'm run late", "I'm running later"], from: ["A", "B", "C", "D"])
    #expect(Set(o) == ["I'm running late", "I was running late", "I'm run late", "I'm running later"])
}

@Test func badTrapsAreDroppedAndRefilled() {
    let qb = QuizBuilder(store: store())
    let o = qb.options(correct: "I'm running late", traps: ["I'm running late", "I was late", "I was late"], from: ["I'm running out", "See you tomorrow"])
    #expect(o.count == 4)
    #expect(Set(o).count == 4)
    #expect(o.contains("I was late"))
}

@Test func withoutTrapsNearestWordsWin() {
    let qb = QuizBuilder(store: store())
    let pool = ["I'm running out", "See you tomorrow", "Nice weather", "Big dog barks", "Call me back", "No way", "Where is it", "Good night", "Thank you"]
    let o = qb.options(correct: "I'm running late", traps: nil, from: pool)
    #expect(o.contains("I'm running out"))
}

@Test func trapsApplyFromClaude() {
    let s = store()
    s.items = [Item(id: "x1", kind: .phrase, en: "I'm late", ru: "Я опаздываю", example: "", topic: "t", level: .b1)]
    let raw = #"[{"id":"x1","traps":["I was late","I'm later","I'm lately"],"trapsRu":["Я опоздал","Я позже","Я недавно"]}]"#
    #expect(Explainer.applyTraps(raw, to: s) == 1)
    #expect(s.items[0].traps?.count == 3)
    #expect(s.items[0].trapsRu?.first == "Я опоздал")
}
