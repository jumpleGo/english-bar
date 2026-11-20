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
