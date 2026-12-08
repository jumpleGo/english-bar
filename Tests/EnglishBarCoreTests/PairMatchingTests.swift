import Foundation
import Testing
@testable import EnglishBarCore

private func matchingItem(_ en: String, _ ru: String, kind: ItemKind = .word) -> Item {
    Item(id: "m:" + en, kind: kind, en: en, ru: ru, example: "", topic: "lesson", level: .b1)
}

private let matchingItems = [matchingItem("report", "отчёт"), matchingItem("screen", "экран"),
                             matchingItem("deadline", "срок"), matchingItem("budget", "бюджет")]

private func matchingStore(_ items: [Item], starter: [Item] = []) -> Store {
    let store = Store(url: FileManager.default.temporaryDirectory
        .appendingPathComponent("eb-matching-\(UUID().uuidString)/store.json"), starter: starter)
    store.addSet(title: "Материалы урока", items: items)
    return store
}

private func pairMatchingTransition(_ builder: QuizBuilder, questions: [Question], now: Date) -> (Int) -> PairMatchingState? {
    { index in builder.matchingForQuiz(questions, at: index, now: now) }
}

@Test func pairMatchingBuildsOnlyFromImportedWords() {
    let imported = Materials.parse("""
        [{"kind":"word","en":"report","ru":"отчёт","ex":""},
         {"kind":"word","en":"screen","ru":"экран","ex":""},
         {"kind":"word","en":"deadline","ru":"срок","ex":""},
         {"kind":"word","en":"budget","ru":"бюджет","ex":""}]
        """, setKey: "lesson")
    let store = matchingStore(imported + [matchingItem("Send the report", "Отправь отчёт", kind: .phrase)],
                              starter: [matchingItem("harbor", "гавань")])
    guard case .matching(let state) = QuizBuilder(store: store).matchingTask(for: store.items[1]) else {
        Issue.record("Ожидались пары из материалов"); return
    }
    #expect(state.items.count == 4)
    #expect(Set(state.items.map(\.id)) == Set(imported.map(\.id)))
    #expect(state.items.allSatisfy { store.profile.customSets[$0.topic] != nil })
    #expect(Set(state.wordIDs) == Set(state.translationIDs))
    #expect(state.wordIDs != state.translationIDs)
    #expect(state.items.first?.id == store.items[1].id)
    guard case .fallback(let q) = QuizBuilder(store: store).matchingTask(for: store.items[0]) else {
        Issue.record("Встроенное слово не должно открывать пары"); return
    }
    #expect(q.kind == .meaning)
}

@Test func pairMatchingFallsBackBelowFourAndAcceptsFour() {
    for size in 0...4 {
        let store = matchingStore(Array(matchingItems.prefix(size)), starter: [matchingItem("harbor", "гавань")])
        let item = size == 0 ? store.items[0] : store.items[1]
        let task = QuizBuilder(store: store).matchingTask(for: item, fallback: .reverse)
        if size < 4 {
            guard case .fallback(let q) = task else {
                Issue.record("При \(size) парах нужен прежний вопрос"); continue
            }
            #expect(q.kind == .reverse)
            #expect(q.item == item)
            #expect(q.answer == item.en)
        } else {
            guard case .matching(let state) = task else { Issue.record("Четырёх пар достаточно"); return }
            #expect(state.items.count == 4)
        }
    }
    let store = matchingStore(matchingItems)
    let item = store.items[0]
    for count in 0...3 {
        guard case .fallback(let q) = QuizBuilder(store: store).matchingTask(for: item, count: count,
                                                                           fallback: .reverse) else {
            Issue.record("При запросе \(count) пар нужен прежний вопрос"); continue
        }
        #expect(q.kind == .reverse)
        #expect(q.item == item)
        #expect(q.answer == item.en)
    }
}

@Test func pairMatchingFallbackDefersAfterThreeCorrectUntilDue() throws {
    let store = matchingStore([matchingItems[0]])
    let item = store.items[0]
    let builder = QuizBuilder(store: store)
    let tutor = Tutor(store: store)
    let now = Date(timeIntervalSince1970: 1_700_000_000)

    func shownIDs(at date: Date) -> [String] {
        let task = builder.matchingTask(for: item, now: date)
        if case .fallback(let question) = task { return [question.item.id] }
        if case .matching(let state) = task { return state.items.map(\.id) }
        return []
    }

    for _ in 0..<2 {
        tutor.record(itemId: item.id, correct: true, skill: "meaning", now: now)
    }
    let secondReview = try #require(store.memory[item.id])
    #expect(secondReview.reps == 2)
    #expect(secondReview.due > now)
    let afterTwo = shownIDs(at: now)
    print("PAIR_MATCHING_REPS_2=\(afterTwo)")
    #expect(afterTwo == [item.id])

    tutor.record(itemId: item.id, correct: true, skill: "meaning", now: now)
    let thirdReview = try #require(store.memory[item.id])
    #expect(thirdReview.reps == 3)
    #expect(thirdReview.due > now)
    let afterThree = shownIDs(at: now)
    print("PAIR_MATCHING_REPS_3=\(afterThree)")
    #expect(afterThree.isEmpty)
    #expect(shownIDs(at: thirdReview.due.addingTimeInterval(-1)).isEmpty)
    #expect(shownIDs(at: thirdReview.due) == [item.id])
}

