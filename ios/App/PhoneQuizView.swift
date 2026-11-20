import SwiftUI
import EnglishBarCore

// Тест на iPhone: на слух, значение, как сказать, собрать фразу
struct PhoneQuizView: View {
    @EnvironmentObject var state: AppState
    let questions: [Question]
    let close: () -> Void
    @State private var index = 0
    @State private var picked: String?
    @State private var built: [Int] = []
    @State private var correct = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Button("Закрыть", action: close)
                Spacer()
                Text("\(min(index + 1, questions.count)) / \(questions.count)").monospacedDigit().foregroundStyle(.secondary)
            }
            ProgressView(value: Double(index), total: Double(max(questions.count, 1))).tint(.pink)
            if index < questions.count { question(questions[index]) } else { summary }
            Spacer()
        }
        .padding(20)
    }

    @ViewBuilder private func question(_ q: Question) -> some View {
        Text(title(q.kind)).font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
        HStack {
            Text(q.prompt).font(.title2.weight(.semibold))
            Spacer()
            if q.kind == .listening || q.kind == .meaning {
                Button { PhoneSpeaker.shared.say(q.item.en, slow: q.kind == .listening) } label: { Image(systemName: "speaker.wave.2.fill") }
            }
        }
        .onAppear { if q.kind == .listening { PhoneSpeaker.shared.say(q.item.en) } }
        if q.kind == .build { buildBody(q) } else {
            ForEach(q.options, id: \.self) { opt in
                Button { choose(opt, q) } label: {
                    Text(opt).frame(maxWidth: .infinity, alignment: .leading).padding(14)
                        .background(RoundedRectangle(cornerRadius: 12).fill(color(opt, q)))
                }
                .buttonStyle(.plain)
            }
        }
        if picked != nil {
            VStack(alignment: .leading, spacing: 6) {
                Text(picked == q.answer ? "Верно" : "Правильно: \(q.answer)").font(.headline)
                Text("\(q.item.en) — \(q.item.ru)")
                if !q.item.example.isEmpty { Text(q.item.example).italic().foregroundStyle(.secondary) }
                HStack {
                    if picked == q.answer {
                        Button("Уже знаю") { state.tutor.markKnown(q.item.id); state.save(); next() }.buttonStyle(.bordered)
                    }
                    Spacer()
                    Button("Дальше", action: next).buttonStyle(.borderedProminent).tint(.pink)
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.05)))
        }
    }

    private func buildBody(_ q: Question) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(built.isEmpty ? "Нажимайте слова по порядку" : built.map { q.options[$0] }.joined(separator: " "))
                .font(.title3).foregroundStyle(built.isEmpty ? .secondary : .primary)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading).padding(.horizontal, 12)
                .background(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.15)))
            FlowLayout {
                ForEach(Array(q.options.enumerated()), id: \.offset) { i, w in
                    Button {
                        guard picked == nil, !built.contains(i) else { return }
                        built.append(i)
                        if built.count == q.options.count { choose(built.map { q.options[$0] }.joined(separator: " "), q) }
                    } label: {
                        Text(w).padding(.vertical, 8).padding(.horizontal, 12)
                            .background(Capsule().fill(Color.pink.opacity(built.contains(i) ? 0.05 : 0.18)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(correct) из \(questions.count)").font(.largeTitle.bold())
            Button("Готово", action: close).buttonStyle(.borderedProminent).tint(.pink)
        }
    }

    private func choose(_ opt: String, _ q: Question) {
        guard picked == nil else { return }
        picked = opt
        let ok = opt == q.answer
        if ok { correct += 1 }
        state.tutor.record(itemId: q.item.id, correct: ok)
        Stats.bump(correct: ok)
        state.save()
        PhoneSpeaker.shared.say(q.item.en)
    }

    private func next() {
        picked = nil
        built = []
        index += 1
    }

    private func color(_ opt: String, _ q: Question) -> Color {
        guard let p = picked else { return Color.primary.opacity(0.06) }
        if opt == q.answer { return .green.opacity(0.25) }
        if opt == p { return .red.opacity(0.2) }
        return Color.primary.opacity(0.04)
    }

    private func title(_ k: QuestionKind) -> String {
        switch k {
        case .meaning: return "Что это значит"
        case .reverse: return "Как сказать по-английски"
        case .listening: return "На слух"
        case .build: return "Соберите фразу"
        case .speaking: return "Скажите вслух"
        case .grammar: return "Правило"
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 340
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x + sz.width > width { x = 0; y += row + spacing; row = 0 }
            x += sz.width + spacing; row = max(row, sz.height)
        }
        return CGSize(width: width, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x + sz.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += sz.width + spacing; row = max(row, sz.height)
        }
    }
}
