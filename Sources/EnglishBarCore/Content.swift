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

    // В .app бандл ресурсов лежит в Contents/Resources, Bundle.module его там не ищет
    static var resourceBundle: Bundle {
        let name = "EnglishBar_EnglishBarCore.bundle"
        for base in [Bundle.main.resourceURL, Bundle.main.bundleURL] {
            if let b = base.flatMap({ Bundle(url: $0.appendingPathComponent(name)) }) { return b }
        }
        return Bundle.module
    }

    // База другого языка из JSON (формат как в polyglot/Content/<lang>.json)
    public static func load(_ data: Data, prefix: String) -> [Item] {
        struct Row: Decodable { let kind: ItemKind; let en: String; let ru: String; let ex: String?; let topic: String; let level: Level; let tr: String?; let lit: String?; let exRu: String? }
        guard let rows = try? JSONDecoder().decode([Row].self, from: data) else { return [] }
        return rows.map { Item(id: "\(prefix):" + $0.en.lowercased(), kind: $0.kind, en: $0.en, ru: $0.ru,
                               example: $0.ex ?? "", topic: $0.topic, level: $0.level, tr: $0.tr, lit: $0.lit, exRu: $0.exRu) }
    }

    public static func starter() -> [Item] {
        guard let url = resourceBundle.url(forResource: "starter", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let rows = try? JSONDecoder().decode([Row].self, from: data) else { return [] }
        return rows.map {
            Item(id: "s:" + $0.en.lowercased(), kind: $0.kind, en: $0.en, ru: $0.ru,
                 example: $0.ex, topic: $0.topic, level: $0.level)
        }
    }
}
