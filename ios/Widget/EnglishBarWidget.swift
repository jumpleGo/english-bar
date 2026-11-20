import SwiftUI
import WidgetKit
import AppIntents
import EnglishBarCore

// MARK: оформление

// Палитра Gelato: кремовая бумага, тёмно-синие обводки, жёлтый акцент
enum Gel {
    static let cream = Color(red: 0.992, green: 0.988, blue: 0.933)
    static let navy = Color(red: 0.063, green: 0.149, blue: 0.278)
    static let yellow = Color(red: 0.996, green: 0.831, blue: 0.325)
    static let blue = Color(red: 0.157, green: 0.298, blue: 0.502)
    static let green = Color(red: 0.188, green: 0.451, blue: 0.290)
    static let red = Color(red: 0.765, green: 0.169, blue: 0.141)
    static func manrope(_ size: CGFloat, heavy: Bool = true) -> Font { .custom(heavy ? "Manrope-ExtraBold" : "Manrope-Medium", size: size) }
    static func hand(_ size: CGFloat) -> Font { .custom("BIPs", size: size) }
}

extension WidgetTheme {
    var isGelato: Bool { self == .gelato }
    var ink: Color { isGelato ? Gel.navy : .white }

    func title(_ size: CGFloat, heavy: Bool = true) -> Font {
        isGelato ? Gel.manrope(size, heavy: heavy) : .system(size: size, weight: heavy ? .heavy : .semibold, design: .rounded)
    }

    // Запасной градиент, пока нет картинки темы
    var gradient: LinearGradient {
        let c: [Color]
        switch self {
        case .gelato: c = [Gel.cream, Gel.cream]
        case .night: c = [Color(red: 0.10, green: 0.10, blue: 0.28), Color(red: 0.24, green: 0.14, blue: 0.45)]
        case .mint: c = [Color(red: 0.05, green: 0.35, blue: 0.36), Color(red: 0.10, green: 0.55, blue: 0.50)]
        case .sunset: c = [Color(red: 0.55, green: 0.18, blue: 0.22), Color(red: 0.92, green: 0.48, blue: 0.30)]
        case .lavender: c = [Color(red: 0.32, green: 0.22, blue: 0.55), Color(red: 0.62, green: 0.48, blue: 0.85)]
        }
        return LinearGradient(colors: c, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    // Отдельная картинка под каждый размер: больше виджета в пикселях iOS не рисует
    static func suffix(_ family: WidgetFamily) -> String {
        switch family {
        case .systemMedium: return "wide"
        case .systemLarge, .systemExtraLarge: return "large"
        default: return "small"
        }
    }
}

// Полосатая маркиза Gelato с фестонами снизу
struct Awning: View {
    var body: some View {
        GeometryReader { g in
            let stripe: CGFloat = 16
            let count = Int(ceil(g.size.width / stripe))
            ZStack(alignment: .top) {
                HStack(spacing: 0) {
                    ForEach(0..<count, id: \.self) { i in
                        (i % 2 == 0 ? Gel.blue : Gel.cream).frame(width: stripe)
                    }
                }
                .frame(height: 12)
                .mask(Scallops(stripe: stripe))
                Scallops(stripe: stripe).stroke(Gel.navy, lineWidth: 1.5).frame(height: 12)
            }
        }
        .frame(height: 12)
    }
}

struct Scallops: Shape {
    let stripe: CGFloat
    func path(in r: CGRect) -> Path {
        var p = Path()
        let top: CGFloat = r.height - 5
        p.move(to: .zero)
        p.addLine(to: CGPoint(x: r.width, y: 0))
        p.addLine(to: CGPoint(x: r.width, y: top))
        var x = r.width
        while x > 0 {
            let nx = max(0, x - stripe)
            p.addQuadCurve(to: CGPoint(x: nx, y: top), control: CGPoint(x: (x + nx) / 2, y: r.height + 4))
            x = nx
        }
        p.closeSubpath()
        return p
    }
}

struct ThemedBackground: View {
    let theme: WidgetTheme
    let family: WidgetFamily

    var body: some View {
        if theme.isGelato {
            ZStack(alignment: .top) {
                Gel.cream
                if let paper = UIImage(named: "bg_paper_\(WidgetTheme.suffix(family))") {
                    Image(uiImage: paper).resizable().scaledToFill().opacity(0.9)
                }
                Awning()
            }
        } else {
            ZStack {
                theme.gradient
                if let img = UIImage(named: "bg_\(theme.rawValue)_\(WidgetTheme.suffix(family))") {
                    Image(uiImage: img).resizable().scaledToFill()
                }
                // Мягкое затемнение снизу-слева — под текст
                LinearGradient(colors: [.black.opacity(0.45), .black.opacity(0.05)], startPoint: .bottomLeading, endPoint: .topTrailing)
            }
        }
    }
}

// Кнопка-плашка: в Gelato — обводка и «тень-подставка», в остальных темах — стекло
struct Chip: View {
    let theme: WidgetTheme
    let systemImage: String
    var title: String?
    var primary = false

    var body: some View {
        let label = HStack(spacing: 4) {
            Image(systemName: systemImage).font(.system(size: 11, weight: .heavy))
            if let title { Text(title) }
        }
        if theme.isGelato {
            label
                .font(Gel.manrope(12))
                .foregroundStyle(Gel.navy)
                .padding(.horizontal, 10).padding(.vertical, 5)
                // Порядок важен: заливка и обводка сверху, «тень-подставка» под ними
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(primary ? Gel.yellow : Gel.cream))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Gel.navy, lineWidth: 1.5))
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Gel.navy).offset(y: 3))
        } else {
            label
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Capsule().fill(.white.opacity(0.2)))
                .overlay(Capsule().stroke(.white.opacity(0.3), lineWidth: 0.5))
        }
    }
}

