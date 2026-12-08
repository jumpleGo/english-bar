import Foundation
import Testing
@testable import EnglishBarCore

private let phrases = [
    "The meeting starts at noon.", "Please send the report today.", "Our budget looks tight this quarter.",
    "Let's postpone the call until Friday.", "The client approved the new design.", "We need a better estimate soon.",
    "Could you share your screen now?", "The deadline moved to next week.",
]

private func ladderStore(_ en: [String] = phrases) -> Store {
    let items = en.map { Item(id: "l:" + $0, kind: .phrase, en: $0, ru: "Перевод: " + $0, example: "", topic: "lesson", level: .b1) }
    let store = Store(url: FileManager.default.temporaryDirectory.appendingPathComponent("eb-ladder-\(UUID().uuidString)/s.json"), starter: [])
    store.addSet(title: "Урок", items: items)
    return store
}

private let now = Date(timeIntervalSince1970: 1_800_000_000)

@Test func stageFollowsMemory() {
    let store = ladderStore()
    let b = QuizBuilder(store: store)
    let id = store.items[0].id
    #expect(b.stage(of: id) == .recognize)
    store.memory[id] = Memory(ease: 2.5, interval: 1, reps: 1, due: now, lapses: 0, seen: 1)
    #expect(b.stage(of: id) == .recall)
    store.memory[id]?.reps = 2
    #expect(b.stage(of: id) == .produce)
    store.memory[id] = Memory(ease: 2.5, interval: 1, reps: 0, due: now, lapses: 1, seen: 1, verify: true)
    #expect(b.stage(of: id) == .produce)
}

@Test func producedStageGetsNoChoiceQuestions() {
    for _ in 0..<10 {
        let store = ladderStore()
        let id = store.items[0].id
        let tutor = Tutor(store: store)
        tutor.record(itemId: id, correct: true, skill: "typing", now: now)
        tutor.record(itemId: id, correct: true, skill: "typing", now: now)
        let due = store.memory[id]!.due
        let qs = QuizBuilder(store: store).quiz(scope: .learned, count: 6, now: due).filter { $0.item.id == id }
        #expect(!qs.isEmpty)
        #expect(qs.allSatisfy { ![.meaning, .reverse, .build].contains($0.kind) })
    }
}

@Test func verifyItemGoesFirstAsTyping() {
    for _ in 0..<10 {
        let store = ladderStore()
        let id = store.items[3].id
        Tutor(store: store).markKnown(id, now: now)
        let qs = QuizBuilder(store: store).quiz(scope: .learned, count: 4, now: now)
        #expect(qs.first?.item.id == id)
        #expect(qs.first?.kind == .typing)
    }
}

@Test func repeatedTypingBecomesTypedCloze() {
    let store = ladderStore()
    let id = store.items[1].id
    for it in store.items { store.memory[it.id] = Memory(ease: 2.5, interval: 3, reps: 2, due: now, lapses: 0, seen: 2) }
    store.log.append(Answer(t: now, id: id, skill: "typing", ok: true))
    var b = QuizBuilder(store: store)
    b.listeningEnabled = false
    b.speakingEnabled = false
    for _ in 0..<10 {
        let q = b.quiz(scope: .topic(store.items[0].topic), count: 8, now: now).first { $0.item.id == id }
        #expect(q?.isTypedCloze == true)
        #expect(q?.skill == "cloze-typed")
        #expect(q.map { $0.prompt.replacingOccurrences(of: "___", with: $0.answer) == $0.item.en } == true)
    }
}

@Test func lastMeaningIsNotRepeated() {
    for _ in 0..<20 {
        let store = ladderStore()
        for it in store.items { store.log.append(Answer(t: now, id: it.id, skill: "meaning", ok: true)) }
        let qs = QuizBuilder(store: store).quiz(scope: .topic(store.items[0].topic), count: 8, now: now)
        #expect(!qs.contains { $0.kind == .meaning })
    }
}

@Test func ownPhrasesGetSeveralClozes() {
    for _ in 0..<10 {
        let store = ladderStore()
        let qs = QuizBuilder(store: store).quiz(scope: .topic(store.items[0].topic), count: 8, now: now)
        #expect(qs.filter { $0.kind == .cloze }.count >= 2)
    }
}

@Test func buildDistractorsComeFromTrapsFirst() {
    let store = ladderStore()
    var item = store.items[0]
    item.traps = ["The meetings start at noon.", "The meeting started at noon."]
    let tiles = QuizBuilder(store: store).buildTiles(for: item)
    #expect(tiles.contains("meetings") || tiles.contains("started"))
    #expect(tiles.count <= AnswerCheck.normalize(item.en).count + 2)
}
