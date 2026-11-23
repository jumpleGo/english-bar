import Foundation
import Testing
@testable import EnglishBarCore

private func clozeItem(_ en: String, kind: ItemKind = .phrase) -> Item {
    Item(id: "m:" + en.lowercased(), kind: kind, en: en, ru: "Перевод из урока",
         example: "", topic: "lesson", level: .b1)
}

private func clozeStore(_ items: [Item]) -> Store {
    Store(url: FileManager.default.temporaryDirectory.appendingPathComponent("eb-cloze-\(UUID().uuidString)/store.json"),
          starter: items)
}

private let clozeDistractors = ["deadline", "report", "screen"].map { clozeItem($0, kind: .word) }

@Test func clozeUsesPhraseAndWordsFromImportedMaterials() {
    let items = Materials.parse("""
        [{"kind":"phrase","en":"The meeting is on the calendar.","ru":"Встреча в календаре.","ex":""},
         {"kind":"word","en":"deadline","ru":"срок","ex":""},
         {"kind":"word","en":"report","ru":"отчёт","ex":""},
         {"kind":"word","en":"screen","ru":"экран","ex":""}]
        """, setKey: "lesson")
    let item = items[0]
    let q = QuizBuilder(store: clozeStore(items)).question(.cloze, for: item)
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
        let builder = QuizBuilder(store: clozeStore([item] + clozeDistractors))
        let q = builder.question(.cloze, for: item)
        #expect(q.kind == .meaning)
        #expect(q.prompt == en)
        #expect(!q.prompt.contains("___"))
    }
}

@Test func clozeRepeatedWordLeavesExactlyOneBlank() {
    let item = clozeItem("Work, work, work!")
    let builder = QuizBuilder(store: clozeStore([item] + clozeDistractors))
    for _ in 0..<10 {
        let q = builder.question(.cloze, for: item)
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
    let q = QuizBuilder(store: clozeStore([item] + clozeDistractors)).question(.cloze, for: item)
    #expect(q.kind == .cloze)
    #expect(q.answer == "meeting")
    #expect(q.prompt == "Work with work in the ___.")
}

@Test func clozeSkipsWordsAndPhrasesWithoutContentWords() {
    for item in [clozeItem("on the screen", kind: .word), clozeItem("It is on the"), clozeItem("Don't be on the")] {
        let q = QuizBuilder(store: clozeStore([item] + clozeDistractors)).question(.cloze, for: item)
        #expect(q.kind == .meaning)
        #expect(!q.prompt.contains("___"))
    }
}

@Test func clozeFallsBackWhenOtherMaterialsHaveNoAlternatives() {
    let item = clozeItem("The meeting is on the calendar.")
    let sameWords = clozeItem("Meeting calendar", kind: .word)
    let q = QuizBuilder(store: clozeStore([item, sameWords])).question(.cloze, for: item)
    #expect(q.kind == .meaning)
    #expect(q.prompt == item.en)
}

@Test func clozeUsesTwoOptionsWhenOnlyOneDistractorExists() {
    let item = clozeItem("The meeting is on the calendar.")
    let q = QuizBuilder(store: clozeStore([item, clozeDistractors[0]])).question(.cloze, for: item)
    #expect(q.kind == .cloze)
    #expect(q.options.count == 2)
    #expect(Set(q.options) == [q.answer, "deadline"])
}

@Test func clozeAppearsInQuizWithoutReducingTypingShare() {
    let items = ["The meeting is on the calendar.", "Send the report before lunch.",
                 "Finish the project this week.", "Review the budget with colleagues.",
                 "Discuss the deadline after breakfast.", "Share the notes with everyone."].map { clozeItem($0) }
    for phoneVoice in [false, true] {
        var builder = QuizBuilder(store: clozeStore(items))
        builder.speakingEnabled = false
        builder.phoneVoice = phoneVoice
        let qs = builder.quiz(scope: .topic("lesson"), count: 6)
        #expect(qs.count == 6)
        #expect(qs.contains { $0.kind == .cloze })
        #expect(qs.filter { $0.kind == .typing }.count >= 2)
        #expect(qs.filter { $0.kind == .cloze }.allSatisfy {
            $0.prompt.replacingOccurrences(of: "___", with: $0.answer) == $0.item.en && $0.options.count >= 2
        })
        if phoneVoice { #expect(qs.filter { $0.kind == .echo || $0.kind == .speaking }.count == 2) }
    }
}
