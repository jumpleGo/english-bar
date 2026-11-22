import Foundation
import Testing
@testable import EnglishBarCore

@Test func dialogueInlineLetters() {
    let lines = Dialogue.parse("A: Can you hear me? B: Yes, loud and clear.")
    #expect(lines == [.init(speaker: 0, text: "Can you hear me?"), .init(speaker: 1, text: "Yes, loud and clear.")])
}

@Test func dialogueMultilineNamesAndRepeats() {
    let lines = Dialogue.parse("Tom: Hi!\nAnna: Hello, Tom.\nTom: How are you?")
    #expect(lines?.map(\.speaker) == [0, 1, 0])
    #expect(lines?.last?.text == "How are you?")
}

@Test func dialogueDashAndFullwidthColon() {
    #expect(Dialogue.parse("A - Sorry I'm late.\nB - No worries.")?.map(\.text) == ["Sorry I'm late.", "No worries."])
    #expect(Dialogue.parse("A：对不起！B：没关系。")?.map(\.text) == ["对不起！", "没关系。"])
}

@Test func singleSpeakerTextUntouched() {
    #expect(Dialogue.parse("Let's touch base tomorrow.") == nil)
    #expect(Dialogue.parse("Note: the meeting is at 5.") == nil)
    #expect(Dialogue.parse("A: just one line") == nil)
    #expect(Dialogue.parse("We have plan A: wait. And plan B: leave.") == nil)
    #expect(Dialogue.spoken("Time: 5 pm") == "Time: 5 pm")
}

@Test func dialogueSpokenAndCacheKey() {
    let t = "A: Ready? B: Ready."
    #expect(Dialogue.spoken(t) == "Ready? Ready.")
    #expect(Dialogue.cacheKey(t) != t)
    #expect(Dialogue.cacheKey("Hello") == "Hello")
}
