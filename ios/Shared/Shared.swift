import SwiftUI
import EnglishBarCore

// Общая база приложения и виджета — в контейнере App Group
enum Shared {
    // Префикс берётся из bundle id (…phone / …phone.widget), чтобы сборка под чужой командой работала без правок
    static let prefix: String = {
        let id = Bundle.main.bundleIdentifier ?? "dev.emil.englishbar.phone"
        return id.range(of: ".phone").map { String(id[..<$0.lowerBound]) } ?? "dev.emil.englishbar"
    }()
    static let group = "group.\(prefix).shared"

    static var storeURL: URL {
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("store.json")
    }

    static var defaults: UserDefaults { UserDefaults(suiteName: group) ?? .standard }

    static func store() -> Store {
        Store.device = "phone"
        return Store(url: storeURL)
    }

    // Розовый градиент, как у карточки в статус-баре мака
    static let gradient = LinearGradient(
        colors: [Color(red: 1.0, green: 0.62, blue: 0.74), Color(red: 0.98, green: 0.45, blue: 0.64), Color(red: 0.93, green: 0.42, blue: 0.75)],
        startPoint: .topLeading, endPoint: .bottomTrailing)

    // Ближайшие карточки без изменения памяти — для виджета
    static func upcoming(_ store: Store, count: Int, now: Date = Date()) -> [Item] {
        let t = Tutor(store: store)
        var out = t.due(now: now).filter { store.profile.enabledSets.contains($0.topic) }
        out += t.learned(now: now).shuffled()
        out += t.fresh()
        var seen = Set<String>()
        return Array(out.filter { seen.insert($0.id).inserted }.prefix(count))
    }
}