extension View {
    @ViewBuilder func softShadow(_ theme: WidgetTheme) -> some View {
        if theme.isGelato { self } else { shadow(color: .black.opacity(0.35), radius: 3, y: 1) }
    }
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

    func placeholder(in context: Context) -> CardEntry { CardEntry(date: Date(), item: CardProvider.sample, flipped: false, theme: .gelato) }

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
                .containerBackground(for: .widget) { ThemedBackground(theme: entry.theme, family: family) }
        }
    }

    @ViewBuilder private func content(_ item: Item) -> some View {
        let small = family == .systemSmall
        VStack(alignment: .leading, spacing: small ? 6 : 8) {
            if entry.theme.isGelato {
                Text(entry.flipped ? "перевод" : "фраза дня")
                    .font(Gel.hand(small ? 17 : 20))
                    .foregroundStyle(Gel.blue)
                    .rotationEffect(.degrees(-3))
                    .padding(.top, 8)
            }
            Button(intent: FlipCardIntent()) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.flipped ? item.ru : item.en)
                        .font(entry.theme.title(small ? 19 : 24, heavy: !entry.flipped))
                        .minimumScaleFactor(0.6)
                        .lineLimit(small ? 4 : 3)
                        .softShadow(entry.theme)
                        .contentTransition(.opacity)
                    Text(entry.flipped ? item.en : "нажмите — перевод")
                        .font(entry.theme.title(11, heavy: false))
                        .opacity(0.75)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            if family == .systemLarge, !item.example.isEmpty {
                Text(item.example).font(entry.theme.isGelato ? Gel.hand(20) : .system(size: 14, design: .serif).italic())
                    .foregroundStyle(entry.theme.isGelato ? Gel.blue : entry.theme.ink).opacity(0.9).lineLimit(3).softShadow(entry.theme)
            }
            Spacer(minLength: 0)
            if small {
                HStack {
                    Button(intent: NextCardIntent()) { Chip(theme: entry.theme, systemImage: "arrow.right") }.buttonStyle(.plain)
                    Spacer()
                    Button(intent: KnowCardIntent()) { Chip(theme: entry.theme, systemImage: "checkmark", primary: true) }.buttonStyle(.plain)
                }
            } else {
                HStack(spacing: 8) {
                    Button(intent: FlipCardIntent()) { Chip(theme: entry.theme, systemImage: "arrow.2.squarepath", title: "Перевод") }.buttonStyle(.plain)
                    Button(intent: KnowCardIntent()) { Chip(theme: entry.theme, systemImage: "checkmark", title: "Знаю", primary: true) }.buttonStyle(.plain)
                    Spacer(minLength: 0)
                    Button(intent: NextCardIntent()) { Chip(theme: entry.theme, systemImage: "arrow.right", title: "Дальше") }.buttonStyle(.plain)
                }
            }
        }
        .foregroundStyle(entry.theme.ink)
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
                  answer: "Давайте вернёмся к этому позже.", picked: nil, theme: .gelato)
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
                if entry.theme.isGelato {
                    Text("что это значит?").font(Gel.hand(20)).foregroundStyle(Gel.blue).rotationEffect(.degrees(-3))
                } else {
                    Text("ЧТО ЭТО ЗНАЧИТ").font(.system(size: 10, weight: .bold, design: .rounded)).opacity(0.7)
                }
                Spacer()
                if entry.picked != nil {
                    Button(intent: NextQuizIntent()) { Chip(theme: entry.theme, systemImage: "arrow.right", title: "Дальше", primary: true) }.buttonStyle(.plain)
                }
            }
            Text(entry.item?.en ?? "")
                .font(entry.theme.title(family == .systemLarge ? 26 : 20))
                .minimumScaleFactor(0.6).lineLimit(2).softShadow(entry.theme)
            VStack(spacing: 6) {
                ForEach(Array(entry.options.enumerated()), id: \.offset) { i, opt in
                    Button(intent: AnswerQuizIntent(index: i)) {
                        Text(opt)
                            .font(entry.theme.title(13, heavy: entry.theme.isGelato))
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10).padding(.vertical, family == .systemLarge ? 10 : 5)
                            .foregroundStyle(textColor(opt))
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(color(opt)))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(entry.theme.isGelato ? Gel.navy : .white.opacity(0.25), lineWidth: entry.theme.isGelato ? 1.5 : 0.5))
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(entry.theme.isGelato ? Gel.navy : .clear).offset(y: 3))
                    }
                    .buttonStyle(.plain)
                }
            }
            if family == .systemLarge, let ex = entry.item?.example, entry.picked != nil {
                Text(ex).font(entry.theme.isGelato ? Gel.hand(19) : .system(size: 13, design: .serif).italic())
                    .foregroundStyle(entry.theme.isGelato ? Gel.blue : entry.theme.ink).opacity(0.9).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(entry.theme.ink)
        .padding(14)
        .padding(.top, entry.theme.isGelato ? 6 : 0)
        .containerBackground(for: .widget) { ThemedBackground(theme: entry.theme, family: family) }
    }

    private func color(_ opt: String) -> Color {
        let g = entry.theme.isGelato
        guard let p = entry.picked else { return g ? Gel.cream : .white.opacity(0.16) }
        if opt == entry.answer { return g ? Gel.green : Color.green.opacity(0.55) }
        if opt == p { return g ? Gel.red : Color.red.opacity(0.5) }
        return g ? Gel.cream.opacity(0.6) : .white.opacity(0.08)
    }

    private func textColor(_ opt: String) -> Color {
        guard entry.theme.isGelato else { return .white }
        if let p = entry.picked, opt == entry.answer || opt == p { return Gel.cream }
        return Gel.navy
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
        SituationWidget()
        ListWidget()
        ProgressWidget()
    }
}
