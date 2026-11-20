import Foundation

public struct Profile: Codable, Sendable {
    public var level: Level?
    public var enabledSets: Set<String> = Set(Content.topicTitles.keys)
    public var rotationMinutes: Int = 10
    public var silenceUntil: Date?
    public var showTranslationInBar: Bool = true
    public var voice: String = "af_heart"

    public init() {}

    enum CodingKeys: String, CodingKey { case level, enabledSets, rotationMinutes, silenceUntil, showTranslationInBar, voice }

    // Отсутствующие ключи берут значения по умолчанию, чтобы обновления не стирали прогресс
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        level = try c.decodeIfPresent(Level.self, forKey: .level)
        enabledSets = try c.decodeIfPresent(Set<String>.self, forKey: .enabledSets) ?? Set(Content.topicTitles.keys)
        rotationMinutes = try c.decodeIfPresent(Int.self, forKey: .rotationMinutes) ?? 10
        silenceUntil = try c.decodeIfPresent(Date.self, forKey: .silenceUntil)
        showTranslationInBar = try c.decodeIfPresent(Bool.self, forKey: .showTranslationInBar) ?? true
        voice = try c.decodeIfPresent(String.self, forKey: .voice) ?? "af_heart"
    }
}

private struct Snapshot: Codable {
    var items: [Item]
    var memory: [String: Memory]
    var profile: Profile
}

public final class Store: @unchecked Sendable {
    public let url: URL
    public var items: [Item]
    public var memory: [String: Memory]
    public var profile: Profile

    public static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("EnglishBar/store.json")
    }

    public init(url: URL = Store.defaultURL) {
        self.url = url
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: url) {
            if let snap = try? JSONDecoder().decode(Snapshot.self, from: data) {
                items = snap.items; memory = snap.memory; profile = snap.profile
                mergeStarter()
                return
            }
            // Битый файл — сохраняем копию и начинаем заново
            let bak = URL(fileURLWithPath: url.path + ".bak")
            try? fm.removeItem(at: bak)
            try? fm.moveItem(at: url, to: bak)
        }
        items = Content.starter(); memory = [:]; profile = Profile()
    }

    // Новые элементы стартового набора после обновления приложения
    private func mergeStarter() {
        let known = Set(items.map(\.id))
        items += Content.starter().filter { !known.contains($0.id) }
    }

    public func add(_ new: [Item]) {
        let known = Set(items.map { $0.en.lowercased() })
        items += new.filter { !known.contains($0.en.lowercased()) }
    }

    public func item(_ id: String) -> Item? { items.first { $0.id == id } }

    public func save() {
        let snap = Snapshot(items: items, memory: memory, profile: profile)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(snap) { try? data.write(to: url, options: .atomic) }
    }
}
