import Foundation

public struct WeeklySummary: Equatable, Sendable {
    public let reviewed: Int
    public let consolidated: Int
    public let nextWeekIDs: [String]

    public static func summarize(log: [Answer], memory: [String: Memory], ownItems: [String], now: Date) -> WeeklySummary {
        let ownIDs = Set(ownItems)
        let cutoff = now.addingTimeInterval(-7 * 86_400)
        var latest: [String: Answer] = [:]
        for answer in log where ownIDs.contains(answer.id) && answer.t >= cutoff && answer.t <= now {
            if let previous = latest[answer.id],
               previous.t > answer.t || (previous.t == answer.t && !previous.ok) { continue }
            latest[answer.id] = answer
        }

        let unfinished = latest.values.filter { memory[$0.id]?.isConsolidated != true }
        let nextWeekIDs = unfinished.sorted { first, second in
            if first.ok != second.ok { return !first.ok }
            if first.t != second.t { return first.t > second.t }
            return first.id < second.id
        }.prefix(3).map(\.id)
        return WeeklySummary(reviewed: latest.count, consolidated: latest.count - unfinished.count, nextWeekIDs: nextWeekIDs)
    }
}
