import Foundation
import Testing
@testable import EnglishBarCore

private let boundsNow = Date(timeIntervalSince1970: 1_000)

private func boundsMemory(_ interval: Int, _ ease: Double = 2.5) -> Memory {
    Memory(ease: ease, interval: interval, reps: 2, due: boundsNow,
           lapses: 3, seen: 8, shown: boundsNow)
}

private func boundsSerializable(_ m: Memory) throws {
    #expect((0...365_000).contains(m.interval))
    #expect(m.ease.isFinite && m.ease >= 1.3)
    #expect(m.due.timeIntervalSinceReferenceDate.isFinite)
    #expect(m.due <= Date.distantFuture)
    let data = try JSONEncoder().encode(m)
    #expect(try JSONDecoder().decode(Memory.self, from: data) == m)
}

@Test func srsBoundsEdgesAndInvalidProducts() throws {
    let cases: [(Int, Double, Int)] = [
        (364_999, 1, 364_999), (365_000, 1, 365_000),
        (200_000, 2, 365_000), (2, 1.25, 3),
        (42, -2, 42), (42, -0.001, 42), (365_001, -1, 365_000), (Int.min, 2, 0),
        (42, -.greatestFiniteMagnitude, 42),
        (42, .greatestFiniteMagnitude, 365_000), (0, .greatestFiniteMagnitude, 0)
    ]
    for (interval, ease, expected) in cases {
        let r = SRS.review(boundsMemory(interval, ease), quality: 5, now: boundsNow)
        #expect(r.interval == expected)
        #expect(r.reps == 3 && r.seen == 9 && r.lapses == 3)
        #expect(r.shown == boundsNow)
        #expect(r.due == boundsNow.addingTimeInterval(Double(expected) * 86_400))
        try boundsSerializable(r)
    }
}

@Test func srsBoundsNonfiniteEase() throws {
    for ease in [Double.nan, .infinity, -.infinity] {
        for quality in [1, 5] {
            let r = SRS.review(boundsMemory(6, ease), quality: quality, now: boundsNow)
            #expect(r.interval == (quality == 5 ? 15 : 0))
            #expect(abs(r.ease - (quality == 5 ? 2.6 : 2.3)) < 1e-12)
            try boundsSerializable(r)
        }
    }
}

@Test func srsBoundsDateCeiling() throws {
    for reps in [0, 1, 2] {
        var m = boundsMemory(365_000)
        m.reps = reps
        let r = SRS.review(m, quality: 4, now: Date.distantFuture.addingTimeInterval(-300))
        #expect(r.due == Date.distantFuture)
        #expect(r.interval == [1, 6, 365_000][reps])
        try boundsSerializable(r)
    }
}

@Test func srsBoundsShortSeries() throws {
    for (quality, intervals) in [(4, [1, 6, 15, 38, 95]), (5, [1, 6, 16, 45, 131])] {
        var m = Memory.new(now: boundsNow)
        for (i, interval) in intervals.enumerated() {
            m = SRS.review(m, quality: quality, now: boundsNow)
            #expect(m.interval == interval)
            #expect(m.reps == i + 1 && m.seen == i + 1 && m.lapses == 0)
            #expect(abs(m.ease - (2.5 + (quality == 5 ? Double(i + 1) * 0.1 : 0))) < 1e-12)
            #expect(m.due == boundsNow.addingTimeInterval(Double(interval) * 86_400))
            try boundsSerializable(m)
        }
    }
}

@Test func srsBoundsSavedIntMaxAndMistakeKeepMemory() throws {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent(".build/srs-bounds-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: url) }
    let store = Store(url: url)
    let id = store.items[0].id, other = store.items[1].id
    store.profile.feedback = [true, false]
    store.memory[id] = boundsMemory(Int.max)
    store.memory[other] = boundsMemory(60)
    store.log = [Answer(t: boundsNow, id: other, skill: "meaning", ok: true, picked: "old")]
    store.save()
    let loaded = Store(url: url)
    #expect(loaded.memory == store.memory && loaded.log == store.log)
    #expect(loaded.memory[id]?.interval == Int.max)
    #expect(!FileManager.default.fileExists(atPath: url.path + ".bak"))
    let tutor = Tutor(store: loaded)
    tutor.record(itemId: id, correct: true, skill: "meaning", now: boundsNow)
    let grown = try #require(loaded.memory[id])
    #expect(grown.interval == 365_000)
    try boundsSerializable(grown)
    tutor.record(itemId: id, correct: false, skill: "meaning", now: boundsNow)
    let failed = try #require(loaded.memory[id])
    #expect(failed.interval == 0 && failed.reps == 0)
    #expect(failed.lapses == grown.lapses + 1 && failed.seen == grown.seen + 1)
    #expect(failed.shown == grown.shown && abs(failed.ease - 2.3) < 1e-12)
    #expect(failed.due == boundsNow.addingTimeInterval(600))
    #expect(loaded.memory[other] == store.memory[other])
    #expect(loaded.log.count == 3 && loaded.log[0] == store.log[0])
    #expect(loaded.log[1].ok && !loaded.log[2].ok)
    #expect(loaded.profile.feedback == store.profile.feedback)
    try boundsSerializable(failed)
    loaded.save()
    let reloaded = Store(url: url)
    #expect(reloaded.memory == loaded.memory && reloaded.log == loaded.log)
    #expect(reloaded.profile.feedback == store.profile.feedback)
}
