import SwiftUI
import WidgetKit
import AppIntents
import EnglishBarCore

// MARK: прогресс

struct ProgressEntry: TimelineEntry {
    let date: Date
    let mastered: Int
    let total: Int
    let due: Int
    let active: Int
    let today: Int
    let correctToday: Int
    let streak: Int
    let theme: WidgetTheme
}

struct ProgressProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ProgressEntry {
        ProgressEntry(date: Date(), mastered: 24, total: 120, due: 7, active: 31, today: 12, correctToday: 10, streak: 5, theme: .gelato)
    }
    func snapshot(for configuration: ThemeConfig, in context: Context) async -> ProgressEntry {
        context.isPreview ? placeholder(in: context) : entry(configuration)
    }
    func timeline(for configuration: ThemeConfig, in context: Context) async -> Timeline<ProgressEntry> {
        Timeline(entries: [entry(configuration)], policy: .after(Date().addingTimeInterval(1800)))
    }

    private func entry(_ c: ThemeConfig) -> ProgressEntry {
        let store = Shared.store()
        let t = Tutor(store: store)
        let pool = store.items.filter { store.profile.enabledSets.contains($0.topic) }
        return ProgressEntry(date: Date(), mastered: t.mastered().count, total: max(pool.count, 1), due: t.due(now: Date()).count,
                             active: t.learned().count, today: Stats.answersToday, correctToday: Stats.correctToday,
                             streak: Stats.streak, theme: c.theme)
    }
}

struct Ring: View {
    let value: Double
    let theme: WidgetTheme
    var lineWidth: CGFloat = 9

    var body: some View {
        ZStack {
            Circle().stroke(theme.isGelato ? Gel.navy.opacity(0.12) : .white.opacity(0.2), lineWidth: lineWidth)
            Circle().trim(from: 0, to: max(0.02, min(1, value)))
                .stroke(theme.isGelato ? Gel.yellow : .white, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if theme.isGelato {
                Circle().trim(from: 0, to: max(0.02, min(1, value)))
                    .stroke(Gel.navy, style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                    .rotationEffect(.degrees(-90)).padding(lineWidth / 2).opacity(0.35)
            }
        }
    }
}

struct ProgressWidgetView: View {
    @Environment(\.widgetFamily) var envFamily
    // Для скриншотов размер задаётся явно
    var forcedFamily: WidgetFamily? = nil
    var family: WidgetFamily { forcedFamily ?? envFamily }
    let entry: ProgressEntry

    var body: some View {
        let t = entry.theme
        let share = Double(entry.mastered) / Double(entry.total)
        switch family {
        case .accessoryCircular:
            Gauge(value: share) { Text("EN") } currentValueLabel: { Text("\(entry.due)") }
                .gaugeStyle(.accessoryCircular)
                .containerBackground(for: .widget) { Color.clear }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Text("Повторить: \(entry.due)").font(.headline)
                Text("Выучено \(entry.mastered) · серия \(entry.streak) дн.").font(.caption).foregroundStyle(.secondary)
            }
            .containerBackground(for: .widget) { Color.clear }
        case .systemSmall:
            VStack(alignment: .leading, spacing: 6) {
                if t.isGelato { Text("мой прогресс").font(Gel.hand(17)).foregroundStyle(Gel.blue).rotationEffect(.degrees(-3)).padding(.top, 8) }
                HStack(spacing: 10) {
                    ZStack {
                        Ring(value: share, theme: t, lineWidth: 8)
                        Text("\(Int(share * 100))%").font(t.title(14))
                    }
                    .frame(width: 58, height: 58)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(entry.streak)").font(t.title(26))
                        Text(dayWord(entry.streak)).font(t.title(11, heavy: false)).opacity(0.75)
                    }
                }
                Spacer(minLength: 0)
                Text("повторить: \(entry.due)").font(t.title(12, heavy: false)).opacity(0.85)
            }
            .foregroundStyle(t.ink)
            .padding(14)
            .widgetURL(URL(string: "englishbar://quiz"))
            .containerBackground(for: .widget) { ThemedBackground(theme: t, family: family) }
        default:
            HStack(spacing: 16) {
                ZStack {
                    Ring(value: share, theme: t, lineWidth: 11)
                    VStack(spacing: 0) {
                        Text("\(entry.mastered)").font(t.title(24))
                        Text("из \(entry.total)").font(t.title(10, heavy: false)).opacity(0.7)
                    }
                }
                .frame(width: 96, height: 96)
                VStack(alignment: .leading, spacing: 6) {
                    if t.isGelato { Text("мой прогресс").font(Gel.hand(19)).foregroundStyle(Gel.blue).rotationEffect(.degrees(-3)) }
                    stat("flame.fill", "\(entry.streak) \(dayWord(entry.streak)) подряд")
                    stat("checkmark.circle.fill", "сегодня \(entry.correctToday) из \(entry.today)")
                    stat("clock.arrow.circlepath", "ждут повторения: \(entry.due)")
                    Link(destination: URL(string: "englishbar://quiz")!) {
                        Chip(theme: t, systemImage: "play.fill", title: "Повторить", primary: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(t.ink)
            .padding(16)
            .padding(.top, t.isGelato ? 6 : 0)
            .containerBackground(for: .widget) { ThemedBackground(theme: t, family: family) }
        }
    }

    private func stat(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 11, weight: .bold)).frame(width: 14)
            Text(text).font(entry.theme.title(13, heavy: false)).lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    private func dayWord(_ n: Int) -> String {
        let m10 = n % 10, m100 = n % 100
        if m10 == 1 && m100 != 11 { return "день" }
        if (2...4).contains(m10) && !(12...14).contains(m100) { return "дня" }
        return "дней"
    }
}

struct ProgressWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "EnglishBarProgress", intent: ThemeConfig.self, provider: ProgressProvider()) { ProgressWidgetView(entry: $0) }
            .configurationDisplayName("Прогресс")
            .description("Сколько выучено, серия дней и что пора повторить.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
            .contentMarginsDisabled()
    }
}

// MARK: подборка фраз

struct ListEntry: TimelineEntry {
    let date: Date
    let items: [Item]
    let theme: WidgetTheme
}

struct ListProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ListEntry { ListEntry(date: Date(), items: Array(Content.starter().prefix(5)), theme: .gelato) }
    func snapshot(for configuration: ThemeConfig, in context: Context) async -> ListEntry {
        context.isPreview ? placeholder(in: context) : entry(configuration)
    }
    func timeline(for configuration: ThemeConfig, in context: Context) async -> Timeline<ListEntry> {
        Timeline(entries: [entry(configuration)], policy: .after(Date().addingTimeInterval(3 * 3600)))
    }

