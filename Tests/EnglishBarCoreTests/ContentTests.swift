import Testing
@testable import EnglishBarCore

@Test func starterIsValid() {
    let items = Content.starter()
    #expect(!items.isEmpty)
    #expect(Set(items.map(\.id)).count == items.count)
    for level in Level.allCases {
        #expect(items.filter { $0.level == level }.count >= 15, "мало элементов уровня \(level)")
    }
    #expect(items.filter { $0.kind == .phrase }.count >= 60)
}
