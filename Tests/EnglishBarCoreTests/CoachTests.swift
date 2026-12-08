import Foundation
import Testing
@testable import EnglishBarCore

private func tmpStore() -> Store {
    Store(url: FileManager.default.temporaryDirectory.appendingPathComponent("eb-\(UUID().uuidString)/s.json"))
}

private func goalSet(_ s: Store) -> String {
    let items = (0..<12).map { Item(id: "goal:\($0)", kind: .phrase, en: "goal phrase number \($0)", ru: "цель \($0)", example: "", topic: "", level: .b1) }
    return s.addSet(title: "Урок: условные", items: items)
}

private func matchingCoachStore() -> Store {
    let store = Store(url: FileManager.default.temporaryDirectory
        .appendingPathComponent("eb-matching-coach-\(UUID().uuidString)/s.json"), starter: [])
    for (index, pair) in [("report", "отчёт"), ("screen", "экран"),
                          ("deadline", "срок"), ("budget", "бюджет")].enumerated() {
        store.addSet(title: "Урок \(index)", items: [Item(id: "matching-coach:\(index)", kind: .word,
            en: pair.0, ru: pair.1, example: "", topic: "", level: .b1)])
    }
    return store
}

// Для границ статистики нужен журнал, без многократного увеличения интервалов SRS одного слова.
private func matchingCoachLogAnswers(_ store: Store, skill: String, total: Int, correct: Int) {
    store.log += (0..<total).map { index in
        Answer(t: Date(), id: store.items[index % store.items.count].id, skill: skill, ok: index < correct)
    }
}

@Test func matchingCoachReportsMistakesFromRealTasks() throws {
    let store = matchingCoachStore()
    #expect(store.profile.customSets.count == 4)
    #expect(store.items.count == 4)
    for _ in 0..<3 {
        guard case .matching(var state) = QuizBuilder(store: store).matchingTask(for: store.items[0]) else {
            Issue.record("Ожидалось настоящее задание из четырёх пар"); return
        }
        #expect(state.items.count == 4)
        state.dontKnow()
        let emitted = state.recordResult(in: store)
        let result = try #require(emitted)
        #expect(result.count == 4)
        #expect(result.allSatisfy { !$0.ok })
    }
    #expect(store.log.count == 12)
    #expect(store.log.allSatisfy { $0.skill == "matching" && !$0.ok })
    #expect(store.plan == nil)
    let coach = Coach(store: store)
    let stat = try #require(coach.skillStats()["matching"])
    #expect(stat.total == 12 && stat.ok == 0)
    let topics = coach.topicStats()
    #expect(topics.count == 4)
    #expect(topics.values.allSatisfy { $0.total == 3 && $0.ok == 0 })
    #expect(coach.weakTopics().isEmpty)
    #expect(coach.weakSkills().isEmpty)
    let insight = coach.insight()
    print("MATCHING_COACH_REPRO: answers=\(store.log.count), skill=matching, topics=\(topics.count)x3, accuracy=\(Int(stat.accuracy * 100))%, insight=\(insight)")
    #expect(insight == "Слабее всего сопоставление слов и переводов (0%) — повторите слова, в которых были ошибки.")
}

@Test func matchingCoachRequiresFiveAnswers() throws {
    for count in [4, 5] {
        let store = matchingCoachStore()
        matchingCoachLogAnswers(store, skill: "matching", total: count, correct: 0)
        let coach = Coach(store: store)
        let stat = try #require(coach.skillStats()["matching"])
        #expect(stat.total == count && stat.ok == 0)
        #expect(coach.weakTopics().isEmpty)
        #expect(coach.weakSkills().isEmpty)
        if count == 4 {
            #expect(coach.insight() == "Пройдите пару тестов — подстрою под вас.")
        } else {
            #expect(coach.insight() == "Слабее всего сопоставление слов и переводов (0%) — повторите слова, в которых были ошибки.")
        }
    }
}

@Test func matchingCoachAccuracyBoundaryUsesRecentSkillStats() throws {
    for correct in [70, 69] {
        let store = matchingCoachStore()
        // Старые верные пары вне окна: подсказка должна брать точность из skillStats.
        matchingCoachLogAnswers(store, skill: "matching", total: 100, correct: 100)
        matchingCoachLogAnswers(store, skill: "card", total: 300, correct: 300)
        matchingCoachLogAnswers(store, skill: "matching", total: 100, correct: correct)
        let coach = Coach(store: store)
        let stat = try #require(coach.skillStats()["matching"])
        #expect(store.log.count == 500)
        #expect(stat.total == 100 && stat.ok == correct)
        #expect(coach.weakSkills().isEmpty)
        let insight = coach.insight()
        if correct == 70 {
            #expect(!insight.contains("сопоставление слов и переводов"))
            #expect(!insight.contains("Слабее всего"))
        } else {
            #expect(insight.hasPrefix("Слабее всего сопоставление слов и переводов (69%) — повторите слова, в которых были ошибки."))
            #expect(!insight.contains("таких заданий будет больше"))
        }
    }
}

