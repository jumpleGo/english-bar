import SwiftUI
import EnglishBarCore

enum QuizMode {
    case quiz([Question])
    case level(LevelTest)
}

enum SpeakState: Equatable {
    case idle, recording, thinking
    case done(transcript: String, judgement: Judgement)

    static func == (a: SpeakState, b: SpeakState) -> Bool {
        switch (a, b) {
        case (.idle, .idle), (.recording, .recording), (.thinking, .thinking): return true
        case let (.done(t1, _), .done(t2, _)): return t1 == t2
        default: return false
        }
    }
}

@MainActor
final class QuizModel: ObservableObject {
    let store: Store
    let title: String
    var mode: QuizMode
    var onFinish: (QuizModel) -> Void = { _ in }
    // Текст вместо итога, если заданий не нашлось
    var emptyText: String?

    @Published var question: Question?
    @Published var index = 0
    @Published var total: Int
    @Published var picked: String?
    @Published var built: [String] = []
    @Published var speak: SpeakState = .idle
    @Published var correctCount = 0
    @Published var finished = false
    @Published var mistakes: [Item] = []
    @Published var levelResult: Level?
    @Published var micError: String?
    @Published var draft = ""
    @Published var typed: TypedResult?
    @Published var matching: PairMatchingState?
    @Published var matchingError = false

    private(set) var answerTotal: Int
    // Число исходных вопросов: повторы после ошибки дописываются в конец и в счёт не входят
    private var baseCount = 0
    private var retryIDs = Set<String>()

    private let recorder = Recorder()

    init(store: Store, title: String, mode: QuizMode) {
        self.store = store
        self.title = title
        self.mode = mode
        switch mode {
        case .quiz(let qs):
            total = qs.count
            answerTotal = qs.count
            baseCount = qs.count
        case .level:
            total = LevelTest.length
            answerTotal = LevelTest.length
        }
        advance()
    }

    var answered: Bool {
        if let matching { return matching.isFinished }
        guard let q = question else { return false }
        switch q.kind {
        case .build: return picked != nil
        case .cloze: return picked != nil
        case .speaking: if case .done = speak { return true } else { return picked != nil }
        default: return picked != nil
        }
    }

    var lastCorrect: Bool {
        guard let q = question else { return false }
        switch q.kind {
        case .speaking: if case .done(_, let j) = speak { return j.score >= SpeechJudge.passScore } else { return false }
        case .typing: return typed?.ok ?? false
        case .cloze: return q.isTypedCloze ? (typed?.ok ?? false) : picked == q.answer
        default: return picked == q.answer
        }
    }

    func advance() {
        picked = nil; built = []; draft = ""; typed = nil; speak = .idle; micError = nil; markedKnown = false
        matching = nil; matchingError = false
        switch mode {
        case .quiz(let qs):
            if index < qs.count {
                question = qs[index]
            } else if !qs.contains(where: \.wordOrder), let task = QuizBuilder(store: store).matchingForQuiz(qs, at: index) {
                question = nil
                answerTotal = baseCount + task.items.count
                total = qs.count + 1
                matching = task
            } else { finish() }
        case .level(var t):
            if let q = t.next() { question = q; mode = .level(t) } else { finish() }
        }
        if let q = question, q.kind == .listening, !finished {
            Speaker.shared.say(q.item.en)
        }
    }

    func selectMatchingWord(_ id: String) {
        guard var state = matching else { return }
        state.selectWord(id)
        matching = state
        matchingError = false
    }

    func selectMatchingTranslation(_ id: String) {
        guard var state = matching else { return }
        matchingError = state.selectTranslation(id) == false
        matching = state
        finishMatching()
    }

    private func finishMatching() {
        guard var state = matching, let result = state.recordResult(in: store) else { return }
        matching = state
        correctCount += result.filter(\.ok).count
        mistakes += result.filter { !$0.ok }.map(\.item)
        store.save()
    }

