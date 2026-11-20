import SwiftUI
import WidgetKit
import AppIntents
import EnglishBarCore

// MARK: оформление

extension WidgetTheme {
    // Запасной градиент, пока нет картинки темы
    var gradient: LinearGradient {
        let c: [Color]
        switch self {
        case .night: c = [Color(red: 0.10, green: 0.10, blue: 0.28), Color(red: 0.24, green: 0.14, blue: 0.45)]
        case .mint: c = [Color(red: 0.05, green: 0.35, blue: 0.36), Color(red: 0.10, green: 0.55, blue: 0.50)]
        case .sunset: c = [Color(red: 0.55, green: 0.18, blue: 0.22), Color(red: 0.92, green: 0.48, blue: 0.30)]
        case .lavender: c = [Color(red: 0.32, green: 0.22, blue: 0.55), Color(red: 0.62, green: 0.48, blue: 0.85)]
        }
        return LinearGradient(colors: c, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    func imageName(wide: Bool) -> String { "bg_\(rawValue)_\(wide ? "wide" : "square")" }
}

struct ThemedBackground: View {
    let theme: WidgetTheme
    let wide: Bool

    var body: some View {
        ZStack {
            theme.gradient
            if let img = UIImage(named: theme.imageName(wide: wide)) {
                Image(uiImage: img).resizable().scaledToFill()
            }
            // Мягкое затемнение снизу-слева — под текст
            LinearGradient(colors: [.black.opacity(0.45), .black.opacity(0.05)], startPoint: .bottomLeading, endPoint: .topTrailing)
        }
    }
}

struct Chip: View {
    let systemImage: String
    var title: String?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
            if let title { Text(title) }
        }
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        .foregroundStyle(.white)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Capsule().fill(.white.opacity(0.2)))
        .overlay(Capsule().stroke(.white.opacity(0.3), lineWidth: 0.5))
    }
}

extension View {
    func softShadow() -> some View { shadow(color: .black.opacity(0.35), radius: 3, y: 1) }
}

// MARK: карточка

struct CardEntry: TimelineEntry {
    let date: Date
    let item: Item?
    let flipped: Bool
    let theme: WidgetTheme
}

struct CardProvider: AppIntentTimelineProvider {
    static let sample = Item(id: "sample", kind: .phrase, en: "Let's circle back to that.", ru: "Давайте вернёмся к этому позже.",
                             example: "Good idea, let's circle back to that next week.", topic: "calls", level: .c1)

    func placeholder(in context: Context) -> CardEntry { CardEntry(date: Date(), item: CardProvider.sample, flipped: false, theme: .night) }

    func snapshot(for configuration: ThemeConfig, in context: Context) async -> CardEntry {
        if context.isPreview { return CardEntry(date: Date(), item: CardProvider.sample, flipped: false, theme: configuration.theme) }
        return entry(configuration)
    }

    func timeline(for configuration: ThemeConfig, in context: Context) async -> Timeline<CardEntry> {
        // Новая фраза раз в 30 минут; кнопки обновляют виджет сразу
        Timeline(entries: [entry(configuration)], policy: .after(Date().addingTimeInterval(1800)))
    }

    private func entry(_ c: ThemeConfig) -> CardEntry {
        var s = WidgetState.load()
        let store = Shared.store()
        if let ts = Shared.defaults.object(forKey: "cardShownAt") as? Date, Date().timeIntervalSince(ts) > 1800 {
            _ = s.nextCard(in: store)
            Shared.defaults.set(Date(), forKey: "cardShownAt")
        }
        if Shared.defaults.object(forKey: "cardShownAt") == nil { Shared.defaults.set(Date(), forKey: "cardShownAt") }
        let item = s.card(in: store)
        s.save()
        return CardEntry(date: Date(), item: item, flipped: s.flipped, theme: c.theme)
    }
}

