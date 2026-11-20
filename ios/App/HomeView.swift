import SwiftUI
import PhotosUI
import EnglishBarCore

struct HomeView: View {
    @EnvironmentObject var state: AppState
    @StateObject private var sync = SyncClient()
    @State private var quiz: [Question]?
    @State private var showSettings = false
    @State private var tab = 0
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var uploadNote: String?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    tabSwitch
                    if tab == 1 { videoScreen } else { phrases }
                }
                .padding(.horizontal, 20)
                .padding(.top, 64)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
            
            Awning().frame(height: 12).ignoresSafeArea(edges: .top)
            HStack {
                Spacer()
                Button { showSettings = true } label: {
                    Image(systemName: "gearshape.fill").font(.system(size: 17, weight: .semibold)).foregroundStyle(Gel.navy.opacity(0.55))
                        .padding(10)
                }
            }
            .padding(.top, 14).padding(.trailing, 8)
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
        .onChange(of: phase) { _, p in
            if p == .active, sync.code.count == 6 { sync.sync { state.reload(); Notifier.shared.reschedule() } }
        }
        .onAppear {
            state.reload()
            if sync.code.count == 6 { sync.sync { state.reload(); Notifier.shared.reschedule() } }
        }
        // Ссылки из виджетов: englishbar://quiz, englishbar://video?id=…
        .onOpenURL { url in
            if url.host == "quiz" { startQuiz() }
            if url.host == "video", let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "id" })?.value {
                Videos.open(id)
            }
        }
    }

    // Переключатель вкладок в стиле Gelato
    private var tabSwitch: some View {
        HStack(spacing: 10) {
            ForEach(Array(["Фразы", "Видео"].enumerated()), id: \.offset) { i, title in
                Button { withAnimation(.easeOut(duration: 0.2)) { tab = i } } label: {
                    Label(title, systemImage: i == 0 ? "text.bubble.fill" : "play.rectangle.fill")
                }
                .buttonStyle(GelButtonStyle(primary: tab == i))
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var phrases: some View {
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
        // Правила с занятий: тест и отправка скриншотов упражнений на мак
        HStack(spacing: 12) {
            if !state.store.drills.isEmpty {
                Button { startRulesQuiz() } label: { Label("Правила", systemImage: "checklist") }
                    .buttonStyle(GelButtonStyle())
            }
            PhotosPicker(selection: $photoItems, maxSelectionCount: 10, matching: .images) {
                Label("Скинуть упражнения", systemImage: "photo.badge.plus")
            }
            .buttonStyle(GelButtonStyle())
            Spacer(minLength: 0)
        }
        .onChange(of: photoItems) { _, items in uploadPhotos(items) }
        if let note = uploadNote { Text(note).font(Gel.manrope(13, heavy: false)).opacity(0.8) }
    }

    private func startRulesQuiz() {
        quiz = QuizBuilder(store: state.store).grammarQuiz(ruleId: nil, count: 10)
    }

    private func uploadPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        uploadNote = "Готовлю скриншоты…"
        Task {
            var datas: [Data] = []
            for it in items {
                // Сжимаем до 1600 px по длинной стороне — Claude прочитает, а передача быстрее
                if let d = try? await it.loadTransferable(type: Data.self), let img = UIImage(data: d) {
                    let scale = min(1, 1600 / max(img.size.width, img.size.height))
                    let size = CGSize(width: img.size.width * scale, height: img.size.height * scale)
                    let small = UIGraphicsImageRenderer(size: size).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
                    if let jpg = small.jpegData(compressionQuality: 0.85) { datas.append(jpg) }
                }
            }
            photoItems = []
            sync.upload(datas) { _ in uploadNote = sync.status }
        }
    }

    // Все каналы: по каждому — ролики с превью
    @ViewBuilder private var videoScreen: some View {
        let sources = state.store.profile.sources.filter(\.enabled)
        if sources.isEmpty {
            Text("Пока нет каналов. Добавьте их в EnglishBar на маке — они появятся здесь сами.")
                .font(Gel.manrope(15, heavy: false))
        } else {
            let next = Videos.queue(state.store).first
            if let v = next {
                Button { Videos.open(v.id) } label: { Label("Включить следующее", systemImage: "play.fill") }
                    .buttonStyle(GelButtonStyle(primary: true, big: true))
            }
            ForEach(sources, id: \.url) { src in
                VStack(alignment: .leading, spacing: 10) {
                    Text(src.title).font(Gel.manrope(20)).lineLimit(1)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            ForEach(src.videos.prefix(15), id: \.id) { v in
                                Button { Videos.open(v.id) } label: { videoCard(v) }.buttonStyle(.plain)
                            }
                        }
                        .padding(.bottom, 6)
                    }
                }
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
            Text(flip ? item.ru : item.en)
                .font(Gel.manrope(28, heavy: !flip))
                .fixedSize(horizontal: false, vertical: true)
            if !item.example.isEmpty {
                Text(item.example).font(Gel.hand(21)).foregroundStyle(Gel.blue)
            }
            Button { PhoneSpeaker.shared.say(item.en) } label: { Image(systemName: "speaker.wave.2.fill") }
                .buttonStyle(GelButtonStyle(primary: true))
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
