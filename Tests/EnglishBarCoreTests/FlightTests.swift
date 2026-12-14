import Foundation
import Testing
@testable import EnglishBarCore

private func flightStore(_ count: Int, starter: [Item] = []) -> Store {
    let store = Store(url: FileManager.default.temporaryDirectory
        .appendingPathComponent("eb-flight-\(UUID().uuidString)/store.json"), starter: starter)
    let items = (0..<count).map { i in
        Item(id: "f\(i)", kind: .phrase, en: "I need report number \(i) today", ru: "Мне нужен отчёт номер \(i) сегодня",
             example: "", topic: "lesson", level: .b1)
    }
    store.addSet(title: "Урок", items: items)
    return store
}

@Test func flightRoundsDoNotRepeatUntilWholeBaseShown() {
    let store = flightStore(25)
    var s = FlightSession()
    var seen: [String] = []
    for _ in 0..<2 { seen += s.nextRound(store: store, voice: false) { _ in false }.map(\.item.id) }
    #expect(seen.count == 20)
    #expect(Set(seen).count == 20)
    #expect(s.lap == 1)
    // Третий круг: 5 оставшихся, затем новый проход без повторов внутри круга
    let third = s.nextRound(store: store, voice: false) { _ in false }.map(\.item.id)
    #expect(third.count == 10)
    #expect(Set(third).count == 10)
    #expect(Set(seen + third).count == 25)
    #expect(s.lap == 2)
}

@Test func flightNeverAsksSameKindTwiceInRow() {
    let store = flightStore(30)
    var s = FlightSession()
    for _ in 0..<3 {
        let skills = s.nextRound(store: store, voice: true) { _ in true }.map(\.skill)
        for (a, b) in zip(skills, skills.dropFirst()) { #expect(a != b) }
        #expect(Set(skills).count >= 3)
    }
}

@Test func flightSkipsAudioAndVoiceWhenUnavailable() {
    let store = flightStore(20)
    var s = FlightSession()
    let kinds = (0..<2).flatMap { _ in s.nextRound(store: store, voice: false) { _ in false }.map(\.kind) }
    #expect(!kinds.contains(.listening))
    #expect(!kinds.contains(.echo))
    #expect(!kinds.contains(.speaking))
}

@Test func flightUsesOnlyOwnMaterials() {
    let builtIn = (0..<10).map { Item(id: "b\($0)", kind: .word, en: "harbor\($0)", ru: "гавань\($0)", example: "", topic: "travel", level: .b1) }
    let store = flightStore(6, starter: builtIn)
    store.profile.enabledSets.insert("travel")
    #expect(FlightSession.pool(store).allSatisfy { $0.id.hasPrefix("f") })
    var s = FlightSession()
    #expect(s.nextRound(store: store, voice: false) { _ in false }.allSatisfy { $0.item.id.hasPrefix("f") })
}

@Test func flightReadinessAndSummary() {
    let store = flightStore(5)
    let r = FlightReadiness.check(store: store, speechReady: false) { $0.contains("1") }
    #expect(r.items == 5 && r.audioTotal == 5 && r.audioReady == 1)
    #expect(r.canFly && !r.audioComplete)
    #expect(!FlightReadiness.check(store: flightStore(3), speechReady: true) { _ in true }.canFly)

    let start = Date()
    let tutor = Tutor(store: store)
    tutor.record(itemId: "f0", correct: true, skill: "typing", now: start)
    tutor.record(itemId: "f1", correct: false, skill: "meaning", now: start)
    tutor.record(itemId: "f1", correct: false, skill: "retry", now: start)
    let sum = FlightSummary.from(store: store, since: start)
    #expect(sum.answers == 2 && sum.correct == 1 && sum.produced == 1)
    #expect(sum.mistakes == ["f1"])
}

@Test func setRemembersVideoAndSurvivesSync() {
    let store = flightStore(4)
    let item = Item(id: "v1", kind: .phrase, en: "break the ice", ru: "растопить лёд", example: "", topic: "x", level: .b1)
    let key = store.addSet(title: "Видео: Small talk", items: [item], video: "abc123")
    #expect(store.videoID(forSet: key) == "abc123")
    let other = flightStore(0)
    other.merge(store.exportData()!)
    #expect(other.videoID(forSet: key) == "abc123")
    store.removeSet(key)
    #expect(store.videoID(forSet: key) == nil)
}

@Test func oldVideoSetFindsRollerByTitle() {
    let store = flightStore(0)
    store.profile.sources = [VideoSource(url: "u", title: "Канал", videos: [.init(id: "zzz", title: "Small talk at work")])]
    let key = store.addSet(title: "Видео: Small talk at work", items: [])
    #expect(store.videoID(forSet: key) == "zzz")
    #expect(store.videoID(forSet: store.addSet(title: "Урок 2", items: [])) == nil)
}