@Test func pairMatchingRejectsAmbiguousAndEmptyPairs() {
    let store = matchingStore([matchingItems[0], matchingItem(" Report! ", "доклад"),
        matchingItem("summary", "ОТЧЁТ!"), matchingItem(" ", "пусто"), matchingItem("blank", "...")])
    for count in [0, 1, 4] {
        guard case .fallback(let q) = QuizBuilder(store: store).matchingTask(for: store.items[0], count: count) else {
            Issue.record("Нет четырёх однозначных пар"); return
        }
        #expect(q.kind == .meaning)
    }
}

@Test func pairMatchingPinsErrorToWordAndEmitsResultOnce() throws {
    let store = matchingStore(matchingItems)
    guard case .matching(var state) = QuizBuilder(store: store).matchingTask(for: store.items[0]) else {
        Issue.record("Ожидались пары"); return
    }
    let a = state.items[0].id, b = state.items[1].id
    #expect(state.takeResult() == nil)
    #expect(state.selectTranslation(b) == nil)
    state.selectWord(a)
    #expect(state.selectTranslation("unknown") == nil)
    #expect(state.selectTranslation(b) == false)
    #expect(state.selectedWordID == a)
    #expect(state.mistakenIDs == [a])
    state.selectWord(b)
    #expect(state.selectTranslation(b) == true)
    state.selectWord(a)
    #expect(state.selectTranslation(b) == nil)
    for item in state.items where !state.matchedIDs.contains(item.id) {
        state.selectWord(item.id)
        #expect(state.selectTranslation(item.id) == true)
    }
    #expect(state.isFinished)
    let emitted = state.takeResult()
    let result = try #require(emitted)
    #expect(result.map(\.item) == state.items)
    #expect(result.filter { !$0.ok }.map { $0.item.id } == [a])
    state.dontKnow()
    state.selectWord(b)
    #expect(state.selectTranslation(b) == nil)
    #expect(state.mistakenIDs == [a])
    #expect(state.takeResult() == nil)
}

@Test func pairMatchingDontKnowFinishesRemainingPairs() throws {
    let store = matchingStore(matchingItems)
    guard case .matching(var state) = QuizBuilder(store: store).matchingTask(for: store.items[0]) else {
        Issue.record("Ожидались пары"); return
    }
    let first = state.items[0].id
    state.selectWord(first)
    #expect(state.selectTranslation(first) == true)
    state.selectWord(state.items[1].id)
    state.dontKnow()
    state.dontKnow()
    #expect(state.isFinished)
    #expect(state.selectedWordID == nil)
    let emitted = state.takeResult()
    let result = try #require(emitted)
    #expect(result.count == 4)
    #expect(result.filter(\.ok).map { $0.item.id } == [first])
    #expect(state.mistakenIDs == Set(state.items.dropFirst().map(\.id)))
    #expect(state.takeResult() == nil)
}

@Test func pairMatchingQuizAvailabilityHasFourPairBoundary() {
    for size in [3, 4] {
        for phoneVoice in [false, true] {
            let store = matchingStore(Array(matchingItems.prefix(size)))
            var builder = QuizBuilder(store: store)
            builder.phoneVoice = phoneVoice
            let questions = builder.quiz(scope: .topic(store.items[0].topic), count: 6)
            let matching = builder.matchingForQuiz(questions)
            if size == 3 {
                #expect(matching == nil)
            } else {
                #expect(matching?.items.count == 4)
                #expect(Set(matching?.items.map(\.id) ?? []) == Set(store.items.map(\.id)))
            }
        }
    }
}