struct CardWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: CardEntry

    var body: some View {
        let item = entry.item ?? CardProvider.sample
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text(item.en).font(.system(.headline, design: .rounded)).lineLimit(2).minimumScaleFactor(0.75)
                Text(item.ru).font(.caption).lineLimit(1).foregroundStyle(.secondary)
            }
            .containerBackground(for: .widget) { Color.clear }
        case .accessoryInline:
            Text("\(item.en) — \(item.ru)")
        default:
            content(item)
                .padding(family == .systemSmall ? 13 : 16)
                .containerBackground(for: .widget) { ThemedBackground(theme: entry.theme, wide: family == .systemMedium) }
        }
    }

    @ViewBuilder private func content(_ item: Item) -> some View {
        let small = family == .systemSmall
        VStack(alignment: .leading, spacing: small ? 6 : 8) {
            Button(intent: FlipCardIntent()) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.flipped ? item.ru : item.en)
                        .font(.system(size: small ? 19 : 24, weight: entry.flipped ? .semibold : .heavy, design: .rounded))
                        .minimumScaleFactor(0.6)
                        .lineLimit(small ? 4 : 3)
                        .softShadow()
                        .contentTransition(.opacity)
                    Text(entry.flipped ? item.en : "нажмите — перевод")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .opacity(0.75)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            if family == .systemLarge, !item.example.isEmpty {
                Text(item.example).font(.system(size: 14, weight: .regular, design: .serif)).italic().opacity(0.85).lineLimit(3).softShadow()
            }
            Spacer(minLength: 0)
            if small {
                HStack {
                    Button(intent: NextCardIntent()) { Chip(systemImage: "arrow.right") }.buttonStyle(.plain)
                    Spacer()
                    Button(intent: KnowCardIntent()) { Chip(systemImage: "checkmark") }.buttonStyle(.plain)
                }
            } else {
                HStack(spacing: 8) {
                    Button(intent: FlipCardIntent()) { Chip(systemImage: "arrow.2.squarepath", title: "Перевод") }.buttonStyle(.plain)
                    Button(intent: KnowCardIntent()) { Chip(systemImage: "checkmark", title: "Знаю") }.buttonStyle(.plain)
                    Spacer(minLength: 0)
                    Button(intent: NextCardIntent()) { Chip(systemImage: "arrow.right", title: "Дальше") }.buttonStyle(.plain)
                }
            }
        }
        .foregroundStyle(.white)
    }
}

struct CardWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "EnglishBarCard", intent: ThemeConfig.self, provider: CardProvider()) { CardWidgetView(entry: $0) }
            .configurationDisplayName("Фраза")
            .description("Фраза с переводом: нажмите, чтобы перевернуть, «Знаю» — убрать из активных.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryInline])
            .contentMarginsDisabled()
    }
}

// MARK: мини-тест

struct QuizEntry: TimelineEntry {
    let date: Date
    let item: Item?
    let options: [String]
    let answer: String
    let picked: String?
    let theme: WidgetTheme
}

struct QuizProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> QuizEntry {
        QuizEntry(date: Date(), item: CardProvider.sample, options: ["Давайте вернёмся к этому позже.", "И не говори.", "Справедливо."],
                  answer: "Давайте вернёмся к этому позже.", picked: nil, theme: .night)
    }

    func snapshot(for configuration: ThemeConfig, in context: Context) async -> QuizEntry {
        context.isPreview ? placeholder(in: context) : entry(configuration)
    }

    func timeline(for configuration: ThemeConfig, in context: Context) async -> Timeline<QuizEntry> {
        Timeline(entries: [entry(configuration)], policy: .after(Date().addingTimeInterval(3600)))
    }

    private func entry(_ c: ThemeConfig) -> QuizEntry {
        var s = WidgetState.load()
        let item = s.quiz(in: Shared.store())
        s.save()
        return QuizEntry(date: Date(), item: item, options: s.quizOptions, answer: s.quizAnswer, picked: s.quizPicked, theme: c.theme)
    }
}

struct QuizWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: QuizEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("ЧТО ЭТО ЗНАЧИТ").font(.system(size: 10, weight: .bold, design: .rounded)).opacity(0.7)
                Spacer()
                if entry.picked != nil {
                    Button(intent: NextQuizIntent()) { Chip(systemImage: "arrow.right", title: "Дальше") }.buttonStyle(.plain)
                }
            }
            Text(entry.item?.en ?? "")
                .font(.system(size: family == .systemLarge ? 26 : 20, weight: .heavy, design: .rounded))
                .minimumScaleFactor(0.6).lineLimit(2).softShadow()
            VStack(spacing: 6) {
                ForEach(Array(entry.options.enumerated()), id: \.offset) { i, opt in
                    Button(intent: AnswerQuizIntent(index: i)) {
                        Text(opt)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10).padding(.vertical, family == .systemLarge ? 10 : 5)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(color(opt)))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(.white.opacity(0.25), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                }
            }
            if family == .systemLarge, let ex = entry.item?.example, entry.picked != nil {
                Text(ex).font(.system(size: 13, design: .serif)).italic().opacity(0.85).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(14)
        .containerBackground(for: .widget) { ThemedBackground(theme: entry.theme, wide: family == .systemMedium) }
    }

    private func color(_ opt: String) -> Color {
        guard let p = entry.picked else { return .white.opacity(0.16) }
        if opt == entry.answer { return Color.green.opacity(0.55) }
        if opt == p { return Color.red.opacity(0.5) }
        return .white.opacity(0.08)
    }
}

struct QuizWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "EnglishBarQuiz", intent: ThemeConfig.self, provider: QuizProvider()) { QuizWidgetView(entry: $0) }
            .configurationDisplayName("Мини-тест")
            .description("Выберите перевод прямо на экране — ответ засчитывается в память.")
            .supportedFamilies([.systemMedium, .systemLarge])
            .contentMarginsDisabled()
    }
}

@main
struct EnglishBarWidgets: WidgetBundle {
    var body: some Widget {
        CardWidget()
        QuizWidget()
    }
}
