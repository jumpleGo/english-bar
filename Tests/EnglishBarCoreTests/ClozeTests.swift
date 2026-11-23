import Foundation
import Testing
@testable import EnglishBarCore

private func clozeItem(_ en: String, kind: ItemKind = .phrase) -> Item {
    Item(id: "m:" + en.lowercased(), kind: kind, en: en, ru: "Перевод из урока",
         example: "", topic: "lesson", level: .b1)
}

private func clozeStore(_ items: [Item], starter: [Item] = []) -> Store {
    let store = Store(url: FileManager.default.temporaryDirectory.appendingPathComponent("eb-cloze-\(UUID().uuidString)/store.json"),
                      starter: starter)
    store.addSet(title: "Материалы урока", items: items)
    return store
}

private let clozeDistractors = ["deadline", "report", "screen"].map { clozeItem($0, kind: .word) }

@Test func clozeUsesPhraseAndWordsFromImportedMaterials() {
    let items = Materials.parse("""
        [{"kind":"phrase","en":"The meeting is on the calendar.","ru":"Встреча в календаре.","ex":""},
         {"kind":"word","en":"deadline","ru":"срок","ex":""},
         {"kind":"word","en":"report","ru":"отчёт","ex":""},
         {"kind":"word","en":"screen","ru":"экран","ex":""}]
        """, setKey: "lesson")
    let store = clozeStore(items)
    let item = store.items[0]
    let q = QuizBuilder(store: store).question(.cloze, for: item)
    #expect(q.kind == .cloze)
    #expect(q.item == item)
    #expect(["meeting", "calendar"].contains(q.answer))
    #expect(q.prompt.components(separatedBy: "___").count == 2)
    #expect(q.prompt.replacingOccurrences(of: "___", with: q.answer) == item.en)
    #expect(q.options.count == 4)
    #expect(q.options.contains(q.answer))
    #expect(Set(q.options).count == q.options.count)
    #expect(Set(q.options.filter { $0 != q.answer }) == ["deadline", "report", "screen"])
}

@Test func clozeSkipsPhrasesShorterThanThreeWords() {
    for en in ["Hello", "Hello there.", "Hi — there!"] {
        let item = clozeItem(en)
        let store = clozeStore([item] + clozeDistractors)
        let q = QuizBuilder(store: store).question(.cloze, for: store.items[0])
        #expect(q.kind == .meaning)
        #expect(q.prompt == en)
        #expect(!q.prompt.contains("___"))
    }
}

@Test func clozeRepeatedWordLeavesExactlyOneBlank() {
    let item = clozeItem("Work, work, work!")
    let store = clozeStore([item] + clozeDistractors)
    let builder = QuizBuilder(store: store)
    for _ in 0..<10 {
        let q = builder.question(.cloze, for: store.items[0])
        #expect(q.kind == .cloze)
        #expect(q.answer.lowercased() == "work")
        #expect(q.prompt.components(separatedBy: "___").count == 2)
        #expect(q.prompt.replacingOccurrences(of: "___", with: q.answer) == item.en)
        #expect(AnswerCheck.normalize(q.prompt).filter { $0 == "work" }.count == 2)
        #expect(q.options.filter { $0.lowercased() == "work" }.count == 1)
        #expect(Set(q.options.map { AnswerCheck.normalize($0) }).count == q.options.count)
    }
}

@Test func clozePrefersWordThatDoesNotRepeat() {
    let item = clozeItem("Work with work in the meeting.")
    let store = clozeStore([item] + clozeDistractors)
    let q = QuizBuilder(store: store).question(.cloze, for: store.items[0])
    #expect(q.kind == .cloze)
    #expect(q.answer == "meeting")
    #expect(q.prompt == "Work with work in the ___.")
}

@Test func clozeSkipsWordsAndPhrasesWithoutContentWords() {
    for item in [clozeItem("on the screen", kind: .word), clozeItem("It is on the"), clozeItem("Don't be on the")] {
        let store = clozeStore([item] + clozeDistractors)
        let q = QuizBuilder(store: store).question(.cloze, for: store.items[0])
        #expect(q.kind == .meaning)
        #expect(!q.prompt.contains("___"))
    }
}

@Test func clozeFallsBackWhenOtherMaterialsHaveNoAlternatives() {
    let item = clozeItem("The meeting is on the calendar.")
    let sameWords = clozeItem("Meeting calendar", kind: .word)
    let store = clozeStore([item, sameWords])
    let q = QuizBuilder(store: store).question(.cloze, for: store.items[0])
    #expect(q.kind == .meaning)
    #expect(q.prompt == item.en)
}

@Test func clozeUsesTwoOptionsWhenOnlyOneDistractorExists() {
    let item = clozeItem("The meeting is on the calendar.")
    let store = clozeStore([item, clozeDistractors[0]])
    let q = QuizBuilder(store: store).question(.cloze, for: store.items[0])
    #expect(q.kind == .cloze)
    #expect(q.options.count == 2)
    #expect(Set(q.options) == [q.answer, "deadline"])
}

