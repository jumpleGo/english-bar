import SwiftUI
import EnglishBarCore

struct HomeView: View {
    @EnvironmentObject var state: AppState
    @StateObject private var sync = SyncClient()
    @State private var quiz: [Question]?
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                if let item = state.current { card(item) }
                HStack(spacing: 12) {
                    Button { state.know() } label: { Label("Уже знаю", systemImage: "checkmark") }
                        .buttonStyle(.bordered)
                    Button { state.next() } label: { Label("Дальше", systemImage: "arrow.right") }
                        .buttonStyle(.bordered)
                }
                Button { startQuiz() } label: {
                    Text("Пройти тест").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(red: 0.95, green: 0.42, blue: 0.62))
                Text("Активных: \(state.tutor.learned().count) · выучено: \(state.tutor.mastered().count)")
                    .font(.footnote).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(20)
            .navigationTitle("EnglishBar")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button { sync.sync { state.reload(); Notifier.shared.reschedule() } } label: {
                        Image(systemName: sync.busy ? "arrow.triangle.2.circlepath" : "laptopcomputer.and.iphone")
                    }
                }
            }
            .sheet(isPresented: $showSettings) { SettingsView(sync: sync).environmentObject(state) }
            .fullScreenCover(isPresented: Binding(get: { quiz != nil }, set: { if !$0 { quiz = nil } })) {
                if let q = quiz { PhoneQuizView(questions: q) { quiz = nil; state.reload() }.environmentObject(state) }
            }
            .onChange(of: state.pendingQuiz) { _, v in
                if v { state.pendingQuiz = false; startQuiz() }
            }
            .onAppear { state.reload() }
            // Ссылка из виджета «Прогресс»: englishbar://quiz
            .onOpenURL { url in if url.host == "quiz" { startQuiz() } }
        }
    }

    private func startQuiz() {
        var b = QuizBuilder(store: state.store)
        b.speakingEnabled = false
        quiz = b.quiz(scope: .learned, count: 8)
    }

    // Карточка: тап — переворот на перевод
    private func card(_ item: Item) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Shared.gradient)
            VStack(alignment: .leading, spacing: 12) {
                Text(state.flipped ? item.ru : item.en)
                    .font(.title.weight(state.flipped ? .medium : .bold))
                    .fixedSize(horizontal: false, vertical: true)
                    .rotation3DEffect(.degrees(state.flipped ? 180 : 0), axis: (x: 1, y: 0, z: 0))
                if !item.example.isEmpty {
                    Text(item.example).font(.callout.italic()).opacity(0.85)
                        .rotation3DEffect(.degrees(state.flipped ? 180 : 0), axis: (x: 1, y: 0, z: 0))
                }
                HStack {
                    Button { PhoneSpeaker.shared.say(item.en) } label: { Image(systemName: "speaker.wave.2.fill") }
                    Button { PhoneSpeaker.shared.say(item.en, slow: true) } label: { Image(systemName: "tortoise.fill") }
                    Spacer()
                    Text(state.store.topics[item.topic] ?? "").font(.caption).opacity(0.8)
                }
                .font(.title3)
                .rotation3DEffect(.degrees(state.flipped ? 180 : 0), axis: (x: 1, y: 0, z: 0))
            }
            .foregroundStyle(.white)
            .padding(22)
        }
        .frame(minHeight: 220)
        .rotation3DEffect(.degrees(state.flipped ? 180 : 0), axis: (x: 1, y: 0, z: 0), perspective: 0.4)
        .onTapGesture { withAnimation(.easeInOut(duration: 0.45)) { state.flipped.toggle() } }
    }
}

struct SettingsView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var sync: SyncClient
    @State private var settings = Notifier.Settings.current
    @State private var code = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Мини-тесты в уведомлениях") {
                    Stepper("В день: \(settings.perDay)", value: $settings.perDay, in: 0...12)
                    Stepper("С \(settings.fromHour):00", value: $settings.fromHour, in: 6...(settings.toHour - 1))
                    Stepper("До \(settings.toHour):00", value: $settings.toHour, in: (settings.fromHour + 1)...23)
                }
                Section {
                    TextField("Код из меню EnglishBar на маке", text: $code)
                        .keyboardType(.numberPad)
                    Button(sync.busy ? "Синхронизирую…" : "Синхронизировать") {
                        sync.code = code
                        sync.sync { state.reload(); Notifier.shared.reschedule() }
                    }
                    .disabled(sync.busy)
                    Text(sync.status).font(.footnote).foregroundStyle(.secondary)
                } header: { Text("Синхронизация с маком") } footer: {
                    Text("Мак и iPhone в одной Wi‑Fi сети, EnglishBar на маке запущен. Переносятся наборы слов, фразы из видео и прогресс.")
                }
            }
            .navigationTitle("Настройки")
            .toolbar { Button("Готово") { settings.save(); Notifier.shared.reschedule(); dismiss() } }
            .onAppear { code = sync.code }
        }
    }
}