    private func entry(_ c: ThemeConfig) -> ListEntry {
        let store = Shared.store()
        var ids = Shared.defaults.stringArray(forKey: "listIds") ?? []
        if ids.isEmpty {
            ids = Shared.upcoming(store, count: 12).shuffled().prefix(5).map(\.id)
            Shared.defaults.set(ids, forKey: "listIds")
        }
        return ListEntry(date: Date(), items: ids.compactMap { store.item($0) }, theme: c.theme)
    }
}

struct ListWidgetView: View {
    @Environment(\.widgetFamily) var envFamily
    // Для скриншотов размер задаётся явно
    var forcedFamily: WidgetFamily? = nil
    var family: WidgetFamily { forcedFamily ?? envFamily }
    let entry: ListEntry

    var body: some View {
        let t = entry.theme
        let n = family == .systemLarge ? 5 : 2
        VStack(alignment: .leading, spacing: family == .systemLarge ? 10 : 6) {
            HStack {
                if t.isGelato {
                    Text("подборка на сегодня").font(Gel.hand(20)).foregroundStyle(Gel.blue).rotationEffect(.degrees(-3))
                } else {
                    Text("ПОДБОРКА").font(.system(size: 10, weight: .bold, design: .rounded)).opacity(0.7)
                }
                Spacer()
                Button(intent: RefreshListIntent()) { Chip(theme: t, systemImage: "arrow.clockwise") }.buttonStyle(.plain)
            }
            ForEach(entry.items.prefix(n), id: \.id) { it in
                VStack(alignment: .leading, spacing: 1) {
                    Text(it.en).font(t.title(family == .systemLarge ? 16 : 15)).lineLimit(1).minimumScaleFactor(0.75)
                    Text(it.ru).font(t.title(12, heavy: false)).opacity(0.72).lineLimit(1)
                }
                if family == .systemLarge, it.id != entry.items.prefix(n).last?.id {
                    Rectangle().fill(t.ink.opacity(0.15)).frame(height: 1)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(t.ink)
        .padding(16)
        .padding(.top, t.isGelato ? 6 : 0)
        .containerBackground(for: .widget) { ThemedBackground(theme: t, family: family) }
    }
}

struct ListWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "EnglishBarList", intent: ThemeConfig.self, provider: ListProvider()) { ListWidgetView(entry: $0) }
            .configurationDisplayName("Подборка")
            .description("Несколько фраз с переводом на сегодня.")
            .supportedFamilies([.systemMedium, .systemLarge])
            .contentMarginsDisabled()
    }
}