    func choose(_ option: String) {
        guard picked == nil, let q = question else { return }
        picked = option
        commit(correct: option == q.answer, item: q.item)
        Speaker.shared.say(q.item.en)
    }

    func tapWord(_ i: Int) {
        guard let q = question, picked == nil else { return }
        built.append(q.options[i])
        if built.count == q.buildLength {
            let attempt = built.joined(separator: " ")
            let ok = q.buildIsCorrect(attempt)
            picked = ok ? q.answer : attempt
            commit(correct: ok, item: q.item)
            Speaker.shared.say(q.item.en)
        }
    }

    // Проверка введённого перевода
    func submitTyped() {
        guard let q = question, picked == nil, !draft.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let r = AnswerCheck.typed(draft, expected: q.answer)
        typed = r
        picked = draft
        commit(correct: r.ok, item: q.item, hard: r.ok && (r.typo || r.articleSlip))
        Speaker.shared.say(q.item.en)
    }

    func undoWord() { if picked == nil, !built.isEmpty { built.removeLast() } }

    func toggleRecording() {
        guard let q = question else { return }
        switch speak {
        case .idle:
            Task {
                guard await Recorder.requestAccess() else {
                    micError = "Нет доступа к микрофону — разрешите в Настройках → Конфиденциальность."
                    return
                }
                guard Whisper.isReady else {
                    micError = "Модель распознавания ещё не скачана (меню → «Скачать модель речи»)."
                    return
                }
                guard speak == .idle else { return }
                if recorder.start() { speak = .recording } else { micError = "Не удалось начать запись — проверьте микрофон." }
            }
        case .recording:
            recorder.stop()
            speak = .thinking
            Task {
                let text = await Whisper.transcribe(recorder.url) ?? ""
                let j = text.isEmpty
                    ? Judgement(score: 0, better: q.answer, note: "Не расслышал ответ — попробуйте ещё раз.")
                    : await SpeechJudge.judge(russian: q.item.ru, expected: q.answer, transcript: text)
                speak = .done(transcript: text, judgement: j)
                commit(correct: j.score >= SpeechJudge.passScore, item: q.item)
                Speaker.shared.say(j.better)
            }
        default: break
        }
    }

    func skip() {
        if var state = matching {
            guard !state.isFinished else { return }
            state.dontKnow()
            matching = state
            matchingError = false
            finishMatching()
            return
        }
        guard let q = question, !answered else { return }
        if recorder.isRecording { recorder.stop() }
        if q.kind == .speaking {
            speak = .done(transcript: "", judgement: Judgement(score: 0, better: q.answer, note: "Послушайте и повторите вслух."))
        }
        picked = "—"
        commit(correct: false, item: q.item)
        Speaker.shared.say(q.item.en)
    }

    private func commit(correct: Bool, item: Item, hard: Bool = false, skill: String? = nil) {
        let isRetry = index >= baseCount
        if case .quiz(let qs) = mode {
            if !isRetry {
                if correct { correctCount += 1 } else { mistakes.append(item) }
                // Повтор после ошибки: один раз на слово, вопросом на ввод
                if !correct, let q = question, !retryIDs.contains(item.id),
                   let retry = QuizBuilder(store: store).retryQuestion(for: q) {
                    retryIDs.insert(item.id)
                    mode = .quiz(qs + [retry])
                    // Повтор виден в прогрессе, но в счёт ответов не входит
                    total += 1
                }
            }
        } else if correct { correctCount += 1 } else { mistakes.append(item) }
        switch mode {
        case .quiz:
            Tutor(store: store).record(itemId: item.id, correct: correct, skill: skill ?? (isRetry ? "retry" : question?.skill ?? "card"), picked: picked, hard: hard)
        case .level(var t):
            t.answer(correct: correct)
            mode = .level(t)
        }
        store.save()
    }

    @Published var markedKnown = false

    var isRetryQuestion: Bool {
        if case .quiz = mode { return index >= baseCount }
        return false
    }

