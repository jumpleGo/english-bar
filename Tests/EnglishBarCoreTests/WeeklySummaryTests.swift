import Foundation
import Testing
import EnglishBarCore

@Suite struct WeeklySummaryTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func emptyLog() {
        // Закреплено: «Уже знаю» и подтверждено вводом
        var known = SRS.markKnown(Memory.new(now: now), now: now)
        known.produced = 1
        let summary = WeeklySummary.summarize(log: [], memory: ["own": known], ownItems: ["own"], now: now)

        #expect(summary.reviewed == 0)
        #expect(summary.consolidated == 0)
        #expect(summary.nextWeekIDs.isEmpty)
    }

    @Test func weekBoundariesAndOwnership() {
        let cutoff = now.addingTimeInterval(-7 * 86_400)
        let log = [
            Answer(t: cutoff, id: "boundary", skill: "meaning", ok: true),
            Answer(t: cutoff.addingTimeInterval(-1), id: "older", skill: "meaning", ok: true),
            Answer(t: now, id: "recent", skill: "meaning", ok: false),
            Answer(t: now.addingTimeInterval(-1), id: "recent", skill: "meaning", ok: true),
            Answer(t: now, id: "foreign", skill: "meaning", ok: false),
            Answer(t: now.addingTimeInterval(1), id: "future", skill: "meaning", ok: true),
        ]
        // Закреплено: «Уже знаю» и подтверждено вводом
        var known = SRS.markKnown(Memory.new(now: now), now: now)
        known.produced = 1
        let memory = ["boundary": known, "recent": Memory.new(now: now)]
        let before = memory
        let summary = WeeklySummary.summarize(
            log: log, memory: memory, ownItems: ["boundary", "older", "recent", "future", "recent"], now: now
        )

        #expect(summary.reviewed == 2)
        #expect(summary.consolidated == 1)
        #expect(summary.nextWeekIDs == ["recent"])
        #expect(memory == before)
    }

    @Test(arguments: [4, 3, 2]) func limitsUnfinishedPhrases(count: Int) {
        let ids = (0..<count).map { "own-\($0)" }
        let log = ids.enumerated().map { index, id in
            Answer(t: now.addingTimeInterval(-Double(index)), id: id, skill: "meaning", ok: index != 1)
        }
        let summary = WeeklySummary.summarize(log: log, memory: [:], ownItems: ids, now: now)

        #expect(summary.nextWeekIDs == Array(["own-1", "own-0", "own-2"].prefix(count)))
    }
}