// MARK: ситуация

struct SituationEntry: TimelineEntry {
    let date: Date
    let item: Item?
    var questionToken: String? = nil
    let language = SituationState.language
    let options: [String]
    let answer: String
    let picked: String?
    let theme: WidgetTheme
}

struct SituationProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SituationEntry {
        SituationEntry(date: Date(), item: CardProvider.sample, options: ["Let's circle back to that.", "Tell me about it.", "Fair enough."],
                       answer: "Let's circle back to that.", picked: nil, theme: .gelato)
    }
    func snapshot(for configuration: ThemeConfig, in context: Context) async -> SituationEntry {
        context.isPreview ? placeholder(in: context) : entry(configuration)
    }
    func timeline(for configuration: ThemeConfig, in context: Context) async -> Timeline<SituationEntry> {
        Timeline(entries: [entry(configuration)], policy: .after(Date().addingTimeInterval(3600)))
    }

    private func entry(_ c: ThemeConfig) -> SituationEntry {
        var s = SituationState.load()
        let it = s.current(in: Shared.store())
        s.save()
        return SituationEntry(date: Date(), item: it, questionToken: s.questionToken, options: s.options, answer: s.answer, picked: s.picked, theme: c.theme)
    }
}

struct SituationWidgetView: View {
    @Environment(\.widgetFamily) var envFamily
    // Для скриншотов размер задаётся явно
    var forcedFamily: WidgetFamily? = nil
    var family: WidgetFamily { forcedFamily ?? envFamily }
    let entry: SituationEntry

    var body: some View {
        let t = entry.theme
        let large = family == .systemLarge
        VStack(alignment: .leading, spacing: large ? 10 : 6) {
            HStack {
                if t.isGelato {
                    Text("как сказать?").font(Gel.hand(20)).foregroundStyle(Gel.blue).rotationEffect(.degrees(-3))
                } else {
                    Text("КАК СКАЗАТЬ").font(.system(size: 10, weight: .bold, design: .rounded)).opacity(0.7)
                }
                Spacer()
                if entry.picked != nil {
                    Button(intent: NextSituationIntent()) { Chip(theme: t, systemImage: "arrow.right", title: "Дальше", primary: true) }.buttonStyle(.plain)
                }
            }
            Text("«\(entry.item?.ru ?? "")»").font(t.title(large ? 22 : 17)).lineLimit(2).minimumScaleFactor(0.7).softShadow(t)
            if large, let ex = entry.item?.example, entry.picked != nil {
                Text(ex).font(t.isGelato ? Gel.hand(19) : .system(size: 13, design: .serif).italic())
                    .foregroundStyle(t.isGelato ? Gel.blue : t.ink).lineLimit(2)
            }
            VStack(spacing: large ? 8 : 5) {
                ForEach(Array(entry.options.enumerated()), id: \.offset) { i, opt in
                    Button(intent: AnswerSituationIntent(index: i, questionToken: entry.questionToken, language: entry.language)) {
                        Text(opt)
                            .font(t.title(13, heavy: t.isGelato))
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10).padding(.vertical, large ? 10 : 5)
                            .foregroundStyle(text(opt))
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(fill(opt)))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(t.isGelato ? Gel.navy : .white.opacity(0.25), lineWidth: t.isGelato ? 1.5 : 0.5))
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(t.isGelato ? Gel.navy : .clear).offset(y: 3))
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(t.ink)
        .padding(14)
        .padding(.top, t.isGelato ? 6 : 0)
        .containerBackground(for: .widget) { ThemedBackground(theme: t, family: family) }
    }

    private func fill(_ opt: String) -> Color {
        let g = entry.theme.isGelato
        guard let p = entry.picked else { return g ? Gel.cream : .white.opacity(0.16) }
        if opt == entry.answer { return g ? Gel.green : Color.green.opacity(0.55) }
        if opt == p { return g ? Gel.red : Color.red.opacity(0.5) }
        return g ? Gel.cream.opacity(0.6) : .white.opacity(0.08)
    }

    private func text(_ opt: String) -> Color {
        guard entry.theme.isGelato else { return .white }
        if let p = entry.picked, opt == entry.answer || opt == p { return Gel.cream }
        return Gel.navy
    }
}

struct SituationWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "EnglishBarSituation", intent: ThemeConfig.self, provider: SituationProvider()) { SituationWidgetView(entry: $0) }
            .configurationDisplayName("Как сказать?")
            .description("Фраза по-русски — выберите, как сказать по-английски.")
            .supportedFamilies([.systemMedium, .systemLarge])
            .contentMarginsDisabled()
    }
}

