import Foundation
import Testing
@testable import EnglishBarCore

private func mk() -> Store {
    Store(url: FileManager.default.temporaryDirectory.appendingPathComponent("eb-\(UUID().uuidString)/s.json"))
}

@Test func mergeTakesMoreReviewedMemoryAndUnionsSets() throws {
    let mac = mk(), phone = mk()
    let a = mac.items[0].id, b = mac.items[1].id
    var m1 = Memory.new(now: Date()); m1.seen = 5; m1.interval = 20
    var m2 = Memory.new(now: Date()); m2.seen = 1
    mac.memory[a] = m1
    phone.memory[a] = m2
    phone.memory[b] = m1
    mac.addSet(title: "Урок 1", items: [Item(id: "m:new", kind: .word, en: "brand new", ru: "новенький", example: "", topic: "", level: .b1)])

    phone.merge(try #require(mac.exportData()))
    #expect(phone.memory[a]?.seen == 5)
    #expect(phone.memory[b]?.seen == 5)
    #expect(phone.items.contains { $0.en == "brand new" })
    #expect(phone.profile.customSets.values.contains("Урок 1"))

    mac.merge(try #require(phone.exportData()))
    #expect(mac.memory[b]?.seen == 5)
}

@Test func mergeIgnoresGarbage() {
    let s = mk()
    let before = s.items.count
    s.merge(Data("nope".utf8))
    #expect(s.items.count == before)
}

@Test func mergeBringsVideoSources() throws {
    let mac = mk(), phone = mk()
    mac.profile.sources = [VideoSource(url: "https://youtube.com/@x", title: "X", videos: [YouTube.Video(id: "abc12345678", title: "v")])]
    phone.merge(try #require(mac.exportData()))
    #expect(phone.profile.sources.map(\.title) == ["X"])
    // Повторная синхронизация не дублирует и обновляет список роликов
    mac.profile.sources[0].videos.append(YouTube.Video(id: "def12345678", title: "w"))
    phone.merge(try #require(mac.exportData()))
    #expect(phone.profile.sources.count == 1)
    #expect(phone.profile.sources[0].videos.count == 2)
}
