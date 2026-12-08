import Foundation
import Testing
@testable import EnglishBarCore

private func tempURL() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("eb-\(UUID().uuidString)/store.json")
}

@Test func srsGrowsIntervalOnCorrect() {
    let now = Date(timeIntervalSince1970: 0)
    var m = Memory.new(now: now)
    m = SRS.review(m, quality: 5, now: now)
    #expect(m.interval == 1)
    m = SRS.review(m, quality: 5, now: now)
    #expect(m.interval == 6)
    m = SRS.review(m, quality: 5, now: now)
    #expect(m.interval > 6)
}

@Test func srsResetsOnMistake() {
    let now = Date(timeIntervalSince1970: 0)
    var m = Memory.new(now: now)
    m = SRS.review(m, quality: 5, now: now)
    m = SRS.review(m, quality: 5, now: now)
    m = SRS.review(m, quality: 1, now: now)
    #expect(m.reps == 0)
    #expect(m.lapses == 1)
    #expect(m.due == now.addingTimeInterval(600))
}

@Test func corruptedStoreIsBackedUp() throws {
    let url = tempURL()
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("{broken".utf8).write(to: url)
    let store = Store(url: url)
    #expect(FileManager.default.fileExists(atPath: url.path + ".bak"))
    #expect(store.items.count == Content.starter().count)
}

@Test func storeRoundTrip() {
    let url = tempURL()
    let a = Store(url: url)
    a.profile.level = .b2
    a.memory["x"] = Memory.new(now: Date())
    a.save()
    let b = Store(url: url)
    #expect(b.profile.level == .b2)
    #expect(b.memory["x"] != nil)
}

@Test func learnedQuizOnEmptyMemoryUsesNewItems() {
    let store = Store(url: tempURL())
    store.profile.level = .b1
    let quiz = QuizBuilder(store: store).quiz(scope: .learned, count: 6)
    #expect(quiz.count == 6)
    for q in quiz where !q.options.isEmpty && q.kind != .build {
        #expect(q.options.contains(q.answer))
        #expect(Set(q.options).count == q.options.count)
    }
}

@Test func quizDefersAfterThreeCorrectUntilDue() throws {
    let item = Item(id: "review", kind: .word, en: "screen", ru: "экран", example: "", topic: "lesson", level: .b1)
    let store = Store(url: tempURL(), starter: [item])
    let tutor = Tutor(store: store)
    let builder = QuizBuilder(store: store)
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let scopes: [QuizScope] = [.learned, .topic(item.topic)]

    for _ in 0..<2 {
        tutor.record(itemId: item.id, correct: false, skill: "typing", now: now)
    }
    for _ in 0..<2 {
        tutor.record(itemId: item.id, correct: true, skill: "typing", now: now)
    }
    for scope in scopes {
        #expect(builder.quiz(scope: scope, count: 6, now: now).map(\.item.id) == [item.id])
    }

    tutor.record(itemId: item.id, correct: true, skill: "typing", now: now)
    let memory = try #require(store.memory[item.id])
    #expect(memory.reps == 3)
    #expect(!memory.isMastered)
    for scope in scopes {
        #expect(builder.quiz(scope: scope, count: 6, now: memory.due.addingTimeInterval(-1)).isEmpty)
        #expect(builder.quiz(scope: scope, count: 6, now: memory.due).map(\.item.id) == [item.id])
    }

    let fresh = Item(id: "fresh", kind: .word, en: "budget", ru: "бюджет", example: "", topic: "new", level: .b1)
    store.add([fresh])
    #expect(builder.quiz(scope: .learned, count: 2, now: now).map(\.item.id) == [fresh.id])
    store.goal = Goal(title: "Урок", topics: [item.topic], rules: [], now: now)
    #expect(builder.quiz(scope: .learned, count: 2, now: now).map(\.item.id) == [fresh.id])
    store.goal = nil

    tutor.record(itemId: item.id, correct: false, skill: "typing", now: memory.due)
    #expect(store.memory[item.id]?.reps == 0)
    for scope in scopes {
        #expect(builder.quiz(scope: scope, count: 6, now: memory.due).contains { $0.item.id == item.id })
    }
}

@Test func buildQuestionShufflesWords() {
    let store = Store(url: tempURL())
    let item = store.items.first { $0.kind == .phrase && $0.en.split(separator: " ").count >= 4 }!
    let q = QuizBuilder(store: store).question(.build, for: item)
    let tiles = q.options.map { AnswerCheck.normalize($0).joined() }
    let words = AnswerCheck.normalize(q.answer)
    #expect(Set(words).isSubset(of: Set(tiles)))
    #expect((0...2).contains(tiles.count - words.count))
    #expect(QuizBuilder.buildMatches(words.joined(separator: " "), answer: q.answer))
    #expect(!QuizBuilder.buildMatches(words.reversed().joined(separator: " "), answer: q.answer))
}

@Test func barPrefersDueItems() {
    let store = Store(url: tempURL())
    store.profile.level = .a2
    let target = store.items.first { $0.level == .c1 }!
    var m = Memory.new(now: Date(timeIntervalSince1970: 0))
    m.seen = 1
    store.memory[target.id] = m
    #expect(Tutor(store: store).nextForBar(now: Date()).id == target.id)
}

