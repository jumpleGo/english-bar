import SwiftUI
import EnglishBarCore

// Тест в стиле Gelato: на слух, значение, как сказать, собрать фразу, правило
struct PhoneQuizView: View {
    @EnvironmentObject var state: AppState
    let questions: [Question]
    var title = "Тест"
    // Текст вместо итога, если заданий не нашлось
    var emptyText: String? = nil
    let close: () -> Void
    // Режим «Полёт»: в итоге круга — кнопка следующего круга
    var nextRound: (() -> Void)? = nil
    @State private var index = 0
    @State private var picked: String?
    @State private var built: [Int] = []
    @State private var correct = 0
    @State private var matching: PairMatchingState?
    @State private var matchingError = false
    @State private var audioResult: Bool?
    @State private var audioToken: UUID?
    @State private var active = true
    @State private var skippedAudio = 0
    // Повторы после ошибок: вводом, в конце теста
    @State private var extra: [Question] = []

    private var all: [Question] { questions + extra }
    private var questionTotal: Int { all.count + (matching == nil ? 0 : 1) }
    private var answerTotal: Int { questions.count - skippedAudio + (matching?.items.count ?? 0) }

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Button("Закрыть", action: finish).font(Gel.manrope(15))
                        Spacer()
                        Text(title).font(Gel.hand(20)).foregroundStyle(Gel.blue).lineLimit(1)
                        Spacer()
                        Text("\(min(index + 1, questionTotal))/\(questionTotal)").font(Gel.manrope(15)).monospacedDigit()
                    }
                    ProgressView(value: Double(index), total: Double(max(questionTotal, 1))).tint(Gel.navy)
                    if index < all.count { question(all[index]) }
                    else if index == all.count, let matching { matchingQuestion(matching) }
                    else { summary }
                }
                .padding(20)
                .padding(.top, 14)
            }
            .scrollIndicators(.hidden)
            Awning().frame(height: 12).ignoresSafeArea(edges: .top)
        }
        .foregroundStyle(Gel.navy)
        .background { paper.ignoresSafeArea() }
        .onAppear { active = true }
        .onDisappear { active = false; stopAudio(); PhoneSounds.shared.unload() }
    }

    private var paper: some View {
        Gel.cream
            .overlay { if let img = UIImage(named: "bg_paper_large") { Image(uiImage: img).resizable().scaledToFill().opacity(0.9) } }
            .clipped()
    }

    @ViewBuilder private func question(_ q: Question) -> some View {
        Text(isRetry(q) ? "Ещё раз: напишите по-английски" : kindTitle(q.kind)).font(Gel.manrope(12)).opacity(0.6).textCase(.uppercase)
        HStack(alignment: .top) {
            Text(q.prompt).font(Gel.manrope(q.kind == .grammar ? 21 : 24)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if q.kind == .listening || q.kind == .meaning || q.kind == .echo {
                Button { playQuestion(q, slow: q.kind == .listening) } label: { Image(systemName: "speaker.wave.2.fill") }
                    .buttonStyle(GelButtonStyle(primary: true))
            }
        }
        .task(id: q.id) { if !Task.isCancelled, needsAudio(q) { playQuestion(q) } }
        if needsAudio(q), picked == nil {
            if audioResult == false {
                Text("Звук недоступен. Проверьте связь с компьютером.")
                    .font(Gel.manrope(15)).foregroundStyle(Gel.red)
                Button("Повторить попытку") { playQuestion(q) }.buttonStyle(GelButtonStyle(primary: true))
                Button("Пропустить без оценки") { skipAudio(q) }.buttonStyle(GelButtonStyle())
            } else if audioResult == nil {
                Text("Загружаем звук…").font(Gel.manrope(15))
            }
        }
        // Упражнение на правило: перевод предложения виден сразу (если задание не на русском)
        if q.kind == .grammar, !q.item.ru.isEmpty, q.prompt.range(of: "\\p{Cyrillic}", options: .regularExpression) == nil {
            Text(q.item.ru).font(Gel.manrope(15, heavy: false)).foregroundStyle(Gel.blue).fixedSize(horizontal: false, vertical: true)
        }
        if q.kind == .echo {
            // Фраза видна: задача — произнести её понятно
            Text(q.item.en).font(Gel.manrope(20)).foregroundStyle(Gel.blue).fixedSize(horizontal: false, vertical: true)
        }
        if q.kind == .echo || q.kind == .speaking {
            VoiceDrill(expected: q.answer, locale: "en-US", say: { _ in playQuestion(q) }, locked: picked != nil || (q.kind == .echo && audioResult != true),
                       revealAudio: q.kind == .echo || picked != nil, onAttempt: { score, words, heard, sound in
                voiceAttempt(q, score: score, words: words, heard: heard, sound: sound)
            }, analyze: PhoneSounds.bundled ? { await PhoneSounds.shared.check(q.answer, $0) } : nil)
            .id(q.id)
            .disabled(q.kind == .echo && audioResult != true)
        } else if q.kind == .typing || q.isTypedCloze {
            TypingDrill(expected: q.answer) { r, text in
                choose(r.ok ? q.answer : text, q, ok: r.ok, hard: r.ok && (r.typo || r.articleSlip))
            }
            .id(q.id)
        } else if q.kind == .build { buildBody(q) } else {
            VStack(spacing: 10) {
                ForEach(q.options, id: \.self) { opt in
                    Button { choose(opt, q) } label: {
                        Text(opt).font(Gel.manrope(16)).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14).padding(.vertical, 12)
                            .foregroundStyle(textColor(opt, q))
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(fill(opt, q)))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Gel.navy, lineWidth: 2))
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Gel.navy).offset(y: 4))
                    }
                    .buttonStyle(.plain)
                    .disabled(needsAudio(q) && audioResult != true)
                }
            }
        }
        if picked == nil {
            Button(q.kind == .echo || q.kind == .speaking ? "Не могу сейчас говорить" : "Не знаю") { choose("—", q) }.buttonStyle(GelButtonStyle())
                .disabled(needsAudio(q) && audioResult != true)
        } else {
            feedback(q)
        }
    }

    private func matchingQuestion(_ pairs: PairMatchingState) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Сопоставьте пары").font(Gel.manrope(12)).opacity(0.6).textCase(.uppercase)
            Text("Выберите английское слово, затем его перевод.").font(Gel.manrope(20))
            HStack(alignment: .top, spacing: 12) {
                matchingColumn(pairs, translations: false)
                matchingColumn(pairs, translations: true)
            }
            if matchingError {
                Text("Не та пара — попробуйте ещё раз.").font(Gel.manrope(15)).foregroundStyle(Gel.red)
            }
            if pairs.isFinished {
                GelCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Верных пар: \(pairs.items.count - pairs.mistakenIDs.count) из \(pairs.items.count)")
                            .font(Gel.manrope(17))
                        ForEach(pairs.items, id: \.id) { item in
                            Text("\(item.en) — \(item.ru)").font(Gel.manrope(15, heavy: false))
                                .foregroundStyle(pairs.mistakenIDs.contains(item.id) ? Gel.red : Gel.green)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        HStack {
                            Spacer()
                            Button("Дальше", action: next).buttonStyle(GelButtonStyle(primary: true))
                        }
                    }
                }
            } else {
                Button("Не знаю", action: skipMatching).buttonStyle(GelButtonStyle())
            }
        }
    }

    private func matchingColumn(_ pairs: PairMatchingState, translations: Bool) -> some View {
        VStack(spacing: 10) {
            Text(translations ? "Перевод" : "Слово").font(Gel.manrope(12)).opacity(0.6)
            ForEach(translations ? pairs.translationIDs : pairs.wordIDs, id: \.self) { id in
                if let item = pairs.items.first(where: { $0.id == id }) {
                    Button {
                        if translations { selectMatchingTranslation(id) } else { selectMatchingWord(id) }
                    } label: {
                        Text(translations ? item.ru : item.en).font(Gel.manrope(15))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.horizontal, 10).padding(.vertical, 8)
                            .foregroundStyle(pairs.matchedIDs.contains(id) ? Gel.cream : Gel.navy)
                            .background(RoundedRectangle(cornerRadius: 14).fill(matchingFill(id, pairs, translations: translations)))
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Gel.navy, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .disabled(pairs.isFinished || pairs.matchedIDs.contains(id) || (translations && pairs.selectedWordID == nil))
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func matchingFill(_ id: String, _ pairs: PairMatchingState, translations: Bool) -> Color {
        if pairs.matchedIDs.contains(id) { return pairs.mistakenIDs.contains(id) ? Gel.red : Gel.green }
        if !translations, pairs.selectedWordID == id { return Gel.yellow }
        return Gel.cream
    }

    private func selectMatchingWord(_ id: String) {
        guard var pairs = matching else { return }
        pairs.selectWord(id)
        matching = pairs
        matchingError = false
    }

    private func selectMatchingTranslation(_ id: String) {
        guard var pairs = matching else { return }
        matchingError = pairs.selectTranslation(id) == false
        matching = pairs
        finishMatching()
    }

    private func skipMatching() {
        guard var pairs = matching, !pairs.isFinished else { return }
        pairs.dontKnow()
        matching = pairs
        matchingError = false
        finishMatching()
    }

    private func finishMatching() {
        guard var pairs = matching, let result = pairs.recordResult(in: state.store) else { return }
        matching = pairs
        correct += result.filter(\.ok).count
        for answer in result { Stats.bump(correct: answer.ok) }
        state.save()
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
            FlowLayout {
                ForEach(Array(q.options.enumerated()), id: \.offset) { i, w in
                    Button {
                        guard picked == nil else { return }
                        // Повторный тап по выбранному слову убирает его
                        if let at = built.firstIndex(of: i) { built.remove(at: at); return }
                        built.append(i)
                        if built.count == q.buildLength {
                            let attempt = built.map { q.options[$0] }.joined(separator: " ")
                            let ok = q.buildIsCorrect(attempt)
                            choose(ok ? q.answer : attempt, q, ok: ok)
                        }
                    } label: { Text(w) }
                    .buttonStyle(GelButtonStyle(compact: true))
                    .opacity(built.contains(i) ? 0.3 : 1)
                }
            }
        }
    }

    private func feedback(_ q: Question) -> some View {
        GelCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(picked == q.answer ? "Верно" : QuizBuilder.reveal(q)).font(Gel.manrope(17))
                    .foregroundStyle(picked == q.answer ? Gel.green : Gel.navy)
                // Предложение, перевод, как построено и почему так
                Text(q.item.en).font(Gel.manrope(16)).fixedSize(horizontal: false, vertical: true)
                if !q.item.ru.isEmpty { Text(q.item.ru).font(Gel.manrope(15, heavy: false)).fixedSize(horizontal: false, vertical: true) }
                if let lit = q.item.lit {
                    Text(lit).font(Gel.manrope(13, heavy: false)).foregroundStyle(Gel.blue).fixedSize(horizontal: false, vertical: true)
                }
                if !q.item.example.isEmpty {
                    Text(q.item.example).font(q.kind == .grammar ? Gel.manrope(13, heavy: false) : Gel.hand(19))
                        .foregroundStyle(q.kind == .grammar ? Gel.navy.opacity(0.7) : Gel.blue).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    if picked == q.answer, q.kind == .typing || q.kind == .speaking || q.isTypedCloze, !isRetry(q) {
                        Button("Уже знаю") { state.tutor.markKnown(q.item.id, proven: true); state.save(); next() }
                            .buttonStyle(GelButtonStyle(compact: true))
                    }
                    Spacer()
                    Button("Дальше", action: next).buttonStyle(GelButtonStyle(primary: true))
                }
                .padding(.top, 4)
            }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 14) {
            if questions.isEmpty, let emptyText {
                Text(emptyText).font(Gel.manrope(20)).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("\(correct) из \(answerTotal)").font(Gel.manrope(38))
                Text(answerTotal == 0 ? "Нет ответов для оценки" : correct == answerTotal ? "Без ошибок" : "Ошибки вернутся на повторение чуть позже").font(Gel.hand(22)).foregroundStyle(Gel.blue)
            }
            if !extra.isEmpty { Text("Повторено после ошибок: \(extra.count)").font(Gel.manrope(15)) }
            if skippedAudio > 0 { Text("Без звука пропущено: \(skippedAudio) — без оценки.").font(Gel.manrope(15)) }
            if let nextRound {
                Button { stopAudio(); nextRound() } label: { Label("Следующий круг", systemImage: "arrow.right") }
                    .buttonStyle(GelButtonStyle(primary: true, big: true))
                Button("Закончить", action: finish).buttonStyle(GelButtonStyle())
            } else {
                Button("Готово", action: finish).buttonStyle(GelButtonStyle(primary: true, big: true))
            }
        }
    }

    // Попытка произношения: в журнал пишется каждая, засчитывается первая
    private func voiceAttempt(_ q: Question, score: Int, words: [SpokenWord], heard: String, sound: SoundReport?) {
        guard isCurrent(q), !needsAudio(q) || audioResult == true else { return }
        state.store.speech.append(SpeechAttempt(t: Date(), id: q.item.id, lang: "en", score: score, heard: heard,
                                                weak: words.filter { $0.grade != .good }.map(\.word),
                                                tested: sound?.tested, slips: sound?.slips))
        if picked == nil {
            // «Скажите вслух» засчитывается, только если сказаны все значимые слова
            // С акцентом распознавание слышит другое слово («sink»), поэтому при разборе звуков смотрим, все ли слова прозвучали
            let recalled = Pronunciation.recalled(expected: q.answer, heard: heard)
                || sound?.allSaid == true
            let passed = q.kind == .speaking ? recalled && (sound != nil || score >= Pronunciation.passScore) : score >= Pronunciation.passScore
            choose(passed ? q.answer : "—", q, speak: false)
        } else {
            state.save()
        }
    }

    private func choose(_ opt: String, _ q: Question, ok known: Bool? = nil, hard: Bool = false, skill: String? = nil, speak: Bool = true) {
        guard isCurrent(q), picked == nil, !needsAudio(q) || audioResult == true else { return }
        picked = opt
        let ok = known ?? (opt == q.answer)
        let retry = isRetry(q)
        if ok, !retry { correct += 1 }
        state.tutor.record(itemId: q.item.id, correct: ok, skill: skill ?? (retry ? "retry" : q.skill), picked: opt, hard: hard)
        if !retry { Stats.bump(correct: ok) }
        // Ошибка: тот же элемент вернётся в конце теста вводом
        if !ok, !retry, !extra.contains(where: { $0.item.id == q.item.id }),
           let again = QuizBuilder(store: state.store).retryQuestion(for: q) {
            extra.append(again)
        }
        state.save()
        Task { @MainActor in await Notifier.shared.pruneDeferredPending(itemId: q.item.id) }
        if speak { audioToken = PhoneSpeaker.shared.say(q.item.en) }
    }

    private func needsAudio(_ q: Question) -> Bool { q.kind == .listening || q.kind == .echo }

    private func isCurrent(_ q: Question) -> Bool {
        active && index < all.count && all[index].id == q.id
    }

    private func isRetry(_ q: Question) -> Bool { extra.contains { $0.id == q.id } }

    private func playQuestion(_ q: Question, slow: Bool = false) {
        guard isCurrent(q) else { return }
        if needsAudio(q), picked == nil { audioResult = nil }
        audioToken = PhoneSpeaker.shared.say(q.item.en, slow: slow) { ok in
            guard isCurrent(q), picked == nil, needsAudio(q) else { return }
            audioResult = ok
        }
    }

    private func stopAudio() {
        audioResult = nil
        if let token = audioToken { PhoneSpeaker.shared.cancel(token) }
        audioToken = nil
    }

    private func skipAudio(_ q: Question) {
        guard isCurrent(q), picked == nil, needsAudio(q), audioResult == false else { return }
        skippedAudio += 1
        advance()
    }

    private func finish() { active = false; stopAudio(); close() }

    private func next() {
        guard index < questionTotal, picked != nil || matching?.isFinished == true else { return }
        advance()
    }

    private func advance() {
        stopAudio()
        picked = nil
        built = []
        matchingError = false
        index += 1
        if !all.contains(where: \.wordOrder), let task = QuizBuilder(store: state.store).matchingForQuiz(all, at: index) {
            matching = task
        }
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

    private func kindTitle(_ k: QuestionKind) -> String {
        switch k {
        case .meaning: return "Что это значит"
        case .reverse: return "Как сказать по-английски"
        case .listening: return "На слух"
        case .build: return "Соберите фразу"
        case .cloze: return "Вставьте слово"
        case .speaking: return "Скажите вслух"
        case .grammar: return "Правило"
        case .typing: return "Напишите по-английски"
        case .echo: return "Повторите за диктором"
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
