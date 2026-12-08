import Foundation
import Testing
@testable import EnglishBarCore

private func store() -> Store {
    Store(url: FileManager.default.temporaryDirectory.appendingPathComponent("eb-\(UUID().uuidString)/s.json"))
}

@Test func trapsBecomeOptions() {
    let qb = QuizBuilder(store: store())
    let traps = ["I was running late", "I'm run late", "I'm running later"]
    let o = qb.options(correct: "I'm running late", traps: traps, from: ["A", "B", "C", "D"])
    #expect(o.count == 4)
    #expect(o.contains("I'm running late"))
    #expect(o.filter { traps.contains($0) }.count >= 2)
}

@Test func badTrapsAreDroppedAndRefilled() {
    let qb = QuizBuilder(store: store())
    let o = qb.options(correct: "I'm running late", traps: ["I'm running late", "I was late", "I was late"], from: ["I'm running out", "See you tomorrow"])
    #expect(o.count == 4)
    #expect(Set(o).count == 4)
    #expect(o.contains("I was late"))
}

@Test func withoutTrapsNearestWordsWin() {
    let qb = QuizBuilder(store: store())
    let pool = ["I'm running out", "See you tomorrow", "Nice weather", "Big dog barks", "Call me back", "No way", "Where is it", "Good night", "Thank you"]
    let o = qb.options(correct: "I'm running late", traps: nil, from: pool)
    #expect(o.contains("I'm running out"))
}

@Test func trapsApplyFromClaude() {
    let s = store()
    s.items = [Item(id: "x1", kind: .phrase, en: "I'm late", ru: "Я опаздываю", example: "", topic: "t", level: .b1)]
    let raw = #"[{"id":"x1","traps":["I was late","I'm later","I'm lately"],"trapsRu":["Я опоздал","Я позже","Я недавно"]}]"#
    #expect(Explainer.applyTraps(raw, to: s) == 1)
    #expect(s.items[0].traps?.count == 3)
    #expect(s.items[0].trapsRu?.first == "Я опоздал")
}

@Test func fallbackPrefersSimilarOverUnrelated() {
    let qb = QuizBuilder(store: store())
    let pool = ["ничего особенного", "больше ничего не смогу сделать для тебя сегодня", "собака", "не так уж важно", "погода", "ничего не поделаешь", "я опаздываю на встречу из-за пробок"]
    for _ in 0..<20 {
        let o = qb.options(correct: "ничего страшного", traps: nil, from: pool)
        // Самые похожие всегда есть, длинные чужие фразы — никогда; остальное разводит штраф за сходство вариантов
        #expect(o.count == 4)
        #expect(o.contains("ничего особенного") && o.contains("ничего не поделаешь"))
        #expect(!o.contains("я опаздываю на встречу из-за пробок"))
        #expect(!o.contains("больше ничего не смогу сделать для тебя сегодня"))
    }
}

@Test func fallbackPrefersSameTopic() {
    let qb = QuizBuilder(store: store())
    let o = qb.options(correct: "deadline", traps: nil, from: ["kitten", "meeting", "invoice", "summary", "sandwich"], sameTopic: ["meeting", "invoice", "summary"])
    #expect(Set(o) == ["deadline", "meeting", "invoice", "summary"])
}

@Test func oldTrapsAreRegeneratedAndVersioned() {
    var it = Item(id: "x", kind: .phrase, en: "not a big deal", ru: "ничего страшного", example: "", topic: "t", level: .b1)
    #expect(Explainer.needsTraps(it))
    it.traps = ["a", "b", "c"]; it.trapsRu = ["а", "б", "в"]
    #expect(Explainer.needsTraps(it))
    it.trapsV = Explainer.trapsVersion
    #expect(!Explainer.needsTraps(it))
    let s = store()
    s.items = [Item(id: "x1", kind: .phrase, en: "I'm late", ru: "Я опаздываю", example: "", topic: "t", level: .b1)]
    _ = Explainer.applyTraps(#"[{"id":"x1","traps":["I was late","I'm later"]}]"#, to: s)
    #expect(s.items[0].trapsV == Explainer.trapsVersion)
    #expect(!Explainer.needsTraps(s.items[0]))
}

@Test func syncTakesNewerTraps() {
    let mac = store(), phone = store()
    var old = Item(id: "x", kind: .phrase, en: "not a big deal", ru: "ничего страшного", example: "", topic: "t", level: .b1)
    old.traps = ["old"]; old.trapsRu = ["старое"]
    var new = old
    new.traps = ["not a big chance"]; new.trapsRu = ["ничего особенного"]; new.trapsV = Explainer.trapsVersion
    phone.items = [old]; mac.items = [new]
    phone.merge(mac.exportData()!)
    #expect(phone.items[0].traps == ["not a big chance"])
    mac.merge({ let p = store(); p.items = [old]; return p.exportData()! }())
    #expect(mac.items[0].traps == ["not a big chance"])
}

@Test func fiveTrapsRotateBetweenCalls() {
    let qb = QuizBuilder(store: store())
    let traps = ["I was late", "I'm later", "I'm lately", "I am lately", "I late"]
    var sets = Set<Set<String>>()
    for _ in 0..<30 {
        let o = qb.options(correct: "I'm late", traps: traps, from: ["See you", "No way"])
        #expect(o.count == 4)
        #expect(o.filter { traps.contains($0) }.count == 3)
        sets.insert(Set(o))
    }
    #expect(sets.count >= 3)
}
