import Foundation

// Адаптивный тест уровня: старт с B1, 2 верных подряд — вверх, ошибка — вниз
public struct LevelTest {
    public static let length = 12

    let items: [Item]
    public private(set) var current: Level = .b1
    public private(set) var asked = 0
    var streak = 0
    var stats: [Level: (right: Int, total: Int)] = [:]
    var used = Set<String>()
    var lastLevel: Level = .b1

    public init(items: [Item]) { self.items = items }

    public mutating func next() -> Question? {
        guard asked < LevelTest.length else { return nil }
        let candidates = items.filter { $0.level == current && !used.contains($0.id) }
        guard let item = candidates.randomElement() ?? items.filter({ !used.contains($0.id) }).randomElement() else { return nil }
        used.insert(item.id)
        lastLevel = item.level
        let builder = QuizBuilder(store: StoreStub.shared(items))
        // Чередуем слух и значение, чтобы оценить и понимание на слух
        return builder.question(asked % 2 == 0 ? .listening : .meaning, for: item)
    }

    public mutating func answer(correct: Bool) {
        asked += 1
        var s = stats[lastLevel] ?? (0, 0)
        s.total += 1
        if correct { s.right += 1 }
        stats[lastLevel] = s
        if correct {
            streak += 1
            if streak >= 2 { current = current.up; streak = 0 }
        } else {
            streak = 0
            current = current.down
        }
    }

    // Максимальный уровень, где верно ≥60%
    public var result: Level {
        var best: Level = .a2
        for l in Level.allCases {
            if let s = stats[l], s.total > 0, Double(s.right) / Double(s.total) >= 0.6 { best = l }
        }
        return best
    }
}

// Хранилище в памяти для генерации вариантов ответа
enum StoreStub {
    nonisolated(unsafe) private static var cache: Store?

    static func shared(_ items: [Item]) -> Store {
        if let c = cache, c.items.count == items.count { return c }
        let s = Store(url: FileManager.default.temporaryDirectory.appendingPathComponent("eb-stub-\(UUID().uuidString).json"))
        s.items = items
        cache = s
        return s
    }
}
