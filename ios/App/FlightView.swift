import SwiftUI
import AVKit
import EnglishBarCore

// Режим «Полёт»: подготовка дома (пока есть сеть) → круги по 10 вопросов без интернета → итог.
// Логика кругов и проверки готовности — в ядре (`Flight.swift`), здесь только экраны.
struct FlightView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var sync: SyncClient
    let close: () -> Void

    enum Phase { case prep, flying, summary }
    @State private var phase: Phase = .prep
    @State private var session = FlightSession()
    @State private var round: [Question] = []
    @State private var readiness: FlightReadiness?
    @State private var watching: URL?

    private let locale = "en-US"
    private var hasMac: Bool { sync.code.count == 6 }
    // Звук без сети: файл с мака или, если мака нет, системный голос
    private func hasAudio(_ text: String) -> Bool { !hasMac || PhoneVoice.file(text) != nil }

    var body: some View {
        Group {
            if phase == .flying, !round.isEmpty {
                PhoneQuizView(questions: round, title: "Полёт · круг \(session.round)", close: land, nextRound: nextRound)
                    .id(session.round)
            } else {
                ZStack(alignment: .top) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            HStack {
                                Button("Закрыть", action: close).font(Gel.manrope(15))
                                Spacer()
                                Text("Полёт").font(Gel.hand(20)).foregroundStyle(Gel.blue)
                                Spacer()
                                Image(systemName: "airplane").font(Gel.manrope(15))
                            }
                            if phase == .summary { summary } else { prep }
                        }
                        .padding(20)
                        .padding(.top, 14)
                    }
                    .scrollIndicators(.hidden)
                    Awning().frame(height: 12).ignoresSafeArea(edges: .top)
                }
                .foregroundStyle(Gel.navy)
                .background { Gel.cream.ignoresSafeArea() }
            }
        }
        .sheet(item: $watching) { url in
            VideoPlayer(player: AVPlayer(url: url)).ignoresSafeArea()
        }
        .onAppear(perform: check)
        .onChange(of: sync.voiceProgress) { _, _ in check() }
        .onChange(of: sync.busy) { _, _ in check() }
        .onChange(of: sync.setProgress) { _, _ in check() }
    }

    // Подготовка: что будет работать без интернета
    @ViewBuilder private var prep: some View {
        Text("Подготовка к\u{00A0}полёту").font(Gel.manrope(26))
        Text("Сделайте это дома, пока есть интернет. В\u{00A0}самолёте всё работает без сети.")
            .font(Gel.manrope(15, heavy: false)).fixedSize(horizontal: false, vertical: true)
        if let r = readiness {
            GelCard {
                VStack(alignment: .leading, spacing: 10) {
                    row(r.canFly, "Материалы: \(r.items)", r.canFly ? nil : "Нужно хотя бы \(FlightReadiness.minItems) слова в\u{00A0}ваших наборах.")
                    if hasMac {
                        row(r.audioComplete, "Озвучка: \(r.audioReady) из \(r.audioTotal)",
                            r.audioComplete ? nil : "Без неё не будет заданий на\u{00A0}слух. Скачайте с\u{00A0}мака ниже.")
                    } else {
                        row(true, "Озвучка: голос телефона", nil)
                    }
                    row(r.speechReady, "Распознавание речи",
                        r.speechReady ? nil : "Не скачано — не будет заданий голосом. Настройки → Основные → Клавиатура → Диктовка.")
                    row(true, "Правила из домашки: \(r.drills)", nil)
                }
            }
        }
        if hasMac {
            Button(sync.busy ? "Синхронизирую…" : "Скачать озвучку с\u{00A0}мака") { sync.sync(voiceFirst: flightTexts) { state.reload(); check() } }
                .buttonStyle(GelButtonStyle(fill: true))
                .disabled(sync.busy)
            Text(sync.voiceProgress ?? sync.status).font(Gel.manrope(13, heavy: false)).opacity(0.7)
        }
        if hasMac, !sets.isEmpty {
            Text("По наборам").font(Gel.manrope(12)).opacity(0.6).textCase(.uppercase)
            ForEach(sets, id: \.key) { set in setRow(set.key, set.title) }
        }
                Text("В полёте: круги по\u{00A0}\(FlightSession.roundSize) вопросов, слово не\u{00A0}повторится, пока не\u{00A0}пройдёте все. Задания с\u{00A0}Claude здесь не\u{00A0}даются.")
            .font(Gel.manrope(13, heavy: false)).opacity(0.7).fixedSize(horizontal: false, vertical: true)
        Button { start() } label: { Label("Начать полёт", systemImage: "airplane.departure") }
            .buttonStyle(GelButtonStyle(primary: true, big: true))
            .disabled(!(readiness?.canFly ?? false))
    }

    // Свои наборы из базы полёта
    private var sets: [(key: String, title: String)] {
        let keys = Set(FlightSession.pool(state.store).map(\.topic))
        return state.store.profile.customSets.filter { keys.contains($0.key) }
            .map { (key: $0.key, title: $0.value) }.sorted { $0.title < $1.title }
    }

    // Набор: сколько озвучено, есть ли ролик; скачать отдельно или посмотреть ролик
    private func setRow(_ key: String, _ title: String) -> some View {
        let items = state.store.items.filter { $0.topic == key }
        let texts = Set(items.flatMap { [$0.en, $0.example] }.filter { !$0.isEmpty })
        let ready = texts.filter { PhoneVoice.file($0) != nil }.count
        let video = state.store.videoID(forSet: key)
        let local = video.flatMap(PhoneVideo.file)
        let done = ready == texts.count && (video == nil || local != nil)
        return GelCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(Gel.manrope(16)).fixedSize(horizontal: false, vertical: true)
                Text("Озвучка: \(ready) из\u{00A0}\(texts.count)" + (video == nil ? "" : local != nil ? " · ролик скачан" : " · ролик не\u{00A0}скачан"))
                    .font(Gel.manrope(13, heavy: false)).opacity(0.7)
                if let p = sync.setProgress[key] {
                    Text(p).font(Gel.manrope(13, heavy: false))
                } else if let st = sync.setStatus[key] {
                    Text(st).font(Gel.manrope(13, heavy: false)).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    if !done {
                        Button("Скачать") { sync.downloadSet(key, store: state.store) }
                            .buttonStyle(GelButtonStyle(fill: true))
                            .disabled(sync.setProgress[key] != nil)
                    }
                    if let local {
                        Button { watching = local } label: { Label("Смотреть", systemImage: "play.fill") }
                            .buttonStyle(GelButtonStyle(fill: true))
                    }
                }
            }
        }
    }

    private func row(_ ok: Bool, _ title: String, _ note: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(Gel.manrope(16)).foregroundStyle(ok ? Gel.green : Gel.red)
            if let note { Text(note).font(Gel.manrope(13, heavy: false)).fixedSize(horizontal: false, vertical: true) }
        }
    }

    // Итог полёта: сколько прошёл, что вспомнил сам, что повторить
    @ViewBuilder private var summary: some View {
        let s = FlightSummary.from(store: state.store, since: session.started)
        Text("Итог полёта").font(Gel.manrope(26))
        GelCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("Кругов: \(session.round) · слов и\u{00A0}фраз: \(s.items)").font(Gel.manrope(17))
                Text("Верно: \(s.correct) из \(s.answers)").font(Gel.manrope(17))
                Text("Вспомнил сам (ввод и\u{00A0}голос): \(s.produced)").font(Gel.manrope(17))
                if session.lap > 1 { Text("Вся база пройдена \(session.lap - 1) раз").font(Gel.manrope(15, heavy: false)) }
            }
        }
        if !s.mistakes.isEmpty {
            Text("Повторить после посадки").font(Gel.manrope(12)).opacity(0.6).textCase(.uppercase)
            let byId = Dictionary(state.store.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            ForEach(s.mistakes.prefix(20), id: \.self) { id in
                if let item = byId[id] {
                    Text("\(item.en) — \(item.ru)").font(Gel.manrope(15, heavy: false)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        Button("Готово", action: close).buttonStyle(GelButtonStyle(primary: true, big: true))
    }

    // Что озвучить для полёта в первую очередь: свои фразы, примеры и упражнения
    private var flightTexts: [String] {
        FlightSession.pool(state.store).flatMap { [$0.en, $0.example] } + state.store.drills.map(\.full)
    }

    private func check() {
        readiness = FlightReadiness.check(store: state.store, speechReady: SpeechListener.available(locale: locale),
                                          hasAudio: hasAudio)
    }

    private func start() {
        session = FlightSession()
        nextRound()
    }

    private func nextRound() {
        state.reload()
        round = session.nextRound(store: state.store, voice: VoicePrefs.on(locale: locale), hasAudio: hasAudio)
        phase = round.isEmpty ? .summary : .flying
    }

    private func land() {
        state.reload()
        phase = .summary
    }
}

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}
