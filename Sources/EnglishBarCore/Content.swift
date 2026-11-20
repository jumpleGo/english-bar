import Foundation

public enum Content {
    // Названия наборов для меню
    public static let topicTitles: [String: String] = [
        "calls": "Созвоны",
        "work": "Работа и задачи",
        "smalltalk": "Small talk",
        "opinion": "Мнение и спор",
        "words": "Частые слова",
    ]

    private struct Row: Decodable {
        let kind: ItemKind
        let en: String
        let ru: String
        let ex: String
        let topic: String
        let level: Level
    }

    public static func starter() -> [Item] {
        guard let url = Bundle.module.url(forResource: "starter", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let rows = try? JSONDecoder().decode([Row].self, from: data) else { return [] }
        return rows.map {
            Item(id: "s:" + $0.en.lowercased(), kind: $0.kind, en: $0.en, ru: $0.ru,
                 example: $0.ex, topic: $0.topic, level: $0.level)
        }
    }
}