    // «Уже знаю» после верного ответа вводом или голосом: проверка пройдена, слово уходит из активных
    func markKnown() {
        guard let q = question, case .quiz = mode else { return }
        Tutor(store: store).markKnown(q.item.id, proven: true)
        store.save()
        markedKnown = true
    }

    func stopRecording() {
        if recorder.isRecording { recorder.stop(); speak = .idle }
    }

    func next() {
        index += 1
        advance()
    }

    private func finish() {
        finished = true
        question = nil
        if case .level(let t) = mode {
            levelResult = t.result
            store.profile.level = t.result
            store.save()
        }
        onFinish(self)
    }
}

struct QuizView: View {
    @ObservedObject var model: QuizModel
    var close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            if model.finished { summary } else if let q = model.question { card(q) }
            else if let matching = model.matching { matchingCard(matching) }
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(width: 540, height: 600)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        HStack {
            Text(model.title).font(.headline)
            Spacer()
            if !model.finished {
                Text("\(min(model.index + 1, model.total)) / \(model.total)")
                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .overlay(alignment: .bottom) {
            GeometryReader { g in
                Capsule().fill(Color.accentColor.opacity(0.85))
                    .frame(width: g.size.width * CGFloat(model.index) / CGFloat(max(model.total, 1)), height: 3)
                    .animation(.easeOut(duration: 0.35), value: model.index)
            }
            .frame(height: 3).offset(y: 14)
        }
    }

    @ViewBuilder private func card(_ q: Question) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(model.isRetryQuestion ? "Ещё раз: напишите по-английски" : kindTitle(q.kind))
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
            HStack(alignment: .firstTextBaseline) {
                Text(q.prompt).font(.title2.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if q.kind == .listening || q.kind == .meaning {
                    Button { Speaker.shared.say(q.item.en, slow: q.kind == .listening, force: true) } label: {
                        Image(systemName: "speaker.wave.2.fill")
                    }
                    .buttonStyle(.borderless).help("Прослушать ещё раз (медленно)")
                }
            }
            // Упражнение на правило: перевод предложения виден сразу (если задание не на русском)
            if q.kind == .grammar, !q.item.ru.isEmpty, q.prompt.range(of: "\\p{Cyrillic}", options: .regularExpression) == nil {
                Text(q.item.ru).font(.callout).foregroundStyle(.blue)
            }
            switch q.kind {
            case .build: buildBody(q)
            case .speaking: speakBody(q)
            case .typing: typeBody(q)
            case .cloze: if q.isTypedCloze { typeBody(q) } else { optionsBody(q) }
            default: optionsBody(q)
            }
            if model.answered { feedback(q) }
        }
        .transition(.opacity.combined(with: .move(edge: .trailing)))
        .id(q.id)
        .animation(.easeOut(duration: 0.25), value: model.answered)
    }

