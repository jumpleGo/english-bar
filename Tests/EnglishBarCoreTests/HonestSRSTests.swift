import Foundation
import Testing
@testable import EnglishBarCore

// Честный SRS: узнавание не делает фразу выученной, «Уже знаю» требует проверки вводом
@Suite struct HonestSRSTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    private func item(_ en: String, _ ru: String) -> Item {
        Item(id: "h:" + en, kind: .word, en: en, ru: ru, example: "", topic: "lesson", level: .b1)
    }

    private func makeStore(_ items: [Item]) -> Store {
        let store = Store(url: FileManager.default.temporaryDirectory
            .appendingPathComponent("eb-honest-\(UUID().uuidString)/store.json"), starter: [])
        store.addSet(title: "Урок", items: items)
        return store
    }

    private func setup() -> (Store, Tutor, String) {
        let store = makeStore([item("report", "отчёт")])
        let id = store.items[0].id
        return (store, Tutor(store: store), id)
    }

    @Test func recognitionIsCappedUntilProduction() throws {
        let (store, tutor, id) = setup()
        for day in 0..<5 {
            tutor.record(itemId: id, correct: true, skill: "meaning", now: now.addingTimeInterval(Double(day) * 86_400))
        }
        let capped = try #require(store.memory[id])
        #expect(capped.interval <= Tutor.recognitionCap)
        #expect(!capped.isMastered)
        tutor.record(itemId: id, correct: true, skill: "typing", now: now.addingTimeInterval(10 * 86_400))
        let produced = try #require(store.memory[id])
        #expect(produced.interval >= 14)
        #expect(produced.produced == 1)
    }

    // Верное узнавание выученной фразы не возвращает её в активные
    @Test func recognitionDoesNotShortenEarnedInterval() throws {
        let (store, tutor, id) = setup()
        tutor.markKnown(id, proven: true, now: now)
        let earned = try #require(store.memory[id])
        tutor.record(itemId: id, correct: true, skill: "reverse", now: earned.due)
        let after = try #require(store.memory[id])
        #expect(after.interval == earned.interval)
        #expect(after.isMastered)
        #expect(after.due > earned.due)
    }

    @Test func cardOnlyCountsExposure() throws {
        let (store, tutor, id) = setup()
        tutor.record(itemId: id, correct: true, skill: "meaning", now: now)
        let before = try #require(store.memory[id])
        tutor.record(itemId: id, correct: true, skill: "card", now: now)
        let after = try #require(store.memory[id])
        #expect(after.reps == before.reps)
        #expect(after.seen == before.seen + 1)
        tutor.record(itemId: id, correct: false, skill: "card", now: now)
        #expect(store.memory[id]?.reps == 0)
    }

    @Test(arguments: ["echo", "retry"]) func noneTierKeepsMemory(skill: String) throws {
        let (store, tutor, id) = setup()
        tutor.record(itemId: id, correct: true, skill: "meaning", now: now)
        let before = store.memory[id]
        tutor.record(itemId: id, correct: false, skill: skill, now: now)
        tutor.record(itemId: id, correct: true, skill: skill, now: now)
        #expect(store.memory[id] == before)
        #expect(store.log.filter { $0.skill == skill }.count == 2)
    }

    @Test func markKnownNeedsTypedProof() throws {
        let (store, tutor, id) = setup()
        tutor.markKnown(id, now: now)
        let claimed = try #require(store.memory[id])
        #expect(claimed.verify == true)
        #expect(QuizBuilder(store: store).isQuizEligible(id, now: now))
        tutor.record(itemId: id, correct: true, skill: "typing", now: now.addingTimeInterval(86_400))
        let proven = try #require(store.memory[id])
        #expect(proven.interval >= Tutor.provenInterval)
        #expect(proven.verify == nil)
    }

    @Test func markKnownThenMistakeResets() throws {
        let (store, tutor, id) = setup()
        tutor.markKnown(id, now: now)
        tutor.record(itemId: id, correct: false, skill: "typing", now: now)
        let m = try #require(store.memory[id])
        #expect(m.reps == 0)
        #expect(m.verify == nil)
    }

    @Test func provenMarkKnownIsLearned() throws {
        let (store, tutor, id) = setup()
        tutor.markKnown(id, proven: true, now: now)
        let m = try #require(store.memory[id])
        #expect(m.interval >= 21)
        #expect(m.verify == nil)
        #expect(m.due == now.addingTimeInterval(Double(m.interval) * 86_400))
    }

    @Test func consolidationRequiresProduction() {
        var m = Memory.new(now: now)
        m.reps = 2
        #expect(!m.isConsolidated)
        m.produced = 1
        #expect(m.isConsolidated)
    }

    @Test func hardProductionIsGentlerThanMistake() throws {
        let (store, tutor, id) = setup()
        tutor.record(itemId: id, correct: true, skill: "typing", hard: true, now: now)
        let hard = try #require(store.memory[id])
        #expect(hard.produced == 1)
        #expect(hard.reps == 1)
        let (other, otherTutor, otherID) = setup()
        otherTutor.record(itemId: otherID, correct: false, skill: "typing", now: now)
        let wrong = try #require(other.memory[otherID])
        #expect(2.5 - hard.ease < 2.5 - wrong.ease)
    }

    @Test func topicStatsIgnoreCards() {
        let (store, tutor, id) = setup()
        for _ in 0..<5 { tutor.record(itemId: id, correct: true, skill: "card", now: now) }
        #expect(Coach(store: store).topicStats().values.allSatisfy { $0.total == 0 })
        tutor.record(itemId: id, correct: true, skill: "meaning", now: now)
        #expect(Coach(store: store).topicStats().values.map(\.total) == [1])
    }

    @Test func forcedPairKeepsMemory() throws {
        let store = makeStore([item("report", "отчёт"), item("screen", "экран"),
                               item("deadline", "срок"), item("budget", "бюджет")])
        guard case .matching(var state) = QuizBuilder(store: store).matchingTask(for: store.items[0], now: now) else {
            Issue.record("Ожидались пары"); return
        }
        for it in state.items {
            state.selectWord(it.id)
            state.selectTranslation(it.id)
        }
        let forced = try #require(state.forcedID)
        let emitted = state.recordResult(in: store, now: now)
        let result = try #require(emitted)
        #expect(result.first { $0.item.id == forced }?.ok == true)
        #expect(store.memory[forced] == nil)
        #expect(store.log.count == 3)
    }
}
