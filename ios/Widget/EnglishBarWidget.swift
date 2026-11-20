import SwiftUI
import WidgetKit
import EnglishBarCore

struct CardEntry: TimelineEntry {
    let date: Date
    let item: Item?
}

struct CardProvider: TimelineProvider {
    static let sample = Item(id: "sample", kind: .phrase, en: "Let's circle back to that.", ru: "Давайте вернёмся к этому позже.",
                             example: "Good idea, let's circle back to that next week.", topic: "calls", level: .c1)

    func placeholder(in context: Context) -> CardEntry { CardEntry(date: Date(), item: CardProvider.sample) }

    func getSnapshot(in context: Context, completion: @escaping (CardEntry) -> Void) {
        completion(CardEntry(date: Date(), item: Shared.upcoming(Shared.store(), count: 1).first ?? CardProvider.sample))
    }

    // Новая карточка каждые 30 минут на ближайшие 6 часов
    func getTimeline(in context: Context, completion: @escaping (Timeline<CardEntry>) -> Void) {
        let items = Shared.upcoming(Shared.store(), count: 12)
        let now = Date()
        let entries = items.enumerated().map { i, it in CardEntry(date: now.addingTimeInterval(Double(i) * 1800), item: it) }
        completion(Timeline(entries: entries.isEmpty ? [CardEntry(date: now, item: nil)] : entries, policy: .atEnd))
    }
}

struct CardWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: CardEntry

    var body: some View {
        let item = entry.item
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text(item?.en ?? "EnglishBar").font(.headline).lineLimit(2).minimumScaleFactor(0.8)
                Text(item?.ru ?? "Откройте приложение").font(.caption).lineLimit(1).foregroundStyle(.secondary)
            }
            .containerBackground(for: .widget) { Color.clear }
        case .accessoryInline:
            Text(item.map { "\($0.en) — \($0.ru)" } ?? "EnglishBar")
        default:
            VStack(alignment: .leading, spacing: 6) {
                Text(item?.en ?? "EnglishBar")
                    .font(family == .systemSmall ? .headline : .title3.weight(.semibold))
                    .minimumScaleFactor(0.7)
                Text(item?.ru ?? "Откройте приложение")
                    .font(family == .systemSmall ? .caption : .callout)
                    .opacity(0.9)
                if family != .systemSmall, let ex = item?.example, !ex.isEmpty {
                    Spacer(minLength: 0)
                    Text(ex).font(.caption.italic()).opacity(0.8).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .containerBackground(for: .widget) { Shared.gradient }
        }
    }
}

@main
struct EnglishBarWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "EnglishBarCard", provider: CardProvider()) { CardWidgetView(entry: $0) }
            .configurationDisplayName("Фраза дня")
            .description("Фраза и перевод, меняется каждые полчаса.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}
