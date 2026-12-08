import SwiftUI
import WidgetKit
import AppIntents
import EnglishBarCore

// Состояние виджетов по текущему языку
struct PGWidgetState: Codable {
    var cardId: String?
    var flipped = false
    var recent: [String] = []
    var quizId: String?
    var quizToken: String?
    var options: [String] = []
    var answer = ""
    var picked: String?

    private static func key(for lang: Lang) -> String { "widget.\(lang.rawValue)" }
    static func load(for lang: Lang = PG.lang) -> PGWidgetState {
        guard let data = PG.defaults.data(forKey: key(for: lang)),
              let state = try? JSONDecoder().decode(PGWidgetState.self, from: data) else { return PGWidgetState() }
        return state
    }
    func save(for lang: Lang = PG.lang) {
        if let data = try? JSONEncoder().encode(self) { PG.defaults.set(data, forKey: Self.key(for: lang)) }
    }

    mutating func card(_ store: Store) -> Item? {
        if let id = cardId, let it = store.item(id) { return it }
        return nextCard(store)
    }

    mutating func nextCard(_ store: Store) -> Item? {
        guard !store.items.isEmpty else { return nil }
        if let c = cardId { recent = Array((recent + [c]).suffix(15)) }
        let t = Tutor(store: store)
        let it = t.nextForBar(now: Date(), excluding: Set(recent))
        t.markShown(it, now: Date())
        store.save()
        cardId = it.id; flipped = false
        return it
    }

    mutating func quiz(_ store: Store, now: Date = Date()) -> Item? {
        if let id = quizId, let item = store.item(id), QuizBuilder(store: store).isQuizEligible(id, now: now) {
            if quizToken == nil { quizToken = UUID().uuidString }
            return item
        }
        return nextQuiz(store, now: now)
    }

    mutating func nextQuiz(_ store: Store, now: Date = Date()) -> Item? {
        guard let item = PG.upcoming(store, count: 8, now: now).randomElement() else {
            quizId = nil
            quizToken = nil
            options = []
            answer = ""
            picked = nil
            return nil
        }
        let others = store.items.filter { $0.kind == item.kind && $0.id != item.id }.shuffled().prefix(2).map(\.ru)
        quizId = item.id
        quizToken = UUID().uuidString
        answer = item.ru
        options = ([item.ru] + others).shuffled()
        picked = nil
        return item
    }
}

struct FlipIntent: AppIntent {
    static var title: LocalizedStringResource = "Перевернуть"
    func perform() async throws -> some IntentResult {
        var s = PGWidgetState.load(); s.flipped.toggle(); s.save(); return .result()
    }
}

struct NextIntent: AppIntent {
    static var title: LocalizedStringResource = "Дальше"
    func perform() async throws -> some IntentResult {
        var s = PGWidgetState.load(); _ = s.nextCard(PG.store()); s.save(); return .result()
    }
}

struct KnowIntent: AppIntent {
    static var title: LocalizedStringResource = "Знаю"
    func perform() async throws -> some IntentResult {
        let store = PG.store()
        var s = PGWidgetState.load()
        if let id = s.cardId { Tutor(store: store).markKnown(id); store.save() }
        _ = s.nextCard(store); s.save(); return .result()
    }
}

struct HardIntent: AppIntent {
    static var title: LocalizedStringResource = "Сложно"
    func perform() async throws -> some IntentResult {
        let store = PG.store()
        var s = PGWidgetState.load()
        if let id = s.cardId { Tutor(store: store).markHard(id); store.save() }
        _ = s.nextCard(store); s.save(); return .result()
    }
}

struct AnswerIntent: AppIntent {
    static var title: LocalizedStringResource = "Ответ"
    @Parameter(title: "Вариант") var index: Int
    @Parameter(title: "Вопрос") var quizToken: String?
    @Parameter(title: "Язык") var language: String?

    init() {}
    init(index: Int, quizToken: String?, lang: Lang) {
        self.index = index
        self.quizToken = quizToken
        self.language = lang.rawValue
    }

    func perform() async throws -> some IntentResult {
        let lang = PG.lang
        guard language == lang.rawValue, let quizToken else { return .result() }
        var state = PGWidgetState.load(for: lang)
        guard state.quizToken == quizToken, state.picked == nil,
              state.options.indices.contains(index), let id = state.quizId else { return .result() }
        let store = PG.store(lang)
        let now = Date()
        guard store.item(id) != nil, QuizBuilder(store: store).isQuizEligible(id, now: now) else { return .result() }

        let picked = state.options[index]
        state.picked = picked
        // Выбор перевода из вариантов — узнавание, а не просмотр карточки
        Tutor(store: store).record(itemId: id, correct: picked == state.answer, skill: "meaning", picked: picked, now: now)
        store.save()
        state.save(for: lang)
        return .result()
    }
}