@Test func matchingCoachSelectsWeakestSkillInBothDirections() {
    for (matchingCorrect, listeningCorrect) in [(2, 4), (4, 2), (2, 2)] {
        let store = matchingCoachStore()
        matchingCoachLogAnswers(store, skill: "matching", total: 10, correct: matchingCorrect)
        matchingCoachLogAnswers(store, skill: "listening", total: 10, correct: listeningCorrect)
        let coach = Coach(store: store)
        #expect(coach.weakSkills() == [.listening])
        let insight = coach.insight()
        if matchingCorrect < listeningCorrect {
            #expect(insight.hasPrefix("Слабее всего сопоставление слов и переводов (20%) — повторите слова, в которых были ошибки."))
            #expect(!insight.contains("таких заданий будет больше"))
        } else {
            #expect(insight.hasPrefix("Слабее всего на слух (20%) — таких заданий будет больше."))
            #expect(!insight.contains("сопоставление слов и переводов"))
        }
    }
}

@Test func matchingCoachPreservesOrdinaryWeakSkillsAndIgnoresUnknown() {
    let store = matchingCoachStore()
    matchingCoachLogAnswers(store, skill: "build", total: 10, correct: 3)
    matchingCoachLogAnswers(store, skill: "listening", total: 10, correct: 5)
    matchingCoachLogAnswers(store, skill: "meaning", total: 10, correct: 7)
    let coach = Coach(store: store)
    let before = coach.weakSkills()
    #expect(before == [.build, .listening])
    matchingCoachLogAnswers(store, skill: "matching", total: 10, correct: 2)
    matchingCoachLogAnswers(store, skill: "unknown", total: 10, correct: 0)
    matchingCoachLogAnswers(store, skill: "card", total: 10, correct: 0)
    #expect(coach.weakSkills() == before)
    #expect(coach.insight().hasPrefix("Слабее всего сопоставление слов и переводов (20%) — повторите слова, в которых были ошибки."))
    #expect(!coach.insight().contains("таких заданий будет больше"))
}

@Test func answersAreLoggedWithSkill() {
    let s = tmpStore()
    let id = s.items[0].id
    Tutor(store: s).record(itemId: id, correct: false, skill: "listening", picked: "x")
    Tutor(store: s).markHard(id)
    #expect(s.log.count == 2)
    #expect(s.log[0].skill == "listening" && s.log[0].picked == "x" && !s.log[0].ok)
    #expect(s.log[1].skill == "card")
}

@Test func weakSkillAndTopicsDetected() {
    let s = tmpStore()
    let t = Tutor(store: s)
    let a = s.items.filter { $0.topic == s.items[0].topic }.prefix(12)
    for it in a { t.record(itemId: it.id, correct: false, skill: "listening") }
    for it in a { t.record(itemId: it.id, correct: true, skill: "meaning") }
    let c = Coach(store: s)
    #expect(c.weakSkills().first == .listening)
    #expect(c.insight().contains("на слух"))
    // Сильная тема: 10+ верных подряд
    let other = s.items.first { $0.topic != s.items[0].topic }!.topic
    for _ in 0..<3 { for it in s.items.filter({ $0.topic == other }).prefix(5) { t.record(itemId: it.id, correct: true, skill: "meaning") } }
    #expect(c.strongTopics().contains(other))
}

@Test func weakSkillAppearsMoreInQuiz() {
    let s = tmpStore()
    let t = Tutor(store: s)
    for it in s.items.prefix(20) { t.record(itemId: it.id, correct: false, skill: "build") }
    var b = QuizBuilder(store: s)
    b.speakingEnabled = false
    let kinds = b.quiz(scope: .learned, count: 10).map(\.kind)
    #expect(kinds.filter { $0 == .build || $0 == .meaning }.count >= 3)
}

@Test func goalTakesShareOfQuizAndBar() {
    let s = tmpStore()
    let key = goalSet(s)
    s.goal = Goal(title: "Условные", topics: [key], rules: [])
    let t = Tutor(store: s)
    for it in s.items.filter({ $0.topic != key }).prefix(30) { t.record(itemId: it.id, correct: true, skill: "meaning") }
    let qs = QuizBuilder(store: s).quiz(scope: .learned, count: 10)
    let goalCount = qs.filter { $0.item.topic == key }.count
    #expect(goalCount == 6)
    var always = Tutor(store: s); always.roll = { 0 }
    #expect(always.nextForBar(now: Date()).topic == key)
    var never = Tutor(store: s); never.roll = { 0.99 }
    #expect(never.nextForBar(now: Date()).topic != key)
}

