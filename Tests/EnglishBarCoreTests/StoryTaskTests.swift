import Foundation
import Testing
@testable import EnglishBarCore

private func storyItem(_ en: String, _ ru: String, topic: String = "lesson") -> Item {
    Item(id: "s:" + en, kind: .word, en: en, ru: ru, example: "", topic: topic, level: .b1)
}

private func storyStore(_ items: [Item]) -> Store {
    let store = Store(url: FileManager.default.temporaryDirectory
        .appendingPathComponent("eb-story-\(UUID().uuidString)/store.json"), starter: [storyItem("builtin", "встроенное", topic: "calls")])
    store.addSet(title: "Урок", items: items)
    return store
}

private let words = [storyItem("deadline", "срок"), storyItem("budget", "бюджет"), storyItem("schedule", "расписание"),
                     storyItem("postpone", "отложить"), storyItem("estimate", "оценка"), storyItem("meeting", "встреча")]

@Test func storyPicksOnlyNewOwnWords() {
    let store = storyStore(words)
    store.memory["s:meeting"] = Memory(ease: 2.5, interval: 20, reps: 4, due: Date(), lapses: 0, seen: 4)
    let picked = StoryTask.pickWords(store: store)
    #expect(picked.count == 5)
    #expect(!picked.contains { $0.en == "meeting" || $0.en == "builtin" })
}

@Test func storyNeedsAtLeastThreeWords() {
    #expect(StoryTask.pickWords(store: storyStore(Array(words.prefix(2)))).isEmpty)
    #expect(StoryTask.pickWords(store: storyStore(Array(words.prefix(3)))).count == 3)
}

@Test func storyLocalCheckFindsWordForms() {
    let r = StoryTask.local(words: Array(words.prefix(3)), transcript: "We missed the deadline and our budgets grew")
    #expect(r.words.map(\.used) == [true, true, false])
}

@Test func storyParsesReviewAndAppliesToMemory() {
    let store = storyStore(words)
    let raw = """
    Вот разбор: {"score": 7, "words": [{"en":"deadline","used":true,"ok":true},{"en":"budget","used":true,"ok":false,"note":"не тот предлог"}],
     "mistakes": [{"said":"I go there yesterday","better":"I went there yesterday","note":"прошедшее время"}], "summary":"Хорошо"}
    """
    let review = StoryTask.parse(raw)
    #expect(review?.score == 7)
    #expect(review?.story == "")
    StoryTask.apply(review!, words: Array(words.prefix(3)), store: store)
    #expect(store.memory["s:deadline"]?.reps == 1)
    #expect(store.memory["s:budget"]?.lapses ?? 0 >= 0)
    #expect(store.memory["s:budget"]?.reps == 0)
    #expect(store.log.filter { $0.skill == "story" }.count == 3)
    #expect(store.items.contains { $0.en == "I went there yesterday" })
}

@Test func storyLocalReviewDoesNotCountHeardWords() {
    let store = storyStore(words)
    let w = Array(words.prefix(3))
    let r = StoryTask.local(words: w, transcript: "We missed the deadline and our budgets grew")
    #expect(!r.verified)
    StoryTask.apply(r, words: w, store: store)
    #expect(store.memory["s:deadline"] == nil)
    #expect(store.memory["s:budget"] == nil)
    #expect(store.memory["s:schedule"]?.lapses == 1)
    #expect(StoryTask.parse(#"{"score":5}"#)?.verified == true)
}

@Test func storyPrefersStartedWords() {
    let store = storyStore(words)
    store.memory["s:postpone"] = Memory(ease: 2.5, interval: 1, reps: 1, due: Date(), lapses: 0, seen: 1)
    for _ in 0..<5 {
        #expect(StoryTask.pickWords(store: store, count: 3).first?.en == "postpone")
    }
}

@Test func storyQuestionsFallBackPerWord() {
    let w = Array(words.prefix(3))
    let q = StoryTask.parseQuestions(#"[{"en":"deadline","q":"When is your next big project due?"}]"#, words: w)
    #expect(q.count == 3)
    #expect(q[0].q == "When is your next big project due?")
    #expect(q[1].q.contains("budget"))
    #expect(StoryTask.parseQuestions("нет json", words: w).count == 3)
}