struct NextQuizIntent: AppIntent {
    static var title: LocalizedStringResource = "Следующий вопрос"
    func perform() async throws -> some IntentResult {
        let lang = PG.lang
        var state = PGWidgetState.load(for: lang)
        _ = state.nextQuiz(PG.store(lang))
        state.save(for: lang)
        return .result()
    }
}

struct Chip: View {
    let icon: String
    var title: String?
    var primary = false
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 11, weight: .heavy))
            if let title { Text(title) }
        }
        .font(Gel.manrope(12))
        .foregroundStyle(Gel.navy)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(primary ? Gel.yellow : Gel.cream))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Gel.navy, lineWidth: 1.5))
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Gel.navy).offset(y: 3))
    }
}

func paperSize(_ f: WidgetFamily) -> String {
    switch f { case .systemMedium: "wide"; case .systemLarge: "large"; default: "small" }
}

struct WidgetBG: View {
    let family: WidgetFamily
    var body: some View {
        ZStack(alignment: .top) {
            Gel.cream
            if let img = UIImage(named: "bg_paper_\(paperSize(family))") { Image(uiImage: img).resizable().scaledToFill().opacity(0.9) }
            Awning()
        }
    }
}

// MARK: фраза

struct CardEntry: TimelineEntry {
    let date: Date
    let item: Item?
    let flipped: Bool
    let lang: Lang
}

struct CardProvider: TimelineProvider {
    func placeholder(in context: Context) -> CardEntry {
        CardEntry(date: Date(), item: Item(id: "p", kind: .phrase, en: "¿Qué tal?", ru: "Как дела?", example: "", topic: "smalltalk", level: .a2), flipped: false, lang: .es)
    }
    func getSnapshot(in context: Context, completion: @escaping (CardEntry) -> Void) { completion(context.isPreview ? placeholder(in: context) : entry()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<CardEntry>) -> Void) {
        completion(Timeline(entries: [entry()], policy: .after(Date().addingTimeInterval(1800))))
    }
    private func entry() -> CardEntry {
        var s = PGWidgetState.load()
        let store = PG.store()
        let it = s.card(store)
        s.save()
        return CardEntry(date: Date(), item: it, flipped: s.flipped, lang: PG.lang)
    }
}

struct CardView: View {
    @Environment(\.widgetFamily) var family
    let entry: CardEntry

    var body: some View {
        let it = entry.item
        let small = family == .systemSmall
        if family == .accessoryRectangular {
            VStack(alignment: .leading, spacing: 1) {
                Text(it?.en ?? "").font(.headline).lineLimit(2)
                Text(it?.tr ?? it?.ru ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .containerBackground(for: .widget) { Color.clear }
        } else {
            VStack(alignment: .leading, spacing: 5) {
                Text(entry.lang.native).font(Gel.hand(small ? 16 : 19)).foregroundStyle(Gel.blue).rotationEffect(.degrees(-3)).padding(.top, 8)
                Button(intent: FlipIntent()) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.flipped ? (it?.ru ?? "") : (it?.en ?? ""))
                            .font(entry.lang == .zh && !entry.flipped ? .system(size: small ? 24 : 28, weight: .bold) : Gel.manrope(small ? 18 : 22, heavy: !entry.flipped))
                            .minimumScaleFactor(0.6).lineLimit(small ? 3 : 2)
                        if !entry.flipped, let tr = it?.tr { Text(tr).font(Gel.manrope(12, heavy: false)).foregroundStyle(Gel.blue).lineLimit(1) }
                        if entry.flipped { Text(it?.en ?? "").font(Gel.manrope(11, heavy: false)).opacity(0.7).lineLimit(1) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                if family == .systemLarge, let ex = it?.example, !ex.isEmpty {
                    Text(ex).font(entry.lang == .zh ? .system(size: 16) : Gel.hand(20)).foregroundStyle(Gel.blue).lineLimit(3)
                }
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Button(intent: KnowIntent()) { Chip(icon: "checkmark", title: small ? nil : "Знаю", primary: true) }.buttonStyle(.plain)
                    Button(intent: HardIntent()) { Chip(icon: "tortoise", title: small ? nil : "Сложно") }.buttonStyle(.plain)
                    Spacer(minLength: 0)
                    Button(intent: NextIntent()) { Chip(icon: "arrow.right", title: small ? nil : "Дальше") }.buttonStyle(.plain)
                }
            }
            .foregroundStyle(Gel.navy)
            .padding(small ? 13 : 16)
            .containerBackground(for: .widget) { WidgetBG(family: family) }
        }
    }
}

struct CardWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PolyglotCard", provider: CardProvider()) { CardView(entry: $0) }
            .configurationDisplayName("Фраза")
            .description("Фраза на выбранном языке — нажмите, чтобы увидеть перевод.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular])
            .contentMarginsDisabled()
    }
}

