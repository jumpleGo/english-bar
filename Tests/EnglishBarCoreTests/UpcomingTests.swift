import Foundation
import Testing
@testable import EnglishBarCore

@Test func upcomingDefersAfterThreeCorrectUntilDue() throws {
    let item = Item(id: "review", kind: .word, en: "screen", ru: "экран", example: "", topic: "lesson", level: .b1)
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("eb-upcoming-\(UUID().uuidString)/store.json")
    let store = Store(url: url, starter: [item])
    let tutor = Tutor(store: store)
    let builder = QuizBuilder(store: store)
    let now = Date(timeIntervalSince1970: 1_700_000_000)

    for _ in 0..<2 { tutor.record(itemId: item.id, correct: false, skill: "typing", now: now) }
    for _ in 0..<2 { tutor.record(itemId: item.id, correct: true, skill: "typing", now: now) }
    #expect(store.memory[item.id]?.reps == 2)
    #expect(builder.upcoming(count: 1, now: now).map(\.id) == [item.id])

    tutor.record(itemId: item.id, correct: true, skill: "typing", now: now)
    let memory = try #require(store.memory[item.id])
    let beforeDue = memory.due.addingTimeInterval(-1)
    #expect(memory.reps == 3)
    #expect(tutor.learned(now: beforeDue).map(\.id) == [item.id])
    #expect(builder.upcoming(count: 1, now: beforeDue).isEmpty)
    #expect(builder.upcoming(count: 1, now: memory.due).map(\.id) == [item.id])

    tutor.record(itemId: item.id, correct: false, skill: "typing", now: memory.due)
    #expect(store.memory[item.id]?.reps == 0)
    #expect(builder.upcoming(count: 1, now: memory.due).map(\.id) == [item.id])
    for _ in 0..<2 { tutor.record(itemId: item.id, correct: true, skill: "typing", now: memory.due) }
    #expect(store.memory[item.id]?.reps == 2)
    #expect(builder.upcoming(count: 1, now: memory.due).map(\.id) == [item.id])
    tutor.record(itemId: item.id, correct: true, skill: "typing", now: memory.due)
    #expect(store.memory[item.id]?.reps == 3)
    #expect(builder.upcoming(count: 1, now: memory.due).isEmpty)
}
