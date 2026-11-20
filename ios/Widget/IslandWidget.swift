import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

// Мини-тест в Dynamic Island и на экране блокировки, в стиле Gelato
struct IslandQuizWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: IslandQuizAttributes.self) { ctx in
            IslandQuizBody(s: ctx.state, onDark: false)
                .padding(14)
                .activityBackgroundTint(Gel.cream)
                .activitySystemActionForegroundColor(Gel.navy)
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    IslandQuizBody(s: ctx.state, onDark: true).padding(.horizontal, 4)
                }
            } compactLeading: {
                Text("EN").font(Gel.manrope(13)).foregroundStyle(Gel.yellow)
            } compactTrailing: {
                Image(systemName: ctx.state.picked == nil ? "questionmark.bubble.fill" : (ctx.state.picked == ctx.state.answer ? "checkmark.circle.fill" : "xmark.circle.fill"))
                    .foregroundStyle(ctx.state.picked == nil ? Gel.yellow : (ctx.state.picked == ctx.state.answer ? Gel.green : Gel.red))
            } minimal: {
                Image(systemName: "questionmark.bubble.fill").foregroundStyle(Gel.yellow)
            }
            .keylineTint(Gel.yellow)
        }
    }
}

struct IslandQuizBody: View {
    let s: IslandQuizAttributes.ContentState
    let onDark: Bool

    private var ink: Color { onDark ? Gel.cream : Gel.navy }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(s.prompt).font(Gel.manrope(16)).foregroundStyle(ink).lineLimit(2).minimumScaleFactor(0.8)
                Spacer(minLength: 6)
                if s.total > 0 { Text("\(s.correct)/\(s.total)").font(Gel.manrope(12)).foregroundStyle(Gel.yellow).monospacedDigit() }
            }
            if let p = s.picked {
                Text(p == s.answer ? "Верно — \(s.answer)" : "Правильно: \(s.answer)")
                    .font(Gel.manrope(14)).foregroundStyle(p == s.answer ? (onDark ? Gel.green.opacity(0.9) : Gel.green) : ink)
                    .lineLimit(2).minimumScaleFactor(0.8)
                HStack(spacing: 8) {
                    Button(intent: IslandNextIntent()) { pill("Дальше", primary: true) }.buttonStyle(.plain)
                    Button(intent: IslandStopIntent()) { pill("Хватит", primary: false) }.buttonStyle(.plain)
                }
            } else {
                ForEach(Array(s.options.enumerated()), id: \.offset) { i, opt in
                    Button(intent: IslandAnswerIntent(index: i)) { pill(opt, primary: false) }.buttonStyle(.plain)
                }
            }
        }
    }

    private func pill(_ t: String, primary: Bool) -> some View {
        Text(t).font(Gel.manrope(13)).foregroundStyle(Gel.navy).lineLimit(1).minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(primary ? Gel.yellow : Gel.cream))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Gel.navy, lineWidth: 1.5))
    }
}