@Test func pairMatchingQuizSkipsWhenOneOfFourIsDeferred() {
    let store = matchingStore(matchingItems)
    let builder = QuizBuilder(store: store)
    let deferred = store.items[0]
    let scope = QuizScope.topic(deferred.topic)
    let tutor = Tutor(store: store)
    let now = Date()
    for _ in 0..<2 {
        tutor.record(itemId: deferred.id, correct: true, skill: "matching", now: now)
    }
    let four = builder.quiz(scope: scope, count: 6, now: now)
    #expect(builder.matchingForQuiz(four)?.items.count == 4)

    tutor.record(itemId: deferred.id, correct: true, skill: "matching", now: now)
    let three = builder.quiz(scope: scope, count: 6, now: now)
    #expect(Set(three.map(\.item.id)) == Set(store.items.dropFirst().map(\.id)))
    #expect(builder.matchingForQuiz(three) == nil)
    #expect(builder.matchingForQuiz(four) == nil)
}

@Test func pairMatchingQuizRechecksAfterLastQuestion() {
    let store = matchingStore(matchingItems)
    let builder = QuizBuilder(store: store)
    let tutor = Tutor(store: store)
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let ids = Set(store.items.map(\.id))
    for item in store.items {
        for _ in 0..<2 { tutor.record(itemId: item.id, correct: true, skill: "meaning", now: now) }
        #expect(store.memory[item.id]?.reps == 2)
    }
    let questions = builder.quiz(scope: .topic(store.items[0].topic), count: 4, now: now)
    #expect(Set(questions.map(\.item.id)) == ids)
    let transition = pairMatchingTransition(builder, questions: questions, now: now)
    #expect(transition(questions.count - 1) == nil)
    #expect(Set(transition(questions.count)?.items.map(\.id) ?? []) == ids)

    for question in questions {
        tutor.record(itemId: question.item.id, correct: true, skill: question.kind.rawValue, now: now)
        #expect(store.memory[question.item.id]?.reps == 3)
        #expect((store.memory[question.item.id]?.due ?? now) > now)
    }
    #expect(transition(questions.count) == nil)
}

@Test func pairMatchingQuizSkipsGrammarAndBuiltinWordsAndFindsValidAnchor() {
    let store = matchingStore([matchingItem(" ", "пусто")] + matchingItems)
    let builder = QuizBuilder(store: store)
    #expect(builder.matchingForQuiz([]) == nil)
    let grammar = Question(kind: .grammar, item: store.items[1], prompt: "Правило", options: [], answer: "")
    #expect(builder.matchingForQuiz([grammar]) == nil)
    let questions = [builder.question(.meaning, for: store.items[0])]
    #expect(builder.matchingForQuiz(questions)?.items.count == 4)

    let builtin = Store(url: FileManager.default.temporaryDirectory
        .appendingPathComponent("eb-matching-\(UUID().uuidString)/store.json"), starter: matchingItems)
    let builtinBuilder = QuizBuilder(store: builtin)
    #expect(builtinBuilder.matchingForQuiz([builtinBuilder.question(.meaning, for: builtin.items[0])]) == nil)
}

@Test func pairMatchingRecordsEachItemInRepetitionOnce() throws {
    let store = matchingStore(matchingItems)
    guard case .matching(var state) = QuizBuilder(store: store).matchingTask(for: store.items[0]) else {
        Issue.record("Ожидались пары"); return
    }
    let now = Date(timeIntervalSince1970: 1_000)
    #expect(state.recordResult(in: store, now: now) == nil)
    #expect(store.log.isEmpty)
    let mistaken = state.items[0].id
    state.selectWord(mistaken)
    #expect(state.selectTranslation(state.items[1].id) == false)
    for item in state.items {
        state.selectWord(item.id)
        #expect(state.selectTranslation(item.id) == true)
    }
    let emitted = state.recordResult(in: store, now: now)
    let result = try #require(emitted)
    #expect(result.count == 4)
    #expect(result.filter(\.ok).count == 3)
    #expect(state.recordResult(in: store, now: now) == nil)
    // Последняя пара собрана методом исключения — в память и журнал не пишется
    let forced = try #require(state.forcedID)
    #expect(forced == state.items[3].id)
    #expect(store.memory[forced] == nil)
    #expect(store.log.count == 3)
    #expect(Set(store.log.map(\.id)) == Set(state.items.map(\.id)).subtracting([forced]))
    #expect(Set(store.log.map(\.id)).count == 3)
    #expect(store.log.allSatisfy { $0.skill == "matching" })
    #expect(store.log.filter { !$0.ok }.map(\.id) == [mistaken])
    #expect(store.memory[mistaken]?.due == now.addingTimeInterval(600))
    #expect(store.memory[mistaken]?.lapses == 1)
    for item in state.items where item.id != mistaken && item.id != forced {
        #expect(store.memory[item.id]?.reps == 1)
        #expect(store.memory[item.id]?.due == now.addingTimeInterval(86_400))
    }
    store.save()
    let reloaded = Store(url: store.url, starter: [])
    #expect(reloaded.log.count == 3)
    #expect(reloaded.memory == store.memory)
}
