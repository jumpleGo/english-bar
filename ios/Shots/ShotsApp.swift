import SwiftUI
import WidgetKit
import EnglishBarCore

// Служебное приложение: рисует виджеты и мини-тест в PNG для статьи (в Documents симулятора)
@main
struct ShotsApp: App {
    var body: some Scene {
        WindowGroup { Text("Готово").onAppear { Shots.renderAll() } }
    }
}

@MainActor
enum Shots {
    static let sizes: [WidgetFamily: CGSize] = [
        .systemSmall: CGSize(width: 170, height: 170),
        .systemMedium: CGSize(width: 364, height: 170),
        .systemLarge: CGSize(width: 364, height: 382),
    ]

    static let card = Item(id: "s", kind: .phrase, en: "Let's circle back to that.", ru: "Давайте вернёмся к этому позже.",
                           example: "Good idea, let's circle back to that next week.", topic: "calls", level: .b2)

    static func save<V: View>(_ v: V, family: WidgetFamily, _ name: String, pad: CGFloat = 8) {
        let size = sizes[family]!
        let view = ZStack {
            ThemedBackground(theme: .gelato, family: family)
            v.padding(pad).frame(width: size.width, height: size.height)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        let r = ImageRenderer(content: view)
        r.scale = 3
        guard let data = r.uiImage?.pngData() else { return }
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? data.write(to: dir.appendingPathComponent(name + ".png"))
    }

    static func renderAll() {
        let items = Content.starter().filter { $0.kind == .phrase }
        save(CardWidgetView(forcedFamily: .systemSmall, entry: CardEntry(date: Date(), item: card, flipped: false, theme: .gelato)), family: .systemSmall, "card-small")
        save(CardWidgetView(forcedFamily: .systemMedium, entry: CardEntry(date: Date(), item: card, flipped: false, theme: .gelato)), family: .systemMedium, "card-medium")
        save(CardWidgetView(forcedFamily: .systemMedium, entry: CardEntry(date: Date(), item: card, flipped: true, theme: .gelato)), family: .systemMedium, "card-medium-ru")
        save(QuizWidgetView(forcedFamily: .systemMedium, entry: QuizEntry(date: Date(), item: card, options: ["Давайте вернёмся к этому позже.", "И не говори.", "Справедливо."],
                                             answer: "Давайте вернёмся к этому позже.", picked: nil, theme: .gelato)), family: .systemMedium, "quiz-medium")
        save(QuizWidgetView(forcedFamily: .systemLarge, entry: QuizEntry(date: Date(), item: card, options: ["Давайте вернёмся к этому позже.", "И не говори.", "Справедливо."],
                                             answer: "Давайте вернёмся к этому позже.", picked: nil, theme: .gelato)), family: .systemLarge, "quiz-large")
        save(ProgressWidgetView(forcedFamily: .systemSmall, entry: ProgressEntry(date: Date(), mastered: 40, total: 353, due: 9, active: 68, today: 48, correctToday: 39, streak: 2, theme: .gelato)), family: .systemSmall, "progress-small")
        save(ProgressWidgetView(forcedFamily: .systemMedium, entry: ProgressEntry(date: Date(), mastered: 40, total: 353, due: 9, active: 68, today: 48, correctToday: 39, streak: 2, theme: .gelato)), family: .systemMedium, "progress-medium")
        save(ListWidgetView(forcedFamily: .systemLarge, entry: ListEntry(date: Date(), items: Array(items.prefix(6)), theme: .gelato)), family: .systemLarge, "list-large")
        save(SituationWidgetView(forcedFamily: .systemMedium, entry: SituationEntry(date: Date(), item: card, options: ["Let's circle back to that.", "Tell me about it.", "Fair enough."],
                                                       answer: "Let's circle back to that.", picked: nil, theme: .gelato)), family: .systemMedium, "situation-medium")
        // Мини-тест экрана блокировки
        let st = IslandQuizAttributes.ContentState(itemId: "s", prompt: "Let's circle back to that.",
                                                   options: ["Вернёмся к этому позже", "И не говори", "Справедливо"],
                                                   answer: "Вернёмся к этому позже", picked: nil, correct: 3, total: 4)
        let lock = IslandQuizBody(s: st)
            .padding(.horizontal, 14).padding(.top, 20).padding(.bottom, 12)
            .frame(width: 364)
            .background(Gel.cream)
            .overlay(alignment: .top) { Awning().frame(height: 12) }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        let r = ImageRenderer(content: lock)
        r.scale = 3
        if let d = r.uiImage?.pngData() {
            try? d.write(to: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("lock-quiz.png"))
        }
        print("SHOTS_DONE")
    }
}
