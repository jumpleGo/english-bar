import SwiftUI
import EnglishBarCore

// Говорение с новыми словами: рассказ из 5 слов или ответы на вопросы, разбор Claude
struct StoryView: View {
    @EnvironmentObject var state: AppState
    let close: () -> Void

    enum Mode { case story, questions }
    @State private var mode: Mode = .story
    @State private var words: [Item] = []
    @State private var questions: [StoryTask.Question] = []
    @State private var step = 0
    @State private var answers: [String] = []
    @State private var transcript = ""
    @State private var review: StoryReview?
    @State private var busy = false
    @State private var error: String?
    @StateObject private var mic = SpeechListener()

    private let locale = "en-US"
    private var hasKey: Bool { Claude.apiKey != nil }
    private var asking: Bool { mode == .questions && review == nil }

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Button("Закрыть") { mic.cancel(); close() }.font(Gel.manrope(15))
                        Spacer()
                        Text("Говорение").font(Gel.hand(20)).foregroundStyle(Gel.blue)
                        Spacer()
                        Button { restart() } label: { Image(systemName: "arrow.clockwise") }
                            .font(Gel.manrope(15)).disabled(busy || mic.listening)
                    }
                    if words.isEmpty {
                        Text("Нужно хотя бы 3\u{00A0}новых слова в\u{00A0}ваших материалах. Добавьте урок во\u{00A0}вкладке «Материалы».")
                            .font(Gel.manrope(16, heavy: false))
                    } else if let review {
                        result(review)
                    } else {
                        modeSwitch
                        wordList
                        task
                        recorder
                    }
                    if let error { Text(error).font(Gel.manrope(14, heavy: false)).foregroundStyle(Gel.red) }
                }
                .padding(20).padding(.top, 14)
            }
            .scrollIndicators(.hidden)
            Awning().frame(height: 12).ignoresSafeArea(edges: .top)
        }
        .foregroundStyle(Gel.navy)
        .background { Gel.cream.ignoresSafeArea() }
        .onAppear { if words.isEmpty { restart() } }
        .onDisappear { mic.cancel() }
    }

    private var modeSwitch: some View {
        HStack(spacing: 8) {
            Button("Рассказ") { switchMode(.story) }
                .buttonStyle(GelButtonStyle(primary: mode == .story, fill: true, compact: true))
            Button("Вопросы") { switchMode(.questions) }
                .buttonStyle(GelButtonStyle(primary: mode == .questions, fill: true, compact: true))
        }
        .disabled(busy || mic.listening || step > 0)
    }

    private var wordList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Слова").font(Gel.manrope(12)).opacity(0.6).textCase(.uppercase)
            DrillFlow {
                ForEach(Array(words.enumerated()), id: \.offset) { i, w in
                    let current = mode == .questions && i == step
                    VStack(alignment: .leading, spacing: 1) {
                        Text(w.en).font(Gel.manrope(17))
                        Text(w.ru).font(Gel.manrope(12, heavy: false)).opacity(0.7)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .foregroundStyle(current ? Gel.cream : Gel.navy)
                    .background(RoundedRectangle(cornerRadius: 10).fill(current ? Gel.navy : Gel.yellow.opacity(0.6)))
                    .opacity(mode == .questions && i < step ? 0.4 : 1)
                    .onTapGesture { PhoneSpeaker.shared.say(w.en) }
                }
            }
        }
    }

    @ViewBuilder private var task: some View {
        if mode == .story {
            Text("Расскажите короткую историю вслух и\u{00A0}используйте все слова. Проверим, как вы их употребили, и\u{00A0}найдём ошибки в\u{00A0}речи.")
                .font(Gel.manrope(16, heavy: false))
        } else if step < questions.count {
            Text("Вопрос \(step + 1) из\u{00A0}\(questions.count)").font(Gel.manrope(12)).opacity(0.6).textCase(.uppercase)
            HStack(alignment: .top) {
                Text(questions[step].q).font(Gel.manrope(22))
                Spacer(minLength: 6)
                Button { PhoneSpeaker.shared.say(questions[step].q) } label: { Image(systemName: "speaker.wave.2.fill") }
                    .buttonStyle(GelButtonStyle(compact: true))
            }
            Text("Ответьте голосом и\u{00A0}используйте слово «\(questions[step].en)».").font(Gel.manrope(15, heavy: false)).opacity(0.75)
        } else if busy {
            Text("Готовлю вопросы…").font(Gel.manrope(16, heavy: false))
        }
    }

    private var recorder: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Button { toggle() } label: {
                    Label(mic.listening ? "Готово" : "Говорить", systemImage: mic.listening ? "stop.circle.fill" : "mic.fill")
                }
                .buttonStyle(GelButtonStyle(primary: true, big: true))
                .disabled(busy || (mode == .questions && step >= questions.count))
                if busy { ProgressView().tint(Gel.navy) }
            }
            if mic.listening {
                Text(mic.partial.isEmpty ? "Слушаю…" : mic.partial).font(Gel.manrope(16, heavy: false)).opacity(0.7)
            } else if !transcript.isEmpty && mode == .story {
                Text("Услышано: «\(transcript)»").font(Gel.manrope(14, heavy: false)).opacity(0.7)
            }
            if !hasKey {
                Text("Без ключа Claude проверим только, прозвучали ли слова. Ключ — в\u{00A0}настройках.")
                    .font(Gel.manrope(13, heavy: false)).opacity(0.6)
            }
        }
    }

    @ViewBuilder private func result(_ r: StoryReview) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(r.score)/10").font(Gel.manrope(40)).foregroundStyle(r.score >= 7 ? Gel.green : r.score >= 4 ? Gel.navy : Gel.red)
            Text(mode == .story ? "Рассказ" : "Ответы").font(Gel.hand(22)).foregroundStyle(Gel.blue)
        }
        if !r.summary.isEmpty { Text(r.summary).font(Gel.manrope(16, heavy: false)) }
        section("Слова")
        ForEach(Array(r.words.enumerated()), id: \.offset) { _, w in
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Image(systemName: w.used && w.ok ? "checkmark.circle.fill" : w.used ? "exclamationmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(w.used && w.ok ? Gel.green : w.used ? Gel.yellow : Gel.red)
                    Text(w.en).font(Gel.manrope(17))
                }
                if !w.said.isEmpty { Text("«\(w.said)»").font(Gel.manrope(14, heavy: false)).opacity(0.7) }
                if !w.note.isEmpty { Text(w.note).font(Gel.manrope(14, heavy: false)) }
                if !w.better.isEmpty { Text(w.better).font(Gel.manrope(15)).foregroundStyle(Gel.green) }
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).stroke(Gel.navy.opacity(0.3), lineWidth: 1.5))
        }
        if !r.mistakes.isEmpty {
            section("Ошибки в речи")
            ForEach(Array(r.mistakes.enumerated()), id: \.offset) { _, m in
                VStack(alignment: .leading, spacing: 4) {
                    Text(m.said).font(Gel.manrope(15, heavy: false)).strikethrough().foregroundStyle(Gel.red)
                    Text(m.better).font(Gel.manrope(15)).foregroundStyle(Gel.green)
                    if !m.note.isEmpty { Text(m.note).font(Gel.manrope(13, heavy: false)).opacity(0.75) }
                }
            }
            Text("Исправленные фразы добавлены в\u{00A0}«Фокус от\u{00A0}тренера».").font(Gel.manrope(13, heavy: false)).opacity(0.6)
        }
        if !r.story.isEmpty {
            section("Как сказать лучше")
            Text(r.story).font(Gel.manrope(16, heavy: false))
            Button { PhoneSpeaker.shared.say(r.story) } label: { Label("Послушать", systemImage: "speaker.wave.2.fill") }
                .buttonStyle(GelButtonStyle())
        }
        Button { restart() } label: { Label("Новые слова", systemImage: "arrow.clockwise") }
            .buttonStyle(GelButtonStyle(primary: true, big: true))
    }

    private func section(_ t: String) -> some View {
        Text(t).font(Gel.manrope(12)).opacity(0.6).textCase(.uppercase).padding(.top, 6)
    }

    private func restart() {
        mic.cancel()
        review = nil; transcript = ""; answers = []; step = 0; error = nil; questions = []
        words = StoryTask.pickWords(store: state.store)
        if mode == .questions { loadQuestions() }
    }

    private func switchMode(_ m: Mode) {
        mode = m
        if m == .questions && questions.isEmpty { loadQuestions() }
    }

    private func loadQuestions() {
        let w = words
        guard !w.isEmpty else { return }
        guard hasKey else { questions = StoryTask.localQuestions(w); return }
        busy = true
        Task {
            let raw = try? await Claude.ask(StoryTask.questionsPrompt(words: w), timeout: 40)
            questions = raw.map { StoryTask.parseQuestions($0, words: w) } ?? StoryTask.localQuestions(w)
            busy = false
        }
    }

    private func toggle() {
        if mic.listening {
            busy = true
            Task {
                let heard = await mic.stop().map(\.text).joined(separator: " ")
                busy = false
                guard !heard.isEmpty else { error = "Не расслышал — попробуйте ещё раз ближе к микрофону."; return }
                error = nil
                if mode == .story {
                    transcript = heard
                    await check()
                } else {
                    answers.append(heard)
                    step += 1
                    if step >= questions.count { await check() }
                }
            }
            return
        }
        error = nil
        Task {
            guard await SpeechListener.requestAccess() else { error = "Нет доступа к микрофону или распознаванию — разрешите в Настройках."; return }
            guard SpeechListener.available(locale: locale) else {
                error = "Офлайн-распознавание английского не скачано: Настройки → Основные → Клавиатура → Диктовка."; return
            }
            if !mic.start(locale: locale) { error = "Не удалось включить микрофон." }
        }
    }

    // Разбор Claude, при сбое — локальная проверка слов
    private func check() async {
        busy = true
        let w = words
        let text = mode == .story ? transcript : answers.joined(separator: " ")
        let prompt = mode == .story ? StoryTask.prompt(words: w, transcript: transcript)
            : StoryTask.answersPrompt(words: w, answers: Array(zip(questions, answers)).map { (question: $0.0, transcript: $0.1) })
        var r: StoryReview?
        if hasKey, let raw = try? await Claude.ask(prompt, timeout: 90) { r = StoryTask.parse(raw) }
        if r == nil && hasKey { error = "Claude не ответил — показана проверка только по словам." }
        let final = r ?? StoryTask.local(words: w, transcript: text)
        StoryTask.apply(final, words: w, store: state.store)
        state.save()
        review = final
        busy = false
    }
}