    private func matchingCard(_ state: PairMatchingState) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Сопоставьте пары").font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                Text("Выберите английское слово, затем его перевод.").font(.title3)
                HStack(alignment: .top, spacing: 12) {
                    matchingColumn(state, translations: false)
                    matchingColumn(state, translations: true)
                }
                if model.matchingError {
                    Text("Не та пара — попробуйте ещё раз.").font(.callout).foregroundStyle(.red)
                }
                if state.isFinished {
                    Text("Верных пар: \(state.items.count - state.mistakenIDs.count) из \(state.items.count)")
                        .font(.callout.weight(.semibold))
                    ForEach(state.items, id: \.id) { item in
                        Text("\(item.en) — \(item.ru)").font(.callout)
                            .foregroundStyle(state.mistakenIDs.contains(item.id) ? Color.red : Color.green)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack {
                        Spacer()
                        Button("Дальше", action: model.next).keyboardShortcut(.return, modifiers: []).controlSize(.large)
                    }
                } else {
                    Button("Не знаю", action: model.skip).buttonStyle(.link)
                }
            }
        }
    }

    private func matchingColumn(_ state: PairMatchingState, translations: Bool) -> some View {
        VStack(spacing: 8) {
            Text(translations ? "Перевод" : "Слово").font(.caption).foregroundStyle(.secondary)
            ForEach(translations ? state.translationIDs : state.wordIDs, id: \.self) { id in
                if let item = state.items.first(where: { $0.id == id }) {
                    Button {
                        if translations { model.selectMatchingTranslation(id) } else { model.selectMatchingWord(id) }
                    } label: {
                        Text(translations ? item.ru : item.en)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 9).fill(matchingColor(id, state, translations: translations)))
                    }
                    .buttonStyle(.plain)
                    .disabled(state.isFinished || state.matchedIDs.contains(id) || (translations && state.selectedWordID == nil))
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func matchingColor(_ id: String, _ state: PairMatchingState, translations: Bool) -> Color {
        if state.matchedIDs.contains(id) {
            return state.mistakenIDs.contains(id) ? Color.red.opacity(0.22) : Color.green.opacity(0.25)
        }
        if !translations, state.selectedWordID == id { return Color.accentColor.opacity(0.25) }
        return Color.primary.opacity(0.06)
    }

    private func optionsBody(_ q: Question) -> some View {
        VStack(spacing: 8) {
            ForEach(Array(q.options.enumerated()), id: \.offset) { i, opt in
                Button { model.choose(opt) } label: {
                    HStack {
                        Text("\(i + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 16)
                        Text(opt).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 9).padding(.horizontal, 12)
                    .background(RoundedRectangle(cornerRadius: 9).fill(optionColor(opt, q)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: [])
            }
        }
    }

    private func optionColor(_ opt: String, _ q: Question) -> Color {
        guard let picked = model.picked else { return Color.primary.opacity(0.06) }
        if opt == q.answer { return Color.green.opacity(0.25) }
        if opt == picked { return Color.red.opacity(0.22) }
        return Color.primary.opacity(0.04)
    }

    private func buildBody(_ q: Question) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.built.isEmpty ? "Нажимайте слова по порядку" : model.built.joined(separator: " "))
                .font(.title3).foregroundStyle(model.built.isEmpty ? .secondary : .primary)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.horizontal, 12)
                .background(RoundedRectangle(cornerRadius: 9).stroke(Color.primary.opacity(0.15)))
            FlowWords(words: q.options, used: usedIndices(q)) { model.tapWord($0) }
            if model.picked == nil && !model.built.isEmpty {
                Button("Убрать последнее", action: model.undoWord).buttonStyle(.link)
            }
        }
    }

    // Какие слова уже использованы (с учётом повторов)
    private func usedIndices(_ q: Question) -> Set<Int> {
        var used = Set<Int>()
        for w in model.built {
            if let i = q.options.indices.first(where: { q.options[$0] == w && !used.contains($0) }) { used.insert(i) }
        }
        return used
    }

    private func typeBody(_ q: Question) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("Напишите по-английски", text: $model.draft)
                    .textFieldStyle(.roundedBorder).font(.title3)
                    .disableAutocorrection(true)
                    .disabled(model.picked != nil)
                    .onSubmit(model.submitTyped)
                if model.picked == nil {
                    Button("Проверить", action: model.submitTyped)
                    Button("Не знаю", action: model.skip).buttonStyle(.link)
                }
            }
            if let r = model.typed {
                // Слова эталона: зелёные — совпали, красные — ошибка
                WrapLayout(spacing: 6) {
                    ForEach(Array(r.words.enumerated()), id: \.offset) { _, w in
                        Text(w.word).font(.title3.weight(.semibold))
                            .foregroundStyle(w.ok ? Color.green : Color.red)
                    }
                }
                if r.typo { Text("Засчитано, но есть опечатка").font(.callout).foregroundStyle(.orange) }
                else if r.articleSlip { Text("Засчитано, но артикль").font(.callout).foregroundStyle(.orange) }
            }
        }
    }

    private func speakBody(_ q: Question) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Button(action: model.toggleRecording) {
                    Label(recordTitle, systemImage: model.speak == .recording ? "stop.circle.fill" : "mic.circle.fill")
                        .font(.title3)
                }
                .controlSize(.large)
                .disabled(model.speak == .thinking || model.answered)
                .keyboardShortcut(.space, modifiers: [])
                if model.speak == .thinking { ProgressView().controlSize(.small) }
                Spacer()
                if !model.answered {
                    Button("Не знаю", action: model.skip).buttonStyle(.link)
                }
            }
            if let err = model.micError { Text(err).font(.callout).foregroundStyle(.orange) }
        }
    }

    private var recordTitle: String {
        switch model.speak {
        case .recording: return "Стоп"
        case .thinking: return "Слушаю…"
        default: return "Ответить голосом"
        }
    }

    @ViewBuilder private func feedback(_ q: Question) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if case .done(let t, let j) = model.speak {
                Text("Вы сказали: «\(t)»").font(.callout).foregroundStyle(.secondary)
                Text("Естественно: \(j.better)").font(.callout.weight(.semibold))
                Text(j.note).font(.callout).foregroundStyle(.secondary)
            } else {
                Text(model.lastCorrect ? "Верно" : QuizBuilder.reveal(q))
                    .font(.callout.weight(.semibold)).foregroundStyle(model.lastCorrect ? .green : .primary)
            }
            Text(q.item.ru.isEmpty ? q.item.en : "\(q.item.en) — \(q.item.ru)").font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            if let lit = q.item.lit {
                Text("Как построено: \(lit)").font(.callout).foregroundStyle(.blue).fixedSize(horizontal: false, vertical: true)
            }
            if !q.item.example.isEmpty {
                Text(q.item.example).font(.callout.italic()).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if model.lastCorrect, model.levelResult == nil, case .quiz = model.mode, !model.isRetryQuestion,
                   q.kind == .typing || q.kind == .speaking || q.isTypedCloze {
                    Button(model.markedKnown ? "Убрано из активных" : "Уже знаю — убрать", action: model.markKnown)
                        .disabled(model.markedKnown)
                        .keyboardShortcut("k", modifiers: [])
                }
                Spacer()
                Button("Дальше", action: model.next).keyboardShortcut(.return, modifiers: []).controlSize(.large)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let level = model.levelResult {
                Text("Ваш уровень: \(level.title)").font(.largeTitle.weight(.bold))
                Text("Фразы и тесты подстроены под него. Пройти заново можно в меню.").foregroundStyle(.secondary)
            } else if model.answerTotal == 0, let empty = model.emptyText {
                Text(empty).font(.title3).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("\(model.correctCount) из \(model.answerTotal)").font(.largeTitle.weight(.bold))
                Text(model.mistakes.isEmpty ? "Без ошибок." : "Повторим чуть позже:").foregroundStyle(.secondary)
            }
            if model.levelResult == nil {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(Set(model.mistakes)), id: \.id) { item in
                            HStack {
                                Text(item.en).fontWeight(.medium)
                                Text("— \(item.ru)").foregroundStyle(.secondary)
                                Spacer()
                                Button { Speaker.shared.say(item.en, force: true) } label: { Image(systemName: "speaker.wave.2") }
                                    .buttonStyle(.borderless)
                            }
                        }
                    }
                }
            }
            HStack { Spacer(); Button("Готово", action: close).keyboardShortcut(.return, modifiers: []).controlSize(.large) }
        }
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

// Слова-кнопки с переносом строк
struct FlowWords: View {
    let words: [String]
    let used: Set<Int>
    let tap: (Int) -> Void

    var body: some View {
        WrapLayout(spacing: 8) {
            ForEach(Array(words.enumerated()), id: \.offset) { i, w in
                Button { tap(i) } label: {
                    Text(w).padding(.vertical, 6).padding(.horizontal, 10)
                        .background(Capsule().fill(Color.accentColor.opacity(used.contains(i) ? 0.05 : 0.15)))
                }
                .buttonStyle(.plain)
                .disabled(used.contains(i))
                .opacity(used.contains(i) ? 0.35 : 1)
            }
        }
    }
}

struct WrapLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 480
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