@Test func clozeAppearsInQuizWithoutReducingTypingShare() {
    let items = ["The meeting is on the calendar.", "Send the report before lunch.",
                 "Finish the project this week.", "Review the budget with colleagues.",
                 "Discuss the deadline after breakfast.", "Share the notes with everyone."].map { clozeItem($0) }
    for phoneVoice in [false, true] {
        let store = clozeStore(items)
        var builder = QuizBuilder(store: store)
        builder.speakingEnabled = false
        builder.phoneVoice = phoneVoice
        let qs = builder.quiz(scope: .topic(store.items[0].topic), count: 6)
        #expect(qs.count == 6)
        #expect(qs.contains { $0.kind == .cloze })
        #expect(qs.filter { $0.kind == .typing }.count >= 2)
        #expect(qs.filter { $0.kind == .cloze }.allSatisfy {
            $0.prompt.replacingOccurrences(of: "___", with: $0.answer) == $0.item.en && $0.options.count >= 2
        })
        if phoneVoice {
            #expect(qs.filter { $0.kind == .echo || $0.kind == .speaking }.count == 2)
            #expect(qs[1].kind == .echo)
            #expect(qs[4].kind == .speaking)
        }
    }
}

@Test func clozeRejectsBuiltinPolyglotPhrase() {
    // Исходная строка polyglot/Content/es.json из v1, коммит a073cf8a2cdbb70fd2b876e3886c9b0a2cdb4e6a.
    // Как PG.starter: фиксированный JSON через Content.load; основную ветку тест не читает.
    let starter = Content.load(Data("""
        [{"kind":"phrase","en":"La cuenta, por favor.","ru":"Счёт, пожалуйста.",
          "ex":"Perdone, la cuenta, por favor.","topic":"cafe","level":"a2",
          "tr":"ла куэ́нта, пор фабо́р.",
          "lit":"(артикль) счёт + пожалуйста — «счёт, пожалуйста»",
          "exRu":"Извините, счёт, пожалуйста."}]
        """.utf8), prefix: "es")
    #expect(starter.count == 1)
    let store = clozeStore(clozeDistractors, starter: starter)
    let item = store.items[0]
    #expect(store.profile.customSets[item.topic] == nil)
    let q = QuizBuilder(store: store).question(.cloze, for: item)
    #expect(q.kind == .meaning)
    #expect(q.prompt == "La cuenta, por favor.")
}

@Test func clozeIgnoresBuiltinDistractors() {
    let item = clozeItem("The meeting is on the calendar.")
    let starter = ["harbor", "building", "letter"].map { clozeItem($0, kind: .word) }
    for imported in [[], [clozeDistractors[0]]] {
        let store = clozeStore([item] + imported, starter: starter)
        let moved = store.items.first { $0.id == item.id }!
        let q = QuizBuilder(store: store).question(.cloze, for: moved)
        if imported.isEmpty {
            #expect(q.kind == .meaning)
        } else {
            #expect(q.kind == .cloze)
            #expect(q.options.count == 2)
            #expect(Set(q.options) == [q.answer, "deadline"])
        }
    }
}

@Test func clozeAcceptsPhraseMovedToCustomSetByAddSet() {
    var starter = clozeItem("The meeting is on the calendar.")
    starter.id = "s:meeting"
    let store = clozeStore([clozeItem(starter.en)] + clozeDistractors, starter: [starter])
    #expect(store.items.count == 4)
    let moved = store.items[0]
    #expect(moved.id == starter.id)
    #expect(store.profile.customSets[moved.topic] != nil)
    #expect(QuizBuilder(store: store).question(.cloze, for: moved).kind == .cloze)
}

@Test func clozePhoneQuizKeepsVoiceSlotsWithThreeGrammarQuestions() {
    let store = clozeStore(["project", "budget", "report", "deadline", "calendar", "meeting", "notes", "screen"]
        .map { clozeItem("Review the \($0) with colleagues.") })
    let drills = (0..<3).map {
        Drill(id: "d:\($0)", ruleId: "r:lesson", prompt: "He ___ ready.",
              options: ["is", "are"], answer: "is", explain: "", full: "He is ready.")
    }
    store.addGrammar(rules: [], drills: drills)
    store.log = (0..<5).map { _ in Answer(t: Date(), id: drills[0].id, skill: "grammar", ok: false) }
    #expect(Coach(store: store).weakSkills() == [.grammar])
    var builder = QuizBuilder(store: store)
    builder.speakingEnabled = false
    builder.phoneVoice = true
    let qs = builder.quiz(scope: .learned, count: 8)
    #expect(qs.count == 8)
    #expect(qs.filter { $0.kind == .grammar }.count == 3)
    let ordinary = qs.filter { $0.kind != .grammar }
    #expect(ordinary.count == 5)
    #expect(ordinary.filter { $0.kind == .echo || $0.kind == .speaking }.count == 2)
    #expect(ordinary[1].kind == .echo)
    #expect(ordinary[4].kind == .speaking)
    #expect(ordinary.filter { $0.kind == .typing }.count >= Int((Double(ordinary.count) * QuizBuilder.typingShare).rounded()))
    #expect(ordinary.contains { $0.kind == .cloze })
}
