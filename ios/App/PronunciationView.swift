import AVFoundation
import SwiftUI
import EnglishBarCore

// Тренировка произношения: фраза → худшие звуки отдельными словами → снова фраза, пока не чисто.
// Логика цикла, профиль и подсказки — в ядре (`SoundProfile.swift`), здесь экран и запись
struct PronunciationView: View {
    @EnvironmentObject var state: AppState
    let close: () -> Void

    enum Phase { case start, training, summary }
    static let session = 6
    private let locale = "en-US"

    @StateObject private var mic = SpeechListener()
    @State private var phase: Phase = .start
    @State private var model: SoundModel?
    @State private var failed = false
    @State private var items: [Item] = []
    @State private var index = 0
    @State private var loop = SoundLoop()
    // Последний разбор фразы (слова по цвету) и последний результат слова
    @State private var report: SoundReport?
    @State private var wordNote: String?
    @State private var mine: URL?
    @State private var busy = false
    @State private var error: String?
    // Итог: первая и лучшая оценка по каждой фразе
    @State private var first: [String: Int] = [:]
    @State private var best: [String: Int] = [:]

    private var profile: AccentProfile { AccentProfile(attempts: state.store.speech) }
    private var item: Item? { index < items.count ? items[index] : nil }

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Button("Закрыть", action: finish).font(Gel.manrope(15))
                        Spacer()
                        Text("Произношение").font(Gel.hand(20)).foregroundStyle(Gel.blue)
                        Spacer()
                        Text(phase == .training ? "\(index + 1)/\(items.count)" : " ").font(Gel.manrope(15)).monospacedDigit()
                    }
                    switch phase {
                    case .start: start
                    case .training: training
                    case .summary: summary
                    }
                }
                .padding(20)
                .padding(.top, 14)
            }
            .scrollIndicators(.hidden)
            Awning().frame(height: 12).ignoresSafeArea(edges: .top)
        }
        .foregroundStyle(Gel.navy)
        .background { Gel.cream.ignoresSafeArea() }
        .task {
            model = await PhoneSounds.shared.model()
            failed = model == nil
        }
        .onDisappear { mic.cancel(); PhoneSpeaker.shared.cancel(); PhoneSounds.shared.unload() }
    }

    // MARK: начало — профиль акцента

    @ViewBuilder private var start: some View {
        let rows = profile.rows
        Text("Говорите вслух — покажу, какой звук не\u{00A0}так, и\u{00A0}повторим до\u{00A0}чистого.")
            .font(Gel.manrope(22)).fixedSize(horizontal: false, vertical: true)
        if rows.isEmpty {
            Text("После первых фраз здесь появится ваш акцент: какие звуки сбиваются и\u{00A0}становится\u{00A0}ли лучше.")
                .font(Gel.manrope(15, heavy: false)).fixedSize(horizontal: false, vertical: true)
        } else {
            Text("Ваши звуки за\u{00A0}2\u{00A0}недели").font(Gel.manrope(18))
            ForEach(rows.prefix(6)) { soundRow($0) }
        }
        if failed {
            Text("Не\u{00A0}удалось загрузить модель произношения.").font(Gel.manrope(14, heavy: false)).foregroundStyle(Gel.red)
        }
        Button(action: begin) {
            if model == nil && !failed { Label("Готовлю модель…", systemImage: "hourglass") } else { Label("Начать", systemImage: "mic.fill") }
        }
        .buttonStyle(GelButtonStyle(primary: true, big: true))
        .disabled(model == nil)
        if let error { Text(error).font(Gel.manrope(14, heavy: false)).foregroundStyle(Gel.red) }
    }

    private func soundRow(_ r: AccentProfile.Row) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(SoundGuide.tips[r.sound]?.title ?? r.sound).font(Gel.manrope(15))
                Spacer(minLength: 8)
                if let b = r.before, b != r.clean {
                    Text(r.clean > b ? "+\(r.clean - b)" : "−\(b - r.clean)").font(Gel.manrope(13)).foregroundStyle(r.clean > b ? Gel.green : Gel.red)
                }
                Text("\(r.clean)%").font(Gel.manrope(15)).monospacedDigit()
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Gel.navy.opacity(0.12))
                    Capsule().fill(r.clean >= 90 ? Gel.green : r.clean >= 60 ? Gel.yellow : Gel.red)
                        .frame(width: max(8, g.size.width * CGFloat(r.clean) / 100))
                }
            }
            .frame(height: 8)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: тренировка

    @ViewBuilder private var training: some View {
        if let item {
            ProgressView(value: Double(index), total: Double(max(items.count, 1))).tint(Gel.navy)
            switch loop.step {
            case .phrase, .done: phraseCard(item)
            case .word(let slip): wordCard(slip)
            }
            if let error { Text(error).font(Gel.manrope(14, heavy: false)).foregroundStyle(Gel.red).fixedSize(horizontal: false, vertical: true) }
            controls(item)
        }
    }

    // Слова по цвету: зелёное — чисто, жёлтое — один звук, красное — несколько или не разобрать
    private func chips(_ r: SoundReport, size: CGFloat) -> some View {
        DrillFlow {
            ForEach(Array(r.words.enumerated()), id: \.offset) { _, w in
                Text(w.word).font(Gel.manrope(size))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .foregroundStyle(w.grade == .unsure ? Gel.navy : Gel.cream)
                    .background(RoundedRectangle(cornerRadius: 8).fill(w.grade == .good ? Gel.green : w.grade == .unsure ? Gel.yellow : Gel.red))
            }
        }
    }

    @ViewBuilder private func phraseCard(_ item: Item) -> some View {
        Text(loop.round == 1 ? "Скажите фразу" : "Ещё раз целиком").font(Gel.manrope(12)).opacity(0.6).textCase(.uppercase)
        if let r = report {
            chips(r, size: 22)
        } else {
            Text(item.en).font(Gel.manrope(26)).fixedSize(horizontal: false, vertical: true)
        }
        Text(item.ru).font(Gel.manrope(15, heavy: false)).foregroundStyle(Gel.blue).fixedSize(horizontal: false, vertical: true)
        if let r = report {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(r.score)").font(Gel.manrope(40)).foregroundStyle(r.score >= 90 ? Gel.green : r.score >= 60 ? Gel.navy : Gel.red)
                    .contentTransition(.numericText())
                Text(verdict(r)).font(Gel.hand(22)).foregroundStyle(Gel.blue)
            }
            ForEach(Array(r.slips.prefix(3).enumerated()), id: \.offset) { _, s in
                Text(SoundGuide.explain(s)).font(Gel.manrope(15, heavy: false)).fixedSize(horizontal: false, vertical: true)
            }
            if !r.missing.isEmpty {
                Text("Не\u{00A0}разобрать: \(r.missing.joined(separator: ", "))").font(Gel.manrope(15, heavy: false)).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private func wordCard(_ slip: SoundSlip) -> some View {
        // Разбор всей фразы остаётся на виду, пока работаем над словом
        if let r = report {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(r.score)").font(Gel.manrope(28))
                Text("вся фраза").font(Gel.hand(20)).foregroundStyle(Gel.blue)
            }
            chips(r, size: 15)
            Divider()
        }
        Text("Отдельно слово").font(Gel.manrope(12)).opacity(0.6).textCase(.uppercase)
        Text(slip.word).font(Gel.manrope(44)).minimumScaleFactor(0.6).lineLimit(1)
        GelCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(SoundGuide.explain(slip)).font(Gel.manrope(16)).fixedSize(horizontal: false, vertical: true)
                if let tip = SoundGuide.tips[slip.sound] {
                    Text(tip.how).font(Gel.manrope(15, heavy: false)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        if let wordNote { Text(wordNote).font(Gel.hand(22)).foregroundStyle(Gel.blue).fixedSize(horizontal: false, vertical: true) }
    }

    @ViewBuilder private func controls(_ item: Item) -> some View {
        let done: Bool = { if case .done = loop.step { return true } else { return false } }()
        let word: String? = { if case .word(let s) = loop.step { return s.word } else { return nil } }()
        if done {
            Button(action: next) { Label(index + 1 < items.count ? "Следующая фраза" : "Итог", systemImage: "arrow.right") }
                .buttonStyle(GelButtonStyle(primary: true, big: true))
        } else {
            Button { toggle(item, word: word) } label: {
                Label(mic.listening ? "Стоп" : busy ? "Слушаю звуки…" : "Говорить", systemImage: mic.listening ? "stop.circle.fill" : "mic.fill")
            }
            .buttonStyle(GelButtonStyle(primary: true, big: true))
            .disabled(busy)
        }
        HStack(spacing: 10) {
            Button { playModel(word ?? item.en, phrase: item.en) } label: { Label("Эталон", systemImage: "speaker.wave.2.fill") }
                .buttonStyle(GelButtonStyle(fill: true))
            Button { if let mine { PhoneSpeaker.shared.playFile(mine) } } label: { Label("Я", systemImage: "person.wave.2.fill") }
                .buttonStyle(GelButtonStyle(fill: true))
                .disabled(mine == nil)
                .opacity(mine == nil ? 0.4 : 1)
        }
        .disabled(mic.listening || busy)
        if !done {
            Button(word == nil ? "Пропустить фразу" : "Дальше без\u{00A0}этого слова") {
                if word == nil { next() } else { wordNote = nil; mine = nil; loop.skipWord() }
            }
            .buttonStyle(GelButtonStyle())
            .disabled(mic.listening || busy)
        }
    }

    // MARK: итог

    @ViewBuilder private var summary: some View {
        let ids = items.map(\.id).filter { first[$0] != nil }
        let a = ids.isEmpty ? 0 : ids.compactMap { first[$0] }.reduce(0, +) / ids.count
        let b = ids.isEmpty ? 0 : ids.compactMap { best[$0] }.reduce(0, +) / ids.count
        if ids.isEmpty {
            Text("Ни\u{00A0}одной фразы не\u{00A0}сказано").font(Gel.manrope(24))
        } else {
            Text("\(a) → \(b)").font(Gel.manrope(44)).monospacedDigit()
            Text(b > a ? "С\u{00A0}первой попытки и\u{00A0}после работы над звуками" : "Ровно с\u{00A0}первой попытки").font(Gel.hand(22)).foregroundStyle(Gel.blue)
            ForEach(profile.rows.prefix(4)) { soundRow($0) }
        }
        Button(action: begin) { Label("Ещё круг", systemImage: "arrow.clockwise") }.buttonStyle(GelButtonStyle(primary: true, big: true))
        Button("Готово", action: finish).buttonStyle(GelButtonStyle())
    }

    // MARK: действия

    private func begin() {
        guard let lexicon = model?.lexicon else { return }
        items = profile.pick(Self.session, store: state.store, lexicon: lexicon)
        guard !items.isEmpty else { error = "Добавьте фразы в\u{00A0}«Материалы» — тренировка идёт по\u{00A0}ним."; return }
        index = 0; first = [:]; best = [:]
        reset()
        phase = .training
        if let i = item { PhoneSpeaker.shared.say(i.en) }
    }

    private func reset() { loop = SoundLoop(); report = nil; wordNote = nil; mine = nil; error = nil }

    private func next() {
        index += 1
        reset()
        if let i = item { PhoneSpeaker.shared.say(i.en) } else { phase = .summary }
    }

    private func finish() { mic.cancel(); PhoneSpeaker.shared.cancel(); close() }

    // Слово отдельно может быть ещё не озвучено — тогда медленно вся фраза
    private func playModel(_ text: String, phrase: String) {
        PhoneSpeaker.shared.say(text) { ok in
            if !ok, text != phrase { PhoneSpeaker.shared.say(phrase, slow: true) }
        }
    }

    private func toggle(_ item: Item, word: String?) {
        if mic.listening { stop(item, word: word); return }
        error = nil
        PhoneSpeaker.shared.cancel()
        Task {
            guard await SpeechListener.requestAccess() else {
                error = "Нет доступа к\u{00A0}микрофону или распознаванию — разрешите в\u{00A0}Настройках."
                return
            }
            guard SpeechListener.available(locale: locale) else {
                error = "Не\u{00A0}скачано распознавание английского: Настройки → Основные → Клавиатура → Диктовка."
                return
            }
            if !mic.start(locale: locale) { error = "Не\u{00A0}удалось включить микрофон." }
        }
    }

    private func stop(_ item: Item, word: String?) {
        busy = true
        Task {
            let heard = await mic.stop().map(\.text).joined(separator: " ")
            let url = mic.recording
            let text = word ?? item.en
            var r: SoundReport?
            if let url { r = await PhoneSounds.shared.check(text, url) }
            busy = false
            mine = url
            guard let r, !r.offPhrase else {
                error = "Не\u{00A0}похоже на\u{00A0}«\(text)». Скажите ещё раз, ближе к\u{00A0}микрофону."
                return
            }
            // Слова отдельно тоже идут в профиль звуков, но не в оценку фразы
            state.store.speech.append(SpeechAttempt(t: Date(), id: word == nil ? item.id : "word:\(text)", lang: "en", score: r.score, heard: heard,
                                                    weak: r.words.filter { $0.grade != .good }.map(\.word), tested: r.tested, slips: r.slips))
            withAnimation(.easeOut(duration: 0.25)) {
                if word == nil {
                    if first[item.id] == nil {
                        first[item.id] = r.score
                        let ok = r.score >= Pronunciation.passScore
                        state.tutor.record(itemId: item.id, correct: ok, skill: "echo")
                        Stats.bump(correct: ok)
                    }
                    best[item.id] = max(best[item.id] ?? 0, r.score)
                    report = r
                    wordNote = nil
                    loop.phrase(r)
                } else if case .word(let slip) = loop.step {
                    let clean = !r.slips.contains { $0.sound == slip.sound } && r.missing.isEmpty
                    wordNote = clean ? nil : "Пока не\u{00A0}тот звук, ещё раз"
                    loop.word(r)
                    // Слово сменилось или вернулись к фразе — прошлая запись больше не к месту
                    if loop.step != .word(slip) { wordNote = nil; if loop.step == .phrase { report = nil } }
                }
            }
            state.save()
        }
    }

    private func verdict(_ r: SoundReport) -> String {
        if case .done(let clean) = loop.step { return clean ? "Чисто!" : "Уже лучше, вернёмся позже" }
        return r.score >= 90 ? "Почти чисто" : "Поработаем над звуками"
    }
}