@Test func goalWithRuleUsesDrills() {
    let s = tmpStore()
    let key = goalSet(s)
    s.addGrammar(rules: [GrammarRule(id: "r:cond", title: "Conditionals", summary: "", examples: [])],
                 drills: (0..<8).map { Drill(id: "d:\($0)", ruleId: "r:cond", prompt: "If I ___ \($0)", options: ["were", "was"], answer: "were", explain: "", full: "If I were") })
    s.goal = Goal(title: "Условные", topics: [key], rules: ["r:cond"])
    let qs = QuizBuilder(store: s).quiz(scope: .learned, count: 10)
    #expect(qs.filter { $0.kind == .grammar }.count == 3)
    #expect(qs.filter { $0.item.topic == key }.count == 3)
    #expect(Coach(store: s).goalProgress(s.goal!) == 0)
}

@Test func coachApplyAddsPlanItemsDrills() {
    let s = tmpStore()
    s.addGrammar(rules: [GrammarRule(id: "r:pp", title: "Present perfect", summary: "", examples: [])], drills: [])
    let raw = #"""
    {"summary":"Слабо на слух.","focus":["слух"],
     "items":[{"kind":"phrase","en":"I've just jumped on the call","ru":"Я только подключился","ex":"Sorry, I've just jumped on the call."}],
     "rules":[],"drills":[{"rule":"pp","prompt":"I ___ already sent it","options":["have","has","had"],"answer":"have","explain":"I have","full":"I have already sent it"},
                          {"rule":"unknown","prompt":"x ___","options":["a","b"],"answer":"a"}]}
    """#
    #expect(Coach(store: s).apply(raw))
    #expect(s.plan?.summary == "Слабо на слух.")
    #expect(s.items.contains { $0.en == "I've just jumped on the call" && s.topics[$0.topic] == "Фокус от тренера" })
    #expect(s.drills.count == 1)
}

@Test func logGoalPlanSurviveSyncAndSave() {
    let a = tmpStore(), b = tmpStore()
    Tutor(store: a).record(itemId: a.items[0].id, correct: true, skill: "meaning")
    a.goal = Goal(title: "G", topics: ["calls"], rules: [])
    a.plan = CoachPlan(date: Date(), summary: "ok", focus: [])
    b.merge(a.exportData()!)
    b.merge(a.exportData()!)
    #expect(b.log.count == 1 && b.goal?.title == "G" && b.plan?.summary == "ok")
    b.save()
    let c = Store(url: b.url)
    #expect(c.log.count == 1 && c.goal?.title == "G")
}

@Test func saveKeepsOtherWritersProgress() {
    let a = tmpStore()
    a.save()
    let b = Store(url: a.url)
    Tutor(store: a).record(itemId: a.items[0].id, correct: true, skill: "meaning")
    a.goal = Goal(title: "G", topics: [], rules: [])
    a.save()
    // b загружен до изменений a и сохраняется позже — ничего из a не должно пропасть
    Tutor(store: b).record(itemId: b.items[1].id, correct: false, skill: "build")
    b.save()
    let c = Store(url: a.url)
    #expect(c.log.count == 2)
    #expect(c.goal?.title == "G")
    #expect(c.day(Date())["answers"] == 1)
}

@Test func multipleGoalsAndHistory() {
    let s = tmpStore()
    let k1 = goalSet(s)
    let k2 = s.addSet(title: "Урок 2", items: (0..<6).map { Item(id: "two:\($0)", kind: .phrase, en: "second goal phrase \($0)", ru: "в \($0)", example: "", topic: "", level: .b1) })
    s.addGoal(Goal(title: "A", topics: [k1], rules: []), replace: false)
    s.addGoal(Goal(title: "B", topics: [k2], rules: [], now: Date().addingTimeInterval(1)), replace: false)
    let c = Coach(store: s)
    #expect(c.activeGoals().count == 2)
    #expect(Set(c.activeGoal()!.topics) == [k1, k2])
    let qs = QuizBuilder(store: s).quiz(scope: .learned, count: 10)
    #expect(qs.filter { $0.item.topic == k1 || $0.item.topic == k2 }.count == 6)
    s.addGoal(Goal(title: "C", topics: [k1], rules: [], now: Date().addingTimeInterval(2)), replace: true)
    #expect(c.activeGoals().map(\.title) == ["C"])
    #expect(s.goals.count == 3)
    s.save()
    #expect(Store(url: s.url).goals.count == 3)
}

@Test func reviewPromptIncludesSpeaking() {
    let s = Store(url: FileManager.default.temporaryDirectory.appendingPathComponent("eb-\(UUID().uuidString)/s.json"))
    let now = Date()
    s.speech = (0..<5).map { SpeechAttempt(t: now.addingTimeInterval(Double(-$0) * 60), id: "x", lang: "en", score: 50, heard: "tree", weak: ["three"]) }
    let p = Coach(store: s).reviewPrompt(now: now)
    #expect(p.contains("often misheard"))
    #expect(p.contains("three"))
    let st = Coach(store: s).speechStats(now: now)
    #expect(st.avg == 50)
    #expect(st.weak.first?.word == "three")
}

@Test func reviewPromptSkipsSpeakingWithFewAttempts() {
    let s = Store(url: FileManager.default.temporaryDirectory.appendingPathComponent("eb-\(UUID().uuidString)/s.json"))
    s.speech = [SpeechAttempt(t: Date(), id: "x", lang: "en", score: 50, heard: "", weak: ["a"])]
    #expect(!Coach(store: s).reviewPrompt().contains("often misheard"))
}

@Test func applySpeakingCreatesSet() {
    let s = Store(url: FileManager.default.temporaryDirectory.appendingPathComponent("eb-\(UUID().uuidString)/s.json"))
    let raw = #"{"summary":"ok","focus":[],"items":[],"speaking":{"summary":"Звук th.","items":[{"kind":"phrase","en":"Three things","ru":"Три вещи","ex":"Three things matter."}]}}"#
    #expect(Coach(store: s).apply(raw))
    #expect(s.plan?.speaking == "Звук th.")
    #expect(s.topics.values.contains("Произношение от тренера"))
}

@Test func chatMessagesGoIntoReview() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = Store(url: dir.appendingPathComponent("store.json"))
    let coach = Coach(store: store)
    let now = Date()
    let line = #"{"t":\#(now.timeIntervalSince1970 - 60),"text":"I want that you make it faster"}"# + "\n"
        + #"{"t":\#(now.timeIntervalSince1970 - 40 * 86_400),"text":"old message here"}"# + "\n"
    try line.write(to: coach.chatURL, atomically: true, encoding: .utf8)
    #expect(coach.chatMessages(now: now).count == 1)
    let prompt = coach.reviewPrompt(now: now)
    #expect(prompt.contains("I want that you make it faster"))
    #expect(prompt.contains("\"writing\""))
    #expect(coach.answersSinceReview == 1)
    #expect(coach.apply(#"{"summary":"ок","focus":[],"writing":"want that → want you to"}"#))
    #expect(store.plan?.writing == "want that → want you to")
}

@Test func speechWeakSkipsSingleLetters() {
    let s = Store(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json"))
    s.speech = [SpeechAttempt(t: Date(), id: "x", lang: "en", score: 50, heard: "", weak: ["w", "through"]),
                SpeechAttempt(t: Date(), id: "x", lang: "en", score: 50, heard: "", weak: ["w", "through"])]
    #expect(Coach(store: s).speechStats().weak.map(\.word) == ["through"])
}

@Test func syncClaudeChatsTakesOnlyHumanEnglish() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let proj = dir.appendingPathComponent("projects/-p")
    try FileManager.default.createDirectory(at: proj, withIntermediateDirectories: true)
    let coach = Coach(store: Store(url: dir.appendingPathComponent("store.json")))
    let ts = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-60))
    func row(_ text: String, _ kind: String, meta: Bool = false) -> String {
        #"{"type":"user","isMeta":\#(meta),"origin":{"kind":"\#(kind)"},"timestamp":"\#(ts)","message":{"content":"\#(text)"}}"#
    }
    let lines = [row("Did you install it yesterday?", "human"),
                 row("Your usage limit has reset now", "auto-continuation", meta: true),
                 row("Сделай это побыстрее пожалуйста", "human"),
                 row("You are a personal English tutor", "sdk")]
    try lines.joined(separator: "\n").write(to: proj.appendingPathComponent("a.jsonl"), atomically: true, encoding: .utf8)
    #expect(coach.syncClaudeChats(projects: dir.appendingPathComponent("projects")) == 1)
    #expect(coach.syncClaudeChats(projects: dir.appendingPathComponent("projects")) == 0)
    #expect(coach.chatMessages().map(\.text) == ["Did you install it yesterday?"])
}
