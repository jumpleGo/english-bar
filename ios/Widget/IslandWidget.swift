import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

// Мини-тест в Dynamic Island и на экране блокировки, в стиле Gelato
struct IslandQuizWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: IslandQuizAttributes.self) { ctx in
            // Экран блокировки: кремовая карточка с маркизой и тёмно-синей рамкой
            IslandQuizBody(s: ctx.state)
                .padding(.horizontal, 14).padding(.top, 20).padding(.bottom, 12)
                .background(Gel.cream)
                .overlay(alignment: .top) { Awning().frame(height: 12) }
                .activityBackgroundTint(Gel.cream)
                .activitySystemActionForegroundColor(Gel.navy)
                .widgetURL(URL(string: "englishbar://quiz"))
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    // Остров чёрный всегда — рисуем внутри кремовую карточку Gelato
                    IslandQuizBody(s: ctx.state)
                        .padding(.horizontal, 10).padding(.top, 14).padding(.bottom, 8)
                        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Gel.cream))
                        .overlay(alignment: .top) {
                            Awning().frame(height: 10).clipShape(UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22))
                        }
                        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Gel.yellow, lineWidth: 2))
                }
            } compactLeading: {
                IslandCompact(s: ctx.state, leading: true)
            } compactTrailing: {
                IslandCompact(s: ctx.state, leading: false)
            } minimal: {
                Text("?").font(Gel.manrope(14)).foregroundStyle(Gel.navy)
                    .frame(width: 22, height: 22).background(Circle().fill(Gel.yellow))
            }
            .keylineTint(Gel.yellow)
            .widgetURL(URL(string: "englishbar://quiz"))
        }
    }
}

struct IslandQuizBody: View {
    let s: IslandQuizAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(s.prompt).font(Gel.manrope(18)).foregroundStyle(Gel.navy).lineLimit(1).minimumScaleFactor(0.6)
                Spacer(minLength: 6)
                if s.total > 0 { Text("\(s.correct)/\(s.total)").font(Gel.manrope(13)).foregroundStyle(Gel.blue).monospacedDigit() }
            }
            // Прошлый ответ: перевод и верно ли
            if let prev = s.prev, let ok = s.prevOk {
                Text((ok ? "✓ " : "✗ ") + prev)
                    .font(Gel.manrope(13)).foregroundStyle(ok ? Gel.green : Gel.red)
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
            // Варианты в один ряд — так всё влезает в высоту острова
            HStack(spacing: 6) {
                ForEach(Array(s.options.enumerated()), id: \.offset) { i, opt in
                    Button(intent: IslandAnswerIntent(index: i, itemId: s.itemId)) { pill(opt, primary: false) }.buttonStyle(.plain)
                }
            }
        }
    }

    // Кнопка Gelato: кремовая или жёлтая, тёмно-синяя рамка и сдвинутая тень
    private func pill(_ t: String, primary: Bool) -> some View {
        Text(t).font(Gel.manrope(14)).foregroundStyle(Gel.navy).multilineTextAlignment(.center)
            .lineLimit(2).minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: 40).padding(.horizontal, 4)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(primary ? Gel.yellow : Gel.cream))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Gel.navy, lineWidth: 1.5))
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Gel.navy).offset(y: 2.5))
            .padding(.bottom, 2.5)
    }
}

// Свёрнутый остров по режиму
struct IslandCompact: View {
    let s: IslandQuizAttributes.ContentState
    let leading: Bool

    var body: some View {
        switch s.mode ?? "quiz" {
        case "cards":
            if leading {
                // Одно слово на месте: английское сменяется переводом и обратно
                Text(s.word ?? "EN").font(Gel.manrope(13)).foregroundStyle(s.flipped == true ? Gel.yellow : .white)
                    .lineLimit(1).minimumScaleFactor(0.5)
                    // Не шире ~9 букв: длиннее — ужимается шрифт, а не раздувается остров
                    .frame(maxWidth: 64, alignment: .leading)
                    .contentTransition(.opacity)
                    .id(s.word)
                    .transition(.asymmetric(insertion: .push(from: .bottom), removal: .push(from: .top)))
            } else {
                // Справа пусто — остров не растягивается лишним
                EmptyView()
            }
        case "remind":
            if leading { pill } else {
                Text("тест").font(Gel.manrope(13)).foregroundStyle(Gel.yellow)
            }
        default:
            if leading { pill } else {
                Image(systemName: s.prevOk == nil ? "questionmark" : (s.prevOk == true ? "checkmark" : "xmark"))
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(Gel.navy)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(s.prevOk == nil ? Gel.cream : (s.prevOk == true ? Gel.yellow : Gel.red)))
            }
        }
    }

    private var pill: some View {
        Text("EN").font(Gel.manrope(13)).foregroundStyle(Gel.navy)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(Gel.yellow))
    }
}
