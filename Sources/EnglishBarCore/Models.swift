import Foundation

public enum Level: String, Codable, CaseIterable, Comparable, Sendable {
    case a2, b1, b2, c1

    public static func < (lhs: Level, rhs: Level) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }

    public var up: Level { Level.allCases[min(Level.allCases.count - 1, Level.allCases.firstIndex(of: self)! + 1)] }
    public var down: Level { Level.allCases[max(0, Level.allCases.firstIndex(of: self)! - 1)] }
    public var title: String { rawValue.uppercased() }
}

public enum ItemKind: String, Codable, Sendable {
    case word, phrase
}

public struct Item: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var kind: ItemKind
    public var en: String
    public var ru: String
    public var example: String
    public var topic: String
    // Ссылка на загруженный материал ученика (ключ customSets)
    public var materialId: String?
    public var level: Level
    // Транскрипция (пиньинь для китайского), если есть
    public var tr: String?
    // Как построена фраза: дословный разбор по-русски
    public var lit: String?
    // Перевод примера
    public var exRu: String?
    // Почти правильные варианты для тестов: англ. и рус.
    public var traps: [String]?
    public var trapsRu: [String]?
    // Версия промпта, которым сделаны ловушки; nil — самые первые (слабые), их перегенерируем
    public var trapsV: Int?

    public init(id: String, kind: ItemKind, en: String, ru: String, example: String, topic: String, level: Level, tr: String? = nil, lit: String? = nil, exRu: String? = nil, materialId: String? = nil) {
        self.id = id; self.kind = kind; self.en = en; self.ru = ru
        self.example = example; self.topic = topic; self.materialId = materialId; self.level = level; self.tr = tr; self.lit = lit; self.exRu = exRu
    }
}