// MARK: мини-тест

struct QuizEntry: TimelineEntry {
    let date: Date
    let item: Item?
    let quizToken: String?
    let options: [String]
    let answer: String
    let picked: String?
    let lang: Lang
}

struct QuizProvider: TimelineProvider {
    func placeholder(in context: Context) -> QuizEntry {
        QuizEntry(date: Date(), item: nil, quizToken: nil, options: ["Как дела?", "Спасибо", "Пока"], answer: "Как дела?", picked: nil, lang: .es)
    }
    func getSnapshot(in context: Context, completion: @escaping (QuizEntry) -> Void) { completion(context.isPreview ? placeholder(in: context) : entry()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<QuizEntry>) -> Void) {
        completion(Timeline(entries: [entry()], policy: .after(Date().addingTimeInterval(3600))))
    }
    private func entry() -> QuizEntry {
        let lang = PG.lang
        var state = PGWidgetState.load(for: lang)
        let item = state.quiz(PG.store(lang))
        state.save(for: lang)
        return QuizEntry(date: Date(), item: item, quizToken: state.quizToken, options: state.options, answer: state.answer, picked: state.picked, lang: lang)
    }
}

struct QuizView: View {
    @Environment(\.widgetFamily) var family
    let entry: QuizEntry

    var body: some View {
        let large = family == .systemLarge
        VStack(alignment: .leading, spacing: large ? 9 : 5) {
            HStack {
                Text("что это значит?").font(Gel.hand(19)).foregroundStyle(Gel.blue).rotationEffect(.degrees(-3))
                Spacer()
                if entry.picked != nil { Button(intent: NextQuizIntent()) { Chip(icon: "arrow.right", title: "Дальше", primary: true) }.buttonStyle(.plain) }
            }
            .padding(.top, 6)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(entry.item?.en ?? "").font(entry.lang == .zh ? .system(size: large ? 28 : 22, weight: .bold) : Gel.manrope(large ? 24 : 19))
                    .lineLimit(2).minimumScaleFactor(0.6)
                if let tr = entry.item?.tr { Text(tr).font(Gel.manrope(12, heavy: false)).foregroundStyle(Gel.blue).lineLimit(1) }
            }
            ForEach(Array(entry.options.enumerated()), id: \.offset) { index, opt in
                Button(intent: AnswerIntent(index: index, quizToken: entry.quizToken, lang: entry.lang)) {
                    Text(opt).font(Gel.manrope(13)).lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10).padding(.vertical, large ? 10 : 5)
                        .foregroundStyle(text(opt))
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(fill(opt)))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Gel.navy, lineWidth: 1.5))
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Gel.navy).offset(y: 3))
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(Gel.navy)
        .padding(14)
        .containerBackground(for: .widget) { WidgetBG(family: family) }
    }

    private func fill(_ o: String) -> Color {
        guard let p = entry.picked else { return Gel.cream }
        if o == entry.answer { return Gel.green }
        if o == p { return Gel.red }
        return Gel.cream.opacity(0.6)
    }
    private func text(_ o: String) -> Color {
        if let p = entry.picked, o == entry.answer || o == p { return Gel.cream }
        return Gel.navy
    }
}

struct QuizWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PolyglotQuiz", provider: QuizProvider()) { QuizView(entry: $0) }
            .configurationDisplayName("Микротест")
            .description("Выберите перевод прямо на экране.")
            .supportedFamilies([.systemMedium, .systemLarge])
            .contentMarginsDisabled()
    }
}

@main
struct PolyglotWidgets: WidgetBundle {
    var body: some Widget {
        CardWidget()
        QuizWidget()
    }
}
