import AVFoundation
import SwiftUI
import EnglishBarCore

// Голосовое упражнение: запись, распознавание на телефоне, слова по цвету и оценка
// Общий для EnglishBar и Полиглота
struct VoiceDrill: View {
    let expected: String
    let locale: String
    let say: (String) -> Void
    // Ответ уже зафиксирован снаружи («Не знаю») — запись надо прервать
    var locked = false
    // Эталонный звук можно показать сразу; в «Скажите вслух» он открывается после ответа
    var revealAudio = true
    // Каждая попытка: оценка, слова, что услышано. Первая решает, засчитан ли ответ
    let onAttempt: (Int, [SpokenWord], String, SoundReport?) -> Void
    // Разбор по звукам (EnglishBar); в Полиглоте модели нет — остаётся распознавание
    var analyze: ((URL) async -> SoundReport?)? = nil

    @StateObject private var mic = SpeechListener()
    @State private var result: (score: Int, words: [SpokenWord])?
    @State private var heard = ""
    @State private var slips: [String] = []
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Button { toggle() } label: {
                    Label(mic.listening ? "Стоп" : (result == nil ? "Говорить" : "Ещё раз"),
                          systemImage: mic.listening ? "stop.circle.fill" : "mic.fill")
                }
                .buttonStyle(GelButtonStyle(primary: true, big: true))
                .disabled(busy)
                if revealAudio {
                    Button { say(expected) } label: { Image(systemName: "speaker.wave.2.fill") }
                        .buttonStyle(GelButtonStyle())
                }
                if busy { ProgressView().tint(Gel.navy) }
            }
            if mic.listening {
                Text(mic.partial.isEmpty ? "Слушаю…" : mic.partial).font(Gel.manrope(16, heavy: false)).opacity(0.7)
            }
            if let error { Text(error).font(Gel.manrope(14, heavy: false)).foregroundStyle(Gel.red) }
            if let r = result {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(r.score)").font(Gel.manrope(40)).foregroundStyle(color(r.score))
                    Text(verdict(r.score)).font(Gel.hand(22)).foregroundStyle(Gel.blue)
                }
                // Эталон: зелёный — понятно, жёлтый — неуверенно, красный — не распознано
                DrillFlow {
                    ForEach(Array(r.words.enumerated()), id: \.offset) { _, w in
                        Text(w.word).font(Gel.manrope(19))
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .foregroundStyle(w.grade == .unsure ? Gel.navy : Gel.cream)
                            .background(RoundedRectangle(cornerRadius: 8).fill(gradeColor(w.grade)))
                    }
                }
                ForEach(slips, id: \.self) { s in
                    Text(s).font(Gel.manrope(15, heavy: false)).foregroundStyle(Gel.red).fixedSize(horizontal: false, vertical: true)
                }
                if !heard.isEmpty {
                    Text("Услышано: «\(heard)»").font(Gel.manrope(14, heavy: false)).opacity(0.7)
                }
            }
        }
        .onDisappear { mic.cancel() }
        .onChange(of: locked) { _, l in if l && mic.listening && !busy { mic.cancel() } }
    }

    private func toggle() {
        if mic.listening {
            busy = true
            Task {
                let words = await mic.stop()
                var sound: SoundReport?
                if !words.isEmpty, let analyze, let url = mic.recording { sound = await analyze(url) }
                if sound?.offPhrase == true { sound = nil }
                busy = false
                heard = words.map(\.text).joined(separator: " ")
                let lang = String(locale.prefix(2))
                var r = Pronunciation.score(expected: expected, heard: words, lang: lang)
                // Звуки точнее распознавания: оно угадывает слово и с сильным акцентом
                if let s = sound { r = (s.score, s.words.map { SpokenWord(word: $0.word, heard: $0.word, grade: $0.grade) }) }
                // Тишина или сбой распознавания — не попытка, ответ не засчитываем
                guard !words.isEmpty else { error = "Не расслышал — попробуйте ещё раз ближе к микрофону."; return }
                result = r
                slips = (sound?.slips ?? []).prefix(3).map(SoundGuide.explain)
                onAttempt(r.score, r.words, heard, sound)
            }
            return
        }
        error = nil
        Task {
            guard await SpeechListener.requestAccess() else {
                error = "Нет доступа к микрофону или распознаванию — разрешите в Настройках."
                return
            }
            guard SpeechListener.available(locale: locale) else {
                error = "Офлайн-распознавание этого языка не скачано: Настройки → Основные → Клавиатура → Диктовка."
                return
            }
            if !mic.start(locale: locale) { error = "Не удалось включить микрофон." }
        }
    }

    private func verdict(_ s: Int) -> String {
        s >= 90 ? "Отлично звучит" : s >= Pronunciation.passScore ? "Понятно" : s >= 40 ? "Частично понятно" : "Не поняли — ещё раз"
    }

    private func color(_ s: Int) -> Color { s >= Pronunciation.passScore ? Gel.green : s >= 40 ? Gel.navy : Gel.red }

    private func gradeColor(_ g: Grade) -> Color {
        switch g {
        case .good: Gel.green
        case .unsure: Gel.yellow
        case .bad: Gel.red
        }
    }
}

// Ввод перевода с клавиатуры и подсветка слов
struct TypingDrill: View {
    let expected: String
    let onDone: (TypedResult, String) -> Void
    @State private var text = ""
    @State private var result: TypedResult?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Напишите по-английски", text: $text, axis: .vertical)
                .font(Gel.manrope(18, heavy: false))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.asciiCapable)
                .focused($focused)
                .disabled(result != nil)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12).stroke(Gel.navy, lineWidth: 2))
                .onSubmit(check)
            if result == nil {
                Button("Проверить", action: check).buttonStyle(GelButtonStyle(primary: true))
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let r = result {
                DrillFlow {
                    ForEach(Array(r.words.enumerated()), id: \.offset) { _, w in
                        Text(w.word).font(Gel.manrope(18))
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .foregroundStyle(Gel.cream)
                            .background(RoundedRectangle(cornerRadius: 8).fill(w.ok ? Gel.green : Gel.red))
                    }
                }
                if r.typo { Text("Засчитано, но есть опечатка").font(Gel.manrope(14, heavy: false)).foregroundStyle(Gel.blue) }
                else if r.articleSlip { Text("Засчитано, но артикль").font(Gel.manrope(14, heavy: false)).foregroundStyle(Gel.blue) }
            }
        }
        .onAppear { focused = true }
    }

    private func check() {
        guard result == nil, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let r = AnswerCheck.typed(text, expected: expected)
        result = r
        focused = false
        onDone(r, text)
    }
}

// Включены ли голосовые вопросы: тумблер, язык скачан, микрофон не запрещён
enum VoicePrefs {
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "voiceDrills") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "voiceDrills") }
    }

    static func on(locale: String) -> Bool {
        enabled && SpeechListener.available(locale: locale)
            && AVAudioApplication.shared.recordPermission != .denied
    }
}

// Перенос слов по строкам — свой, чтобы файл работал и в Полиглоте
struct DrillFlow: Layout {
    var spacing: CGFloat = 6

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