@Test func barSkipsDisabledSets() {
    let store = Store(url: tempURL())
    store.profile.level = .b1
    store.profile.enabledSets = ["words"]
    for _ in 0..<10 {
        let item = Tutor(store: store).nextForBar(now: Date())
        #expect(item.topic == "words")
        store.memory[item.id] = Memory.new(now: Date().addingTimeInterval(9999))
    }
}

@Test func levelTestAllCorrectGivesC1() {
    var t = LevelTest(items: Content.starter())
    while t.next() != nil { t.answer(correct: true) }
    #expect(t.result == .c1)
}

@Test func levelTestAllWrongGivesA2() {
    var t = LevelTest(items: Content.starter())
    while t.next() != nil { t.answer(correct: false) }
    #expect(t.result == .a2)
}

@Test func extractJSONFromNoisyText() {
    let raw = "Sure! Here it is:\n```json\n{\"score\": 4, \"better\": \"x\"}\n```\nBye"
    let data = Claude.extractJSON(raw)
    #expect(data != nil)
    let obj = try? JSONSerialization.jsonObject(with: data!) as? [String: Int]
    #expect(obj == nil || obj?["score"] == 4)
}

@Test func oldProfileWithoutNewKeysKeepsProgress() throws {
    let url = tempURL()
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let json = #"{"items": [], "memory": {"s:x": {"ease":2.5,"interval":1,"reps":1,"due":0,"lapses":0,"seen":1}}, "profile": {"level": "b2"}}"#
    try Data(json.utf8).write(to: url)
    let s = Store(url: url)
    #expect(s.profile.level == .b2)
    #expect(s.memory["s:x"] != nil)
    #expect(!FileManager.default.fileExists(atPath: url.path + ".bak"))
}

@Test func barWithNoItemsDoesNotCrash() {
    let s = Store(url: tempURL())
    s.items = []
    #expect(Tutor(store: s).nextForBar(now: Date()).en.isEmpty == false)
}

@Test func generatedRowsDecodeIndividually() {
    let raw = #"[{"kind":"phrase","en":"A b c","ru":"а","ex":"e","topic":"calls"},{"kind":"idiom","en":"X","ru":"х","ex":"e","topic":"calls"}]"#
    #expect(ContentGenerator.parse(raw, level: .b1, topic: "calls").count == 1)
}

@Test func claudeAPIRequestAttachesImagesBeforeText() throws {
    let img = FileManager.default.temporaryDirectory.appendingPathComponent("eb-\(UUID().uuidString).png")
    try Data([1, 2, 3]).write(to: img)
    let body = Claude.requestBody("hi", images: [img, URL(fileURLWithPath: "/nonexistent.jpg")])
    let content = ((body["messages"] as? [[String: Any]])?.first?["content"] as? [[String: Any]]) ?? []
    #expect(content.count == 2)
    let source = content[0]["source"] as? [String: Any]
    #expect(source?["media_type"] as? String == "image/png")
    #expect(source?["data"] as? String == Data([1, 2, 3]).base64EncodedString())
    #expect(content[1]["text"] as? String == "hi")
}

@Test func claudeAPIResponseJoinsTextAndThrowsOnError() throws {
    let ok = #"{"content":[{"type":"text","text":"{\"a\":"},{"type":"text","text":"1}"}]}"#
    #expect(try Claude.parseResponse(Data(ok.utf8)) == #"{"a":1}"#)
    let bad = #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#
    #expect(throws: ClaudeError.self) { try Claude.parseResponse(Data(bad.utf8)) }
}

@Test func buildTilesHideCapitalAndPunctuation() {
    let store = Store(url: tempURL())
    let item = Item(id: "b1", kind: .phrase, en: "Could you send it again?", ru: "Можете отправить ещё раз?", example: "", topic: "t", level: .b1)
    let q = QuizBuilder(store: store).question(.build, for: item)
    #expect(q.options.contains("could"))
    #expect(!q.options.contains("Could"))
    #expect(!q.options.contains { $0.contains("?") || $0.contains(".") })
    #expect(q.answer == item.en)
    let me = Item(id: "b2", kind: .phrase, en: "I'm on my way.", ru: "Я в пути.", example: "", topic: "t", level: .b1)
    #expect(QuizBuilder(store: store).question(.build, for: me).options.contains("I'm"))
}

// Отдельное тире плиткой не становится — иначе фразу нельзя дособрать до автоотправки
@Test func buildLengthMatchesRealTiles() {
    let store = Store(url: tempURL())
    let item = Item(id: "b3", kind: .phrase, en: "Well — I think so.", ru: "Ну, думаю, да.", example: "", topic: "t", level: .b1)
    let q = QuizBuilder(store: store).question(.build, for: item)
    #expect(q.buildLength == 4)
    #expect(!q.options.contains("—"))
    #expect(QuizBuilder.buildMatches("well I think so", answer: q.answer))
}
