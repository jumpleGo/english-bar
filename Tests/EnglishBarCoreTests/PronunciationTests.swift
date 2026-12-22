import Foundation
import Testing
@testable import EnglishBarCore

private func store() -> Store {
    Store(url: FileManager.default.temporaryDirectory.appendingPathComponent("eb-\(UUID().uuidString)/s.json"))
}

private func heard(_ s: String, _ c: Float = 0.9) -> [HeardWord] {
    s.split(separator: " ").map { HeardWord(text: String($0), confidence: c) }
}

@Test func perfectSpeechScores100() {
    let r = Pronunciation.score(expected: "I'm running late.", heard: heard("I'm running late"), lang: "en")
    #expect(r.score == 100)
    #expect(r.words.allSatisfy { $0.grade == .good })
}

@Test func missedWordScores75() {
    let r = Pronunciation.score(expected: "See you next week", heard: heard("See you week"), lang: "en")
    #expect(r.score == 75)
    #expect(r.words[2].grade == .bad)
}

@Test func lowConfidenceIsUnsure() {
    let r = Pronunciation.score(expected: "Thank you", heard: [HeardWord(text: "thank", confidence: 0.3), HeardWord(text: "you", confidence: 0.9)], lang: "en")
    #expect(r.words[0].grade == .unsure)
    #expect(r.score == 80)
}

@Test func silenceScoresZero() {
    let r = Pronunciation.score(expected: "Hello there", heard: [], lang: "en")
    #expect(r.score == 0)
}

@Test func chineseComparesByCharacters() {
    let r = Pronunciation.score(expected: "我很好", heard: [HeardWord(text: "我好", confidence: 0.9)], lang: "zh")
    #expect(r.score == 67)
}

@Test func speechLogMergesWithoutDuplicates() throws {
    let a = store(), b = store()
    let t = Date(timeIntervalSince1970: 1000)
    let at = SpeechAttempt(t: t, id: "x", lang: "en", score: 80, heard: "hi", weak: [])
    a.speech = [at]
    b.speech = [at, SpeechAttempt(t: t.addingTimeInterval(5), id: "y", lang: "en", score: 40, heard: "yo", weak: ["you"])]
    a.merge(try #require(b.exportData()))
    #expect(a.speech.count == 2)
}

@Test func phoneQuizHasVoiceQuestions() {
    let s = store()
    s.items = (0..<12).map { Item(id: "p\($0)", kind: .phrase, en: "phrase number \($0) here", ru: "фраза \($0)", example: "", topic: "t", level: .b1) }
    var b = QuizBuilder(store: s)
    b.phoneVoice = true
    let qs = b.quiz(scope: .topic("t"), count: 6)
    let voice = qs.filter { $0.kind == .echo || $0.kind == .speaking }.count
    #expect(voice == 2)
}

@Test func foreignPunctuationIsIgnored() {
    #expect(Pronunciation.score(expected: "你好。", heard: [HeardWord(text: "你好", confidence: 0.9)], lang: "zh").score == 100)
    #expect(AnswerCheck.normalize("¿Y tú?") == ["y", "tú"])
}

@Test func recalledNeedsEveryContentWord() {
    let full = Pronunciation.score(expected: "I need a car", heard: heard("I need car"), lang: "en")
    #expect(Pronunciation.recalled(full.words))
    let miss = Pronunciation.score(expected: "I need a car", heard: heard("I need a"), lang: "en")
    #expect(!Pronunciation.recalled(miss.words))
}

@Test func speechJudgeLocalIsStrict() {
    #expect(SpeechJudge.local(expected: "Could you send me the report", transcript: "could you send me the report").score == 5)
    #expect(SpeechJudge.local(expected: "Could you send me the report", transcript: "could you send").score <= 2)
}

@Test func recalledAcceptsFullFormOfContraction() {
    #expect(Pronunciation.recalled(expected: "I'm on my way", heard: "I am on my way"))
    #expect(Pronunciation.recalled(expected: "I need a car", heard: "I need car"))
    #expect(!Pronunciation.recalled(expected: "I need a car", heard: "I need a"))
}

// Журнал произношения читается из файла при запуске, а не только после первого save()
@Test func speechLogSurvivesRestart() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("speech-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: url) }
    let a = Store(url: url)
    a.speech.append(SpeechAttempt(t: Date(), id: "x", lang: "en", score: 80, heard: "hi", weak: []))
    a.save()
    #expect(Store(url: url).speech.count == 1)
}

// Упор на говорение: в наборе фраз голосом не меньше половины вопросов, письменный перевод остаётся
@Test func voiceFocusMakesHalfOfQuizSpoken() {
    let s = store()
    let key = s.addSet(title: "Урок", items: (0..<12).map {
        Item(id: "v\($0)", kind: $0 % 3 == 0 ? .word : .phrase, en: "we need plan number \($0)", ru: "план \($0)", example: "", topic: "", level: .b1)
    })
    var b = QuizBuilder(store: s)
    b.phoneVoice = true
    b.voiceFocus = true
    let qs = b.quiz(scope: .topic(key), count: 12)
    #expect(qs.filter { $0.kind == .echo || $0.kind == .speaking }.count == 6)
    #expect(qs.contains { $0.kind == .typing })
}
