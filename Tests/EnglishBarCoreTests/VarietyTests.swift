import Foundation
import Testing
@testable import EnglishBarCore

// Разнообразие теста: отдых верно отвеченного, доля нового, размер по успехам, зачёт с первого раза
@Suite struct VarietyTests {
    private let now = Date(timeIntervalSince1970: 2_000_000)

    private func makeStore(_ n: Int) -> Store {
        let store = Store(url: FileManager.default.temporaryDirectory
            .appendingPathComponent("eb-variety-\(UUID().uuidString)/store.json"), starter: [])
        let items = (0..<n).map { Item(id: "v\($0)", kind: .word, en: "word\($0)", ru: "слово\($0)", example: "", topic: "lesson", level: .b1) }
        store.addSet(title: "Урок", items: items)
        return store
    }

    @Test func correctlyAnsweredRestsAndFreshComesIn() {
        let store = makeStore(30)
        let tutor = Tutor(store: store)
        let ids = store.items.prefix(10).map(\.id)
        // Десять элементов уже встречались и верно отвечены час назад
        for id in ids { tutor.record(itemId: id, correct: true, skill: "meaning", now: now.addingTimeInterval(-3600)) }
        let qs = QuizBuilder(store: store).quiz(scope: .learned, count: 8, now: now, adaptive: true)
        let asked = Set(qs.map(\.item.id))
        #expect(asked.isDisjoint(with: ids))
        #expect(!asked.isEmpty)
    }

    @Test func sizeFollowsAccuracy() {
        let store = makeStore(40)
        let b = QuizBuilder(store: store)
        #expect(b.plan(base: 8).count == 8)
        store.log = (0..<20).map { Answer(t: now, id: "v\($0)", skill: "meaning", ok: true) }
        #expect(b.plan(base: 8).count == 12)
        #expect(b.plan(base: 8).newShare == 0.5)
        store.log = (0..<20).map { Answer(t: now, id: "v\($0)", skill: "meaning", ok: $0 % 3 == 0) }
        #expect(b.plan(base: 8).count == 6)
    }

    @Test func firstTryProductionSkipsDrilling() throws {
        let store = makeStore(3)
        let tutor = Tutor(store: store)
        tutor.record(itemId: "v0", correct: true, skill: "typing", now: now)
        let m = try #require(store.memory["v0"])
        #expect(m.interval >= 6)
        // Узнавание с первого раза не считается доказательством
        tutor.record(itemId: "v1", correct: true, skill: "meaning", now: now)
        #expect((store.memory["v1"]?.interval ?? 0) < 6)
    }
}
