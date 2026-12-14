import Foundation
import Testing
@testable import EnglishBarCore

private func materialLinkStoreURL() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("eb-\(UUID().uuidString)/s.json")
}

@Test func materialItemsKeepSourceReference() throws {
    let raw = #"""
    [{"kind":"phrase","en":"Let's review the agenda.","ru":"Давайте повторим повестку.","ex":"Let's review the agenda before the call.","level":"b1"},
     {"kind":"word","en":"follow-up","ru":"дальнейшие шаги","ex":"Send me a follow-up.","level":"b2"}]
    """#
    let items = Materials.parse(raw, setKey: "mine:work")
    #expect(items.count == 2)
    #expect(items.allSatisfy { $0.materialId == "mine:work" })

    let store = Store(url: materialLinkStoreURL())
    let materialId = store.addSet(title: "Рабочие заметки", items: items)
    let saved = store.items.filter { $0.materialId == materialId }

    #expect(saved.count == 2)
    #expect(saved.allSatisfy { $0.topic == materialId })
    let encoded = try JSONEncoder().encode(try #require(saved.first))
    let object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    #expect(object["materialId"] as? String == materialId)

    store.save()
    let reloaded = Store(url: store.url, starter: [])
    #expect(reloaded.items.filter { $0.materialId == materialId }.count == 2)
}

@Test func oldItemsWithoutMaterialReferenceStillLoad() throws {
    let url = materialLinkStoreURL()
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let json = #"""
    {"items":[{"id":"m:old","kind":"phrase","en":"Old phrase","ru":"Старая фраза","example":"","topic":"mine:old","level":"b1"}],
     "memory":{},
     "profile":{"customSets":{"mine:old":"Старый материал"},"enabledSets":["mine:old"]}}
    """#
    try Data(json.utf8).write(to: url)

    let store = Store(url: url)
    let old = try #require(store.item("m:old"))
    #expect(old.materialId == nil)
    #expect(store.profile.customSets["mine:old"] == "Старый материал")
    #expect(!FileManager.default.fileExists(atPath: url.path + ".bak"))
}
