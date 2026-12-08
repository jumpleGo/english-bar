import Foundation
import Testing
@testable import EnglishBarCore

@Test func materialParseMakesCustomSet() {
    let raw = #"""
    Here: [{"kind":"word","en":"leverage","ru":"использовать","ex":"We can leverage it.","level":"b2"},
           {"kind":"phrase","en":"Let's leverage what we have.","ru":"Давайте используем то, что есть.","ex":"Let's leverage what we have first.","level":"c1"},
           {"kind":"bad"}]
    """#
    let items = Materials.parse(raw, setKey: "mine:work")
    #expect(items.count == 2)
    #expect(items.allSatisfy { $0.topic == "mine:work" })
    #expect(items[1].level == .c1)
}

@Test func customSetsAppearInTopics() {
    let s = Store(url: FileManager.default.temporaryDirectory.appendingPathComponent("eb-\(UUID().uuidString)/s.json"))
    s.addSet(title: "Мой урок 1", items: [Item(id: "m:x", kind: .word, en: "x", ru: "х", example: "", topic: "", level: .b1)])
    let key = s.topics.first { $0.value == "Мой урок 1" }?.key
    #expect(key != nil)
    #expect(s.profile.enabledSets.contains(key!))
    #expect(s.items.contains { $0.topic == key })
}

@Test func youtubeIdsFromURLs() {
    #expect(YouTube.videoID("https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=10") == "dQw4w9WgXcQ")
    #expect(YouTube.videoID("https://youtu.be/dQw4w9WgXcQ") == "dQw4w9WgXcQ")
    #expect(YouTube.videoID("https://www.youtube.com/shorts/dQw4w9WgXcQ") == "dQw4w9WgXcQ")
    #expect(YouTube.videoID("https://www.youtube.com/@veritasium") == nil)
    #expect(YouTube.playlistID("https://www.youtube.com/playlist?list=PL123abc") == "PL123abc")
}

@Test func channelIdFromHTML() {
    let html = #"<link rel="canonical" href="https://www.youtube.com/channel/UCHnyfMqiRRG1u-2MsSQLbXA">"#
    #expect(YouTube.channelID(fromHTML: html) == "UCHnyfMqiRRG1u-2MsSQLbXA")
}

@Test func rssParsing() {
    let xml = """
    <feed><title>Chan</title><entry><yt:videoId>abc12345678</yt:videoId><title>First &amp; best</title></entry>
    <entry><yt:videoId>def12345678</yt:videoId><title>Second</title></entry></feed>
    """
    let feed = YouTube.parseFeed(xml)
    #expect(feed.title == "Chan")
    #expect(feed.videos.map(\.id) == ["abc12345678", "def12345678"])
    #expect(feed.videos[0].title == "First & best")
}

@Test func timedTextBecomesPlainText() {
    let xml = """
    <timedtext format="3"><body><p t="1" d="2">[Music]</p><p t="3" d="4">We&#39;re no
    strangers</p><p t="5" d="1">We&#39;re no
    strangers</p><p t="6" d="2"><s>to</s><s> love</s></p></body></timedtext>
    """
    #expect(YouTube.parseTimedText(xml) == "We're no strangers to love")
}

private func freshStore() -> Store {
    Store(url: FileManager.default.temporaryDirectory.appendingPathComponent("eb-\(UUID().uuidString)/s.json"))
}

@Test func markKnownPushesFar() {
    let now = Date(timeIntervalSince1970: 0)
    let m = SRS.markKnown(Memory.new(now: now), now: now)
    // «Уже знаю» — не выученное, а заявка: проверка вводом через сутки
    #expect(m.verify == true)
    #expect(!m.isMastered)
    #expect(m.reps == 2)
    #expect(m.due == now.addingTimeInterval(86_400))
}

@Test func masteredLeavesActiveUntilDue() {
    let s = freshStore()
    let item = s.items[0]
    let t = Tutor(store: s)
    t.markKnown(item.id, now: Date())
    #expect(t.learned().contains(item))
    // Подтверждено вводом — уходит в выученные
    t.record(itemId: item.id, correct: true, skill: "typing", now: Date())
    let m = s.memory[item.id]
    #expect(m?.isMastered == true)
    #expect((m?.interval ?? 0) >= 21)
    #expect(m?.verify == nil)
    #expect(!t.learned().contains(item))
    #expect(t.mastered().contains(item))
    for _ in 0..<20 {
        let shown = t.nextForBar(now: Date())
        #expect(shown.id != item.id)
        t.markShown(shown, now: Date())
    }
    // Через 61 день — снова на проверке
    let later = Date().addingTimeInterval(61 * 86_400)
    #expect(t.due(now: later).contains(item))
    #expect(t.learned(now: later).contains(item))
}

@Test func threeCorrectDaysMasters() {
    var m = Memory.new(now: Date(timeIntervalSince1970: 0))
    for _ in 0..<3 { m = SRS.review(m, quality: 4, now: m.due) }
    #expect(m.isMastered)
}

@Test func mistakeOnMasteredReturnsToActive() {
    let s = freshStore()
    let item = s.items[0]
    let t = Tutor(store: s)
    t.markKnown(item.id, now: Date())
    t.record(itemId: item.id, correct: false)
    #expect(!s.memory[item.id]!.isMastered)
    #expect(t.learned().contains(item))
}

@Test func vttToPlainTextDedupesRollingCaptions() {
    let vtt = """
    WEBVTT
    Kind: captions

    00:00:01.000 --> 00:00:02.000 align:start position:0%
    so<00:00:01.200><c> let's</c><c> circle</c>

    00:00:02.000 --> 00:00:03.000
    so let's circle
    back to that

    00:00:03.000 --> 00:00:04.000
    back to that
    [Music]
    """
    #expect(Subtitles.plainText(fromVTT: vtt) == "so let's circle back to that")
}

@Test func nextSkipsRecentlyShownDueItem() {
    let s = freshStore()
    let t = Tutor(store: s)
    var m = Memory.new(now: Date(timeIntervalSince1970: 0)); m.seen = 3
    s.memory[s.items[0].id] = m
    let first = t.nextForBar(now: Date())
    #expect(first.id == s.items[0].id)
    let second = t.nextForBar(now: Date(), excluding: [first.id])
    #expect(second.id != first.id)
}

@Test func hardFeedbackLowersLevelAndRepeatsSoon() {
    let s = freshStore()
    s.profile.level = .b2
    let t = Tutor(store: s)
    let ids = s.items.prefix(3).map(\.id)
    for id in ids { t.markHard(id) }
    #expect(s.profile.level == .b1)
    #expect(s.memory[ids[0]]!.due < Date().addingTimeInterval(3600))
    #expect(s.profile.feedback.isEmpty)
}

@Test func manyKnownRaisesLevel() {
    let s = freshStore()
    s.profile.level = .a2
    let t = Tutor(store: s)
    for id in s.items.prefix(7).map(\.id) { t.markKnown(id) }
    #expect(s.profile.level == .b1)
}

// Длинная сессия: карточки идут по кругу по всей базе, а не по десятку «просроченных»
@Test func longSessionCyclesWholeVocabulary() {
    let s = Store(url: FileManager.default.temporaryDirectory.appendingPathComponent("eb-\(UUID().uuidString)/s.json"))
    let words = (0..<40).map { Item(id: "m:w\($0)", kind: .word, en: "w\($0)", ru: "с\($0)", example: "", topic: "", level: .b1) }
    s.addSet(title: "Урок", items: words)
    let key = s.topics.first { $0.value == "Урок" }!.key
    s.profile.enabledSets = [key]
    let t = Tutor(store: s)
    var now = Date()
    var recent: [String] = []
    var order: [String] = []
    // Три круга: «Дальше» каждую минуту, часть карточек «Знаю», часть «Сложно»
    for i in 0..<120 {
        let it = t.nextForBar(now: now, excluding: Set(recent))
        t.markShown(it, now: now)
        if i % 3 == 0 { t.markKnown(it.id, now: now) }
        recent = Array((recent + [it.id]).suffix(15))
        order.append(it.id)
        now = now.addingTimeInterval(60)
    }
    let ids = Set(words.map(\.id))
    // Первые 40 показов — все слова набора без повторов
    #expect(Set(order.prefix(40)) == ids)
    // И дальше каждые 50 показов охватывают почти всю базу
    #expect(Set(order[40..<90]).count >= 35)
    #expect(Set(order[70..<120]).count >= 35)
}

// Просроченное по-прежнему первым, но показанная без ответа карточка не возвращается сразу
@Test func dueFirstButShownDueDoesNotLoop() {
    let s = Store(url: FileManager.default.temporaryDirectory.appendingPathComponent("eb-\(UUID().uuidString)/s.json"))
    let words = (0..<10).map { Item(id: "m:d\($0)", kind: .word, en: "d\($0)", ru: "д\($0)", example: "", topic: "", level: .b1) }
    s.addSet(title: "Срок", items: words)
    s.profile.enabledSets = [s.topics.first { $0.value == "Срок" }!.key]
    let t = Tutor(store: s)
    let now = Date()
    for w in words {
        t.markShown(w, now: now.addingTimeInterval(-86_400))
        t.markKnown(w.id, proven: true, now: now.addingTimeInterval(-86_400))
    }
    t.markHard("m:d3", now: now.addingTimeInterval(-3600))
    // d3 просрочено и не показывалось после срока — первым
    #expect(t.nextForBar(now: now).id == "m:d3")
    t.markShown(words[3], now: now)
    #expect(t.nextForBar(now: now.addingTimeInterval(60)).id != "m:d3")
    // Ошибка снова — вернётся через 10 минут
    t.markHard("m:d3", now: now)
    #expect(t.nextForBar(now: now.addingTimeInterval(700)).id == "m:d3")
}
