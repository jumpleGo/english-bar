import Foundation
import Testing
import EnglishBarCore

@Suite struct MaterialsProgressTests {
    @Test(arguments: [(1, 0, 1, 0), (2, 0, 0, 0), (2, 0, 1, 1), (0, 13, 0, 0), (0, 14, 0, 1)])
    func consolidationBoundaries(reps: Int, interval: Int, produced: Int, expected: Int) throws {
        let item = try #require(Content.starter().first)
        var memory = Memory.new(now: .distantPast)
        memory.reps = reps
        memory.interval = interval
        memory.produced = produced

        let progress = Materials.consolidationProgress(ownItems: [item], memory: [item.id: memory])

        #expect(progress.consolidated == expected)
        #expect(progress.total == 1)
        #expect(progress.fraction == Double(expected))
    }

    @Test func countsOnlySuppliedMaterialsIncludingUnreviewedItems() throws {
        let items = Array(Content.starter().prefix(3))
        try #require(items.count == 3)
        // Закреплено: «Уже знаю» и подтверждено вводом
        var known = SRS.markKnown(Memory.new(now: .distantPast), now: .distantPast)
        known.produced = 1
        let memory = [items[0].id: known, items[2].id: known]

        let progress = Materials.consolidationProgress(ownItems: Array(items.prefix(2)), memory: memory)

        #expect(progress.consolidated == 1)
        #expect(progress.total == 2)
        #expect(progress.fraction == 0.5)
    }

    @Test func emptyMaterialsHaveZeroProgress() {
        let progress = Materials.consolidationProgress(ownItems: [], memory: [:])

        #expect(progress.consolidated == 0)
        #expect(progress.total == 0)
        #expect(progress.fraction == 0)
    }

    @Test func countsDuplicateItemsOnceByID() throws {
        let items = Array(Content.starter().lazy.filter { $0.kind == .phrase }.prefix(2))
        try #require(items.count == 2)
        try #require(items[0].id != items[1].id)
        // Закреплено: «Уже знаю» и подтверждено вводом
        var known = SRS.markKnown(Memory.new(now: .distantPast), now: .distantPast)
        known.produced = 1
        var duplicate = items[0]
        duplicate.en = duplicate.en.uppercased()

        let progress = Materials.consolidationProgress(ownItems: items + [duplicate], memory: [duplicate.id: known])

        #expect(progress.consolidated == 1)
        #expect(progress.total == 2)
        #expect(progress.fraction == 0.5)
    }

    @Test func preservesProgressForDistinctItems() throws {
        let items = Array(Content.starter().lazy.filter { $0.kind == .phrase }.prefix(3))
        try #require(items.count == 3)
        try #require(Set(items.map(\.id)).count == 3)
        let fresh = Memory.new(now: .distantPast)
        // Закреплено: «Уже знаю» и подтверждено вводом
        var known = SRS.markKnown(fresh, now: .distantPast)
        known.produced = 1
        let memory = [items[0].id: known, items[1].id: known, items[2].id: fresh]

        let progress = Materials.consolidationProgress(ownItems: items, memory: memory)

        #expect(progress.consolidated == 2)
        #expect(progress.total == 3)
        #expect(progress.fraction == 2.0 / 3.0)
    }

    @Test func emptyMaterialsIgnoreConsolidatedMemory() throws {
        let item = try #require(Content.starter().first)
        // Закреплено: «Уже знаю» и подтверждено вводом
        var known = SRS.markKnown(Memory.new(now: .distantPast), now: .distantPast)
        known.produced = 1

        let progress = Materials.consolidationProgress(ownItems: [], memory: [item.id: known])

        #expect(progress.consolidated == 0)
        #expect(progress.total == 0)
        #expect(progress.fraction == 0)
    }
}
