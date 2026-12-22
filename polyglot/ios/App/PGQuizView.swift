import SwiftUI
import EnglishBarCore

// Микротест и тест уровня в стиле Gelato
struct PGQuizView: View {
    @EnvironmentObject var state: PGState
    let run: QuizRun
    let close: () -> Void

    @State private var questions: [Question] = []
    @State private var level: LevelTest?
    @State private var current: Question?
    @State private var index = 0
    @State private var picked: String?
    @State private var built: [Int] = []
    @State private var correct = 0
    @State private var result: Level?
    @State private var finished = false

    private var total: Int { level != nil ? LevelTest.length : questions.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Button("Закрыть", action: close).font(Gel.manrope(15))
                Spacer()
                Text(level != nil ? "Уровень · \(state.lang.russian)" : "Микротест").font(Gel.hand(20)).foregroundStyle(Gel.blue)
                Spacer()
                Text("\(min(index + 1, total))/\(total)").font(Gel.manrope(15)).monospacedDigit()
            }
            ProgressView(value: Double(index), total: Double(max(total, 1))).tint(Gel.navy)
            if finished { summary } else if let q = current { question(q) }
            Spacer()
        }
        .padding(20)
        .foregroundStyle(Gel.navy)
        .background { Paper().ignoresSafeArea() }
        .onAppear {
            questions = run.questions
            level = run.level
            advance()
        }
    }

    private func advance() {
        picked = nil; built = []
        if var l = level {
            if let q = l.next() { level = l; current = q } else { finish() }
        } else if index < questions.count {
            current = questions[index]
        } else {
            finish()
        }
        if let q = current, q.kind == .listening, !finished { Voice.shared.say(q.item.en) }
    }

    private func finish() {
        finished = true
        current = nil
        if let l = level {
            result = l.result
            state.store.profile.level = l.result
            state.save()
        }
    }

    @ViewBuilder private func question(_ q: Question) -> some View {
        Text(title(q.kind)).font(Gel.manrope(12)).opacity(0.6).textCase(.uppercase)
        HStack(alignment: .top) {
            Text(q.prompt).font(promptFont(q)).fixedSize(horizontal: false, vertical: true)
            Spacer()
            if q.kind == .listening || q.kind == .meaning || q.kind == .echo {
                Button { Voice.shared.say(q.item.en, slow: q.kind == .listening) } label: { Image(systemName: "speaker.wave.2.fill") }
                    .buttonStyle(GelButtonStyle(primary: true))
            }
        }
        if q.kind == .echo {
            Text(q.item.en).font(state.lang == .zh ? .system(size: 26, weight: .bold) : Gel.manrope(20)).foregroundStyle(Gel.blue)
            if let tr = q.item.tr { Text(tr).font(Gel.manrope(15, heavy: false)).foregroundStyle(Gel.blue) }
        }
        if q.kind == .echo || q.kind == .speaking {
            VoiceDrill(expected: q.answer, locale: state.lang.locale, say: { Voice.shared.say($0) }, locked: picked != nil) { score, words, heard, _ in
                state.store.speech.append(SpeechAttempt(t: Date(), id: q.item.id, lang: state.lang.rawValue, score: score, heard: heard,
                                                        weak: words.filter { $0.grade != .good }.map(\.word)))
                if picked == nil { choose(score >= Pronunciation.passScore ? q.answer : "—", q, speak: false) } else { state.save() }
            }
            .id(q.id)
        } else if q.kind == .build { buildBody(q) } else {
            VStack(spacing: 10) {
                ForEach(q.options, id: \.self) { opt in
                    Button { choose(opt, q) } label: {
                        Text(opt).font(optionFont).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14).padding(.vertical, 12)
                            .foregroundStyle(textColor(opt, q))
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(fill(opt, q)))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Gel.navy, lineWidth: 2))
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Gel.navy).offset(y: 4))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        if picked == nil {
            HStack(spacing: 12) {
                Button(q.kind == .echo || q.kind == .speaking ? "Не могу говорить" : "Не знаю") { choose("—", q) }.buttonStyle(GelButtonStyle())
                if level != nil {
                    // Новичку незачем угадывать: сразу начальный уровень
                    Button("Начинаю с нуля") { startFromZero() }.buttonStyle(GelButtonStyle())
                }
            }
        }
        if picked != nil { feedback(q) }
    }

    private func startFromZero() {
        level = nil
        result = .a2
        state.store.profile.level = .a2
        state.save()
        finished = true
        current = nil
    }

    private func buildBody(_ q: Question) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(built.isEmpty ? "Нажимайте слова по порядку" : built.map { q.options[$0] }.joined(separator: " "))
                .font(Gel.manrope(18, heavy: !built.isEmpty)).opacity(built.isEmpty ? 0.5 : 1)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading).padding(.leading, 12).padding(.trailing, built.isEmpty ? 12 : 60)
                .overlay(alignment: .trailing) {
                    // Стереть последнее слово
                    if !built.isEmpty && picked == nil {
                        Button { built.removeLast() } label: { Image(systemName: "delete.left.fill") }
                            .buttonStyle(GelButtonStyle(compact: true)).padding(.trailing, 6)
                    }
                }
                .background(RoundedRectangle(cornerRadius: 12).stroke(Gel.navy.opacity(0.3), style: StrokeStyle(lineWidth: 1.5, dash: [5])))
            WrapLayout {
                ForEach(Array(q.options.enumerated()), id: \.offset) { i, w in
                    Button {
                        guard picked == nil else { return }
                        // Повторный тап по выбранному слову убирает его
                        if let at = built.firstIndex(of: i) { built.remove(at: at); return }
                        built.append(i)
                        if built.count == q.buildLength {
                            let attempt = built.map { q.options[$0] }.joined(separator: " ")
                            let ok = QuizBuilder.buildMatches(attempt, answer: q.answer)
                            choose(ok ? q.answer : attempt, q)
                        }
                    } label: { Text(w) }
                    .buttonStyle(GelButtonStyle(selected: false))
                    .opacity(built.contains(i) ? 0.3 : 1)
                }
            }
        }
    }

    private func feedback(_ q: Question) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(picked == q.answer ? "Верно" : (picked == "—" ? "Ответ: \(q.answer)" : "Правильно: \(q.answer)")).font(Gel.manrope(17))
                .foregroundStyle(picked == q.answer ? Gel.green : Gel.navy)
            Text(q.item.en).font(Gel.manrope(16))
            if let tr = q.item.tr { Text(tr).font(Gel.manrope(14, heavy: false)).foregroundStyle(Gel.blue) }
            Text(q.item.ru).font(Gel.manrope(14, heavy: false)).opacity(0.75)
            if let lit = q.item.lit { Text(lit).font(Gel.manrope(13, heavy: false)).foregroundStyle(Gel.blue).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Дальше") { index += 1; advance() }.buttonStyle(GelButtonStyle(primary: true))
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16).fill(Gel.cream))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Gel.navy.opacity(0.3), lineWidth: 1.5))
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let r = result {
                Text("Ваш уровень: \(levelName(r))").font(Gel.manrope(30))
                Text("Фразы подобраны под него. Проверить снова можно на главном экране.").font(Gel.manrope(15, heavy: false))
            } else {
                Text("\(correct) из \(total)").font(Gel.manrope(36))
            }
            Button("Готово", action: close).buttonStyle(GelButtonStyle(primary: true, big: true))
        }
    }

    private func choose(_ opt: String, _ q: Question, speak: Bool = true) {
        guard picked == nil else { return }
        picked = opt
        let ok = opt == q.answer
        if ok { correct += 1 }
        if var l = level {
            l.answer(correct: ok)
            level = l
        } else {
            state.tutor.record(itemId: q.item.id, correct: ok, skill: q.kind.rawValue, picked: opt)
            state.save()
        }
        if speak { Voice.shared.say(q.item.en) }
    }

    private var optionFont: Font { state.lang == .zh ? .system(size: 18, weight: .semibold) : Gel.manrope(16) }

    private func promptFont(_ q: Question) -> Font {
        if state.lang == .zh && q.kind == .meaning { return .system(size: 30, weight: .bold) }
        return Gel.manrope(q.kind == .listening ? 20 : 24)
    }

    private func fill(_ opt: String, _ q: Question) -> Color {
        guard let p = picked else { return Gel.cream }
        if opt == q.answer { return Gel.green }
        if opt == p { return Gel.red }
        return Gel.cream.opacity(0.6)
    }

    private func textColor(_ opt: String, _ q: Question) -> Color {
        if let p = picked, opt == q.answer || opt == p { return Gel.cream }
        return Gel.navy
    }

    private func title(_ k: QuestionKind) -> String {
        switch k {
        case .meaning: "Что это значит"
        case .reverse: "Как сказать"
        case .listening: "На слух"
        case .build: "Соберите фразу"
        case .cloze: "Вставьте слово"
        case .speaking: "Скажите вслух"
        case .grammar: "Правило"
        case .typing: "Напишите"
        case .echo: "Повторите за диктором"
        }
    }

    // Внутренние уровни ядра → привычные названия
    private func levelName(_ l: Level) -> String {
        switch l { case .a2: "A1–A2"; case .b1: "B1"; case .b2: "B2"; case .c1: "B2+" }
    }
}

struct WrapLayout: Layout {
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

// Язык распознавания речи для Полиглота
extension Lang {
    var locale: String {
        switch self {
        case .zh: "zh-CN"
        case .es: "es-ES"
        case .de: "de-DE"
        case .fr: "fr-FR"
        }
    }
}
