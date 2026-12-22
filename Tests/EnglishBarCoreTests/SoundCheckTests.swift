import Foundation
import Testing
@testable import EnglishBarCore

private let lexicon = SoundLexicon(cmudict: """
bad B AE1 D
i AY1
ship SH IH1 P
the DH AH0
the(2) DH IY0
think TH IH1 NG K
week W IY1 K
""")
private let sounds = ["_", "b", "æ", "d", "t", "aɪ", "ʃ", "ɪ", "iː", "p", "ð", "ə", "i", "θ", "s", "ŋ", "k", "w", "v", "z", "n", "ɛ"]
private let vocab = Dictionary(uniqueKeysWithValues: sounds.enumerated().map { ($1, $0) })

// Искусственная запись: каждый звук — два уверенных кадра и пустой кадр
private func spoken(_ s: String) -> [Float] {
    var out: [Float] = []
    for p in s.split(separator: " ") {
        for name in [String(p), String(p), "_"] {
            out += sounds.map { $0 == name ? Float(log(0.9)) : Float(log(0.1 / Double(sounds.count - 1))) }
        }
    }
    return out
}

private func check(_ text: String, _ said: String, ref: String? = nil) -> SoundReport {
    let run: (String) -> SoundCheck.Analysis = {
        SoundCheck.analyze(text, logp: spoken($0), width: sounds.count, vocab: vocab, blank: 0, lexicon: lexicon)
    }
    return SoundCheck.report(run(said), reference: ref.map(run))
}

private let good = "aɪ θ ɪ ŋ k ð ə w iː k"

@Test func cleanPhraseHasNoSlips() {
    let r = check("I think the week.", good, ref: good)
    #expect(r.score == 100 && r.slips.isEmpty && !r.offPhrase)
    #expect(r.tested["TH"] == 1)
}

@Test func swappedSoundsAreNamed() {
    let r = check("I think the week", "aɪ s ɪ ŋ k ð ə v iː k", ref: good)
    #expect(r.slips == [SoundSlip(word: "think", sound: "TH", got: "s"), SoundSlip(word: "week", sound: "W", got: "v")])
    #expect(check("ship", "ʃ iː p").slips.first?.got == "iː")
}

// Если эталон звучит так же, к ученику не придираемся
@Test func referenceCancelsBias() {
    #expect(check("bad", "b æ t", ref: "b æ t").slips.isEmpty)
    #expect(!check("bad", "b æ t", ref: "b æ d").slips.isEmpty)
}

@Test func secondDictionaryVariantIsFine() {
    #expect(check("the week", "ð i w iː k").slips.isEmpty)
}

@Test func missingWordAndOtherPhrase() {
    #expect(check("I think the week", "aɪ θ ɪ ŋ k w iː k").missing == ["the"])
    #expect(check("I think the week", "b æ d b æ d b æ d").offPhrase)
}

@Test func unknownWordIsNotJudged() {
    let r = check("ship fomo", "ʃ ɪ p")
    #expect(r.words.map(\.word) == ["ship", "fomo"] && r.words[1].slips.isEmpty)
}

@Test func loopDrillsWordThenReturnsToPhrase() {
    var l = SoundLoop()
    let slip = SoundSlip(word: "think", sound: "TH", got: "s")
    let bad = check("I think the week", "aɪ s ɪ ŋ k ð ə w iː k", ref: good)
    l.phrase(bad)
    #expect(l.step == .word(slip))
    l.word(check("think", "s ɪ ŋ k"))
    #expect(l.step == .word(slip))
    l.word(check("think", "θ ɪ ŋ k"))
    #expect(l.step == .phrase && l.round == 2)
    l.phrase(check("I think the week", good, ref: good))
    #expect(l.step == .done(clean: true))
}

@Test func loopNeverGetsStuck() {
    var l = SoundLoop()
    let bad = check("I think the week", "aɪ s ɪ ŋ k ð ə w iː k", ref: good), word = check("think", "s ɪ ŋ k")
    for _ in 0..<40 { if l.step == .phrase { l.phrase(bad) } else { l.word(word) } }
    #expect(l.step == .done(clean: false))
}

@Test func profileRanksWeakSoundsAndShowsTrend() {
    let now = Date()
    let a = { (days: Double, slips: Int) in
        SpeechAttempt(t: now.addingTimeInterval(-days * 86_400), id: "x", lang: "en", score: 50, heard: "", weak: [],
                      tested: ["TH": 4, "W": 4], slips: (0..<slips).map { _ in SoundSlip(word: "think", sound: "TH", got: "s") })
    }
    let p = AccentProfile(attempts: [a(20, 4), a(1, 2)], now: now)
    #expect(p.rows.first == .init(sound: "TH", tried: 4, missed: 2, clean: 50, before: 0))
    #expect(p.weak == ["TH"])
}

@Test func trainingUsesOwnMaterialsWithWeakSounds() {
    let s = Store(url: FileManager.default.temporaryDirectory.appendingPathComponent("eb-\(UUID().uuidString)/s.json"))
    s.addSet(title: "Мой урок", items: ["the ship", "bad ship", "I think", "bad week"].map {
        Item(id: $0, kind: .phrase, en: $0, ru: "", example: "", topic: "", level: .b1)
    })
    let slips = Array(repeating: SoundSlip(word: "think", sound: "TH", got: "s"), count: 3)
    let p = AccentProfile(attempts: [SpeechAttempt(t: Date(), id: "x", lang: "en", score: 0, heard: "", weak: [], tested: ["TH": 3], slips: slips)])
    let picked = p.pick(3, store: s, lexicon: lexicon)
    #expect(picked.first?.en == "I think")
    #expect(picked.allSatisfy { s.profile.customSets[$0.topic] != nil })
}

@Test func everyJudgedSoundHasTip() {
    #expect(SoundCheck.judged.allSatisfy { SoundGuide.tips[$0] != nil })
}

// Неразборчивое слово отрабатывается первым
@Test func loopStartsWithLostWord() {
    var l = SoundLoop()
    l.phrase(check("I think the week", "aɪ s ɪ ŋ k ð ə", ref: good))
    #expect(l.step == .word(SoundSlip(word: "week", sound: "", got: "")))
    l.word(check("week", "w iː k"))
    #expect(l.step == .word(SoundSlip(word: "think", sound: "TH", got: "s")))
}
