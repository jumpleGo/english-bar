import SwiftUI
import EnglishBarCore

struct HomeView: View {
    @EnvironmentObject var state: AppState
    @StateObject private var sync = SyncClient()
    @State private var quiz: [Question]?
    @State private var showSettings = false

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    if let item = state.current { card(item) }
                    HStack(spacing: 12) {
                        Button { state.know() } label: { Label("Уже знаю", systemImage: "checkmark") }
                            .buttonStyle(GelButtonStyle(primary: true))
                        Button { state.next() } label: { Label("Дальше", systemImage: "arrow.right") }
                            .buttonStyle(GelButtonStyle())
                        Spacer(minLength: 0)
                    }
                    Button { startQuiz() } label: { Label("Пройти тест", systemImage: "play.fill") }
                        .buttonStyle(GelButtonStyle(primary: true, big: true))
                    stats
                    videos
                }
                .padding(.horizontal, 20)
                .padding(.top, 34)
                .padding(.bottom, 40)
            }
            Awning().frame(height: 12).ignoresSafeArea(edges: .top)
        }
        // Бумага — фоном по размеру экрана, а не соседом в ZStack (иначе растягивает экран до размера картинки)
        .background { paper.ignoresSafeArea() }
        .foregroundStyle(Gel.navy)
        .sheet(isPresented: $showSettings) { SettingsView(sync: sync).environmentObject(state) }
        .fullScreenCover(isPresented: Binding(get: { quiz != nil }, set: { if !$0 { quiz = nil } })) {
            if let q = quiz { PhoneQuizView(questions: q) { quiz = nil; state.reload() }.environmentObject(state) }
        }
        .onChange(of: state.pendingQuiz) { _, v in
            if v { state.pendingQuiz = false; startQuiz() }
        }
        .onAppear { state.reload() }
        // Ссылки из виджетов: englishbar://quiz, englishbar://video?id=…
        .onOpenURL { url in
            if url.host == "quiz" { startQuiz() }
            if url.host == "video", let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "id" })?.value {
                Videos.open(id)
            }
        }
    }

    private var paper: some View {
        Gel.cream
            .overlay {
                if let img = UIImage(named: "bg_paper_large") { Image(uiImage: img).resizable().scaledToFill().opacity(0.9) }
            }
            .clipped()
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 0) {
                Text("учим английский").font(Gel.hand(22)).foregroundStyle(Gel.blue).rotationEffect(.degrees(-3))
                Text("EnglishBar").font(Gel.manrope(34))
            }
            Spacer()
            Button { sync.sync { state.reload(); Notifier.shared.reschedule() } } label: {
                Image(systemName: sync.busy ? "arrow.triangle.2.circlepath" : "laptopcomputer.and.iphone")
            }
            .buttonStyle(GelButtonStyle())
            Button { showSettings = true } label: { Image(systemName: "gearshape.fill") }
                .buttonStyle(GelButtonStyle())
        }
    }

    private var stats: some View {
        HStack(spacing: 10) {
            statBox("\(state.tutor.learned().count)", "активных")
            statBox("\(state.tutor.mastered().count)", "выучено")
            statBox("\(Stats.streak)", "дней подряд")
        }
    }

    private func statBox(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(Gel.manrope(24))
            Text(label).font(Gel.manrope(11, heavy: false)).opacity(0.75)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Gel.cream))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Gel.navy, lineWidth: 2))
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Gel.navy).offset(y: 4))
    }

    @ViewBuilder private var videos: some View {
        let list = Array(Videos.queue(state.store).prefix(10))
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Видео").font(Gel.manrope(22))
                Text("откроется в YouTube").font(Gel.hand(18)).foregroundStyle(Gel.blue)
            }
            if list.isEmpty {
                Text("Добавьте каналы в EnglishBar на маке и нажмите синхронизацию вверху.")
                    .font(Gel.manrope(14, heavy: false)).opacity(0.8)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(list, id: \.id) { v in
                            Button { Videos.open(v.id) } label: { videoCard(v) }.buttonStyle(.plain)
                        }
                    }
                    .padding(.bottom, 6)
                }
            }
        }
    }

    private func videoCard(_ v: YouTube.Video) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            AsyncImage(url: Videos.thumb(v.id, hq: true)) { img in img.resizable().scaledToFill() } placeholder: { Gel.navy.opacity(0.1) }
                .frame(width: 220, height: 124)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(alignment: .center) {
                    Image(systemName: "play.fill").font(.system(size: 18, weight: .bold)).foregroundStyle(Gel.navy)
                        .padding(12).background(Circle().fill(Gel.yellow)).overlay(Circle().stroke(Gel.navy, lineWidth: 2))
                }
            Text(v.title).font(Gel.manrope(13)).lineLimit(2).frame(width: 220, alignment: .leading)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Gel.cream))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Gel.navy, lineWidth: 2))
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Gel.navy).offset(y: 4))
    }

    private func startQuiz() {
        var b = QuizBuilder(store: state.store)
        b.speakingEnabled = false
        quiz = b.quiz(scope: .learned, count: 8)
    }

    // Карточка Gelato: тап — переворот на перевод
    private func card(_ item: Item) -> some View {
        let flip = state.flipped
        return VStack(alignment: .leading, spacing: 12) {
            Text(flip ? "перевод" : "фраза дня").font(Gel.hand(22)).foregroundStyle(Gel.blue).rotationEffect(.degrees(-3))
            Text(flip ? item.ru : item.en)
                .font(Gel.manrope(28, heavy: !flip))
                .fixedSize(horizontal: false, vertical: true)
            if !item.example.isEmpty {
                Text(item.example).font(Gel.hand(21)).foregroundStyle(Gel.blue)
            }
            HStack(spacing: 10) {
                Button { PhoneSpeaker.shared.say(item.en) } label: { Image(systemName: "speaker.wave.2.fill") }
                    .buttonStyle(GelButtonStyle(primary: true))
                Button { PhoneSpeaker.shared.say(item.en, slow: true) } label: { Image(systemName: "tortoise.fill") }
                    .buttonStyle(GelButtonStyle())
                Spacer()
                Text(state.store.topics[item.topic] ?? "").font(Gel.manrope(12, heavy: false)).opacity(0.7)
            }
        }
        .rotation3DEffect(.degrees(flip ? 360 : 0), axis: (x: 1, y: 0, z: 0))
        .padding(20)
        .padding(.top, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Gel.cream))
        .overlay(alignment: .top) {
            Awning().frame(height: 12).clipShape(UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26))
        }
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(Gel.navy, lineWidth: 3))
        .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Gel.navy).offset(y: 8))
        .rotation3DEffect(.degrees(flip ? 180 : 0), axis: (x: 1, y: 0, z: 0), perspective: 0.35)
        .rotation3DEffect(.degrees(flip ? 180 : 0), axis: (x: 1, y: 0, z: 0))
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