// MARK: видео

struct VideoEntry: TimelineEntry {
    let date: Date
    let videos: [YouTube.Video]
    let thumbs: [String: UIImage]
    let theme: WidgetTheme
}

struct NextVideoIntent: AppIntent {
    static var title: LocalizedStringResource = "Другое видео"
    func perform() async throws -> some IntentResult {
        let n = Shared.defaults.integer(forKey: "videoOffset")
        Shared.defaults.set(n + 1, forKey: "videoOffset")
        return .result()
    }
}

struct VideoProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> VideoEntry { VideoEntry(date: Date(), videos: [], thumbs: [:], theme: .gelato) }
    func snapshot(for configuration: ThemeConfig, in context: Context) async -> VideoEntry {
        context.isPreview ? placeholder(in: context) : await entry(configuration, family: context.family)
    }
    func timeline(for configuration: ThemeConfig, in context: Context) async -> Timeline<VideoEntry> {
        Timeline(entries: [await entry(configuration, family: context.family)], policy: .after(Date().addingTimeInterval(3 * 3600)))
    }

    private func entry(_ c: ThemeConfig, family: WidgetFamily) async -> VideoEntry {
        let all = Videos.queue(Shared.store())
        let count = family == .systemLarge ? 3 : 1
        let offset = all.isEmpty ? 0 : Shared.defaults.integer(forKey: "videoOffset") % all.count
        let picked = all.isEmpty ? [] : (0..<min(count, all.count)).map { all[(offset + $0) % all.count] }
        var thumbs: [String: UIImage] = [:]
        for v in picked {
            // Превью 320×180 — меньше виджета в пикселях, iOS его нарисует
            if let (data, _) = try? await URLSession.shared.data(from: Videos.thumb(v.id)), let img = UIImage(data: data) {
                thumbs[v.id] = img
            }
        }
        return VideoEntry(date: Date(), videos: picked, thumbs: thumbs, theme: c.theme)
    }
}

struct VideoWidgetView: View {
    @Environment(\.widgetFamily) var envFamily
    // Для скриншотов размер задаётся явно
    var forcedFamily: WidgetFamily? = nil
    var family: WidgetFamily { forcedFamily ?? envFamily }
    let entry: VideoEntry

    var body: some View {
        let t = entry.theme
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if t.isGelato {
                    Text("послушать на английском").font(Gel.hand(19)).foregroundStyle(Gel.blue).rotationEffect(.degrees(-3))
                } else {
                    Text("ВИДЕО").font(.system(size: 10, weight: .bold, design: .rounded)).opacity(0.7)
                }
                Spacer()
                if !entry.videos.isEmpty {
                    Button(intent: NextVideoIntent()) { Chip(theme: t, systemImage: "shuffle") }.buttonStyle(.plain)
                }
            }
            if entry.videos.isEmpty {
                Text("Добавьте каналы на маке и синхронизируйте").font(t.title(14, heavy: false)).opacity(0.8)
            } else if family == .systemLarge {
                ForEach(entry.videos, id: \.id) { v in row(v, t, height: 82) }
            } else {
                row(entry.videos[0], t, height: 96)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(t.ink)
        .padding(14)
        .padding(.top, t.isGelato ? 6 : 0)
        .containerBackground(for: .widget) { ThemedBackground(theme: t, family: family) }
    }

    private func row(_ v: YouTube.Video, _ t: WidgetTheme, height: CGFloat) -> some View {
        Link(destination: URL(string: "englishbar://video?id=\(v.id)")!) {
            HStack(spacing: 10) {
                ZStack {
                    if let img = entry.thumbs[v.id] {
                        Image(uiImage: img).resizable().scaledToFill()
                    } else {
                        Rectangle().fill(t.ink.opacity(0.15))
                    }
                    Image(systemName: "play.fill").font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                        .padding(8).background(Circle().fill(.black.opacity(0.45)))
                }
                .frame(width: height * 16 / 9, height: height)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(t.isGelato ? Gel.navy : .clear, lineWidth: 1.5))
                Text(v.title).font(t.title(13, heavy: t.isGelato)).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct VideoWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "EnglishBarVideo", intent: ThemeConfig.self, provider: VideoProvider()) { VideoWidgetView(entry: $0) }
            .configurationDisplayName("Видео")
            .description("Ролики с ваших каналов — нажмите, откроется YouTube.")
            .supportedFamilies([.systemMedium, .systemLarge])
            .contentMarginsDisabled()
    }
}
