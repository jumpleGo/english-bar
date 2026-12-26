import SwiftUI
import AVKit
import PhotosUI
import EnglishBarCore

struct HomeView: View {
    @EnvironmentObject var state: AppState
    @StateObject private var sync = SyncClient()
    @State private var quiz: [Question]?
    @State private var quizTitle = "Тест"
    @State private var quizEmptyText: String?
    @State private var showSettings = false
    @State private var tab = 0
    @State private var showCoach = false
    @State private var pendingGoal: Goal?
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var uploadNote: String?
    @StateObject private var library = PhoneLibrary()
    @State private var showAddText = false
    @State private var videoURL = ""
    @State private var watching: URL?
    @State private var showStory = false
    @State private var showFlight = false
    @State private var showSounds = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    tabSwitch
                    if tab == 1 { videoScreen } else if tab == 2 { materials } else { phrases }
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
        .sheet(item: $watching) { url in
            VideoPlayer(player: AVPlayer(url: url)).ignoresSafeArea()
        }
        .sheet(isPresented: $showSettings) { SettingsView(sync: sync).environmentObject(state) }
        .confirmationDialog("Уже есть цель", isPresented: Binding(get: { pendingGoal != nil }, set: { if !$0 { pendingGoal = nil } }), titleVisibility: .visible, presenting: pendingGoal) { g in
            if Coach(store: state.store).activeGoals().count < Store.maxGoals {
                Button("Добавить ещё одной целью") { state.store.addGoal(g, replace: false); saveGoals() }
            }
            Button("Заменить текущие", role: .destructive) { state.store.addGoal(g, replace: true); saveGoals() }
            Button("Отмена", role: .cancel) {}
        } message: { g in Text(goalWarning(g)) }
        .sheet(isPresented: $showAddText) { AddMaterialView(library: library).presentationDetents([.large]) }
        .fullScreenCover(isPresented: $showStory) {
            StoryView { showStory = false; state.reload(); if sync.code.count == 6 { sync.sync { state.reload() } } }
                .environmentObject(state)
        }
        .fullScreenCover(isPresented: $showSounds) {
            PronunciationView {
                showSounds = false; state.reload()
                if sync.code.count == 6 { sync.sync { state.reload() } }
            }
            .environmentObject(state)
        }
        .fullScreenCover(isPresented: $showFlight) {
            FlightView(sync: sync) {
                showFlight = false; state.reload()
                // После посадки ответы уходят на мак (в самолёте синхронизация просто не найдёт его)
                if sync.code.count == 6 { sync.sync { state.reload() } }
            }
            .environmentObject(state)
        }
        .sheet(isPresented: $showCoach) { CoachInfoView().environmentObject(state).presentationDetents([.medium, .large]) }
        .fullScreenCover(isPresented: Binding(get: { quiz != nil }, set: { if !$0 { quiz = nil } })) {
            if let q = quiz {
                PhoneQuizView(questions: q, title: quizTitle, emptyText: quizEmptyText) {
                    quiz = nil; quizEmptyText = nil; state.reload()
                    // Ответы сразу уходят на мак
                    if sync.code.count == 6 { sync.sync { state.reload() } }
                }.environmentObject(state)
            }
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
            // Скриншоты для статьи: -shotTab 0…2, -shotFlip 1, -shotInfo 1, -shotQuiz 1
            let d = UserDefaults.standard
            if d.object(forKey: "shotTab") != nil { tab = d.integer(forKey: "shotTab") }
            if d.bool(forKey: "shotFlip") { state.flipped = true }
            if d.bool(forKey: "shotInfo") { showCoach = true }
            if d.bool(forKey: "shotQuiz") { startQuiz() }
            if d.bool(forKey: "shotSounds") { showSounds = true }
            if d.bool(forKey: "soundBench") {
                let texts = state.store.items.map(\.en).filter { PhoneVoice.file($0) != nil }.prefix(8)
                Task { await PhoneSounds.shared.bench(Array(texts)) }
            }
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
        HStack(spacing: 8) {
            ForEach(Array([("Фразы", "text.bubble.fill"), ("Видео", "play.rectangle.fill"), ("Материалы", "books.vertical.fill")].enumerated()), id: \.offset) { i, t in
                Button { withAnimation(.easeOut(duration: 0.2)) { tab = i } } label: {
                    VStack(spacing: 3) { Image(systemName: t.1).font(.system(size: 15, weight: .bold)); Text(t.0) }
                }
                .buttonStyle(GelButtonStyle(primary: tab == i, fill: true, compact: true))
            }
        }
        .padding(.trailing, 40)
    }

    @ViewBuilder private var phrases: some View {
        coachRow
        if let item = state.current { card(item) }
        HStack(spacing: 10) {
            Button { state.know() } label: { Label("Уже знаю", systemImage: "checkmark") }
                .buttonStyle(GelButtonStyle(primary: true, fill: true))
            Button { state.next() } label: { Label("Дальше", systemImage: "arrow.right") }
                .buttonStyle(GelButtonStyle(fill: true))
        }
        // Говорение — главный режим: тренировка произношения первой
        if PhoneSounds.bundled {
            Button { showSounds = true } label: { Label("Тренировать произношение", systemImage: "waveform.and.mic") }
                .buttonStyle(GelButtonStyle(primary: true, big: true))
        }
        Button { startQuiz() } label: { Label("Пройти тест", systemImage: "play.fill") }
            .buttonStyle(GelButtonStyle(primary: !PhoneSounds.bundled, big: true))
        Button { startWordOrder() } label: { Label("Порядок слов", systemImage: "text.word.spacing") }
            .buttonStyle(GelButtonStyle(fill: true))
        Button { showStory = true } label: { Label("Говорение с\u{00A0}новыми словами", systemImage: "mic.fill") }
            .buttonStyle(GelButtonStyle(fill: true))
        Button { showFlight = true } label: { Label("Режим «Полёт»", systemImage: "airplane") }
            .buttonStyle(GelButtonStyle(fill: true))
    }

    // Компактная строка: цель, прогресс и разбор; подробности — по кнопке «i»
    private var coachRow: some View {
        let coach = Coach(store: state.store)
        let g = coach.activeGoal()
        let n = coach.answersSinceReview, need = Coach.reviewThreshold
        let freshPlan = state.store.plan.map { Date().timeIntervalSince($0.date) < 20 * 3600 } ?? false
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(g.map { coach.activeGoals().count > 1 ? "Цели: \($0.title)" : "Цель: \($0.title)" } ?? "Цель не выбрана").font(Gel.manrope(14)).lineLimit(1)
                Text(n > need ? "Разбор: \(n) из \(need) · +\(n - need) сверх нормы" : (n == need ? "Разбор: норма есть ✓" : (freshPlan && n == 0 ? "Разбор готов ✓" : "До разбора \(n) из \(need)")))
                    .font(Gel.manrope(12, heavy: false)).opacity(0.65)
            }
            Spacer(minLength: 6)
            if let g { Text("\(Int(coach.goalProgress(g) * 100))%").font(Gel.manrope(15)).monospacedDigit() }
            Button { showCoach = true } label: { Image(systemName: "info") }
                .buttonStyle(GelButtonStyle(compact: true))
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Gel.navy.opacity(0.35), lineWidth: 1.5))
    }

    private func goalButton(title: String, topics: [String], rules: [String]) -> some View {
        let active = Coach(store: state.store).activeGoals()
        let mine = active.first { $0.topics == topics && $0.rules == rules }
        return Button(mine != nil ? "Цель ✓" : "Цель") {
            if let m = mine {
                state.store.endGoal(m.id)
                saveGoals()
            } else {
                let g = Goal(title: title, topics: topics, rules: rules)
                if active.isEmpty { state.store.addGoal(g, replace: false); saveGoals() } else { pendingGoal = g }
            }
        }
        .buttonStyle(GelButtonStyle(primary: mine != nil, compact: true))
    }

    private func saveGoals() {
        state.save()
        // Цели сразу уходят на мак, чтобы его разбор учитывал их
        if sync.code.count == 6 { sync.sync { state.reload() } }
    }

    private func goalWarning(_ g: Goal) -> String {
        let coach = Coach(store: state.store)
        let current = coach.activeGoals()
        let list = current.map { "• \($0.title) — \(Int(coach.goalProgress($0) * 100))%" }.joined(separator: "\n")
        let unrelated = current.contains { !coach.related($0, g) }
        return list + "\n\nПрогресс прошлых целей сохранится. " + (unrelated
            ? "Новая цель не похожа на текущие: 60% тестов поделятся между ними, и каждая будет качаться медленнее. Лучше брать связанные темы."
            : "Цели похожи — их удобно качать вместе.")
    }

    private func startRulesQuiz(_ ruleId: String? = nil, title: String = "Правила") {
        quizTitle = title
        quiz = QuizBuilder(store: state.store).grammarQuiz(ruleId: ruleId, count: 10)
    }

    private func startWordOrder() {
        let b = QuizBuilder(store: state.store)
        quizTitle = "Порядок слов"
        quizEmptyText = b.wordOrderEmptyText()
        quiz = b.wordOrderQuiz()
    }

    private func startSetQuiz(_ key: String, title: String) {
        var b = QuizBuilder(store: state.store)
        b.speakingEnabled = false
        b.phoneVoice = VoicePrefs.on(locale: "en-US")
        b.voiceFocus = true
        quizTitle = title
        quiz = b.quiz(scope: .topic(key), count: 10)
    }

    // Мои материалы: наборы слов и правила с занятий
    @ViewBuilder private var materials: some View {
        let sets = state.store.profile.customSets.sorted { $0.value < $1.value }
        let rules = state.store.rules
        HStack(spacing: 10) {
            Button { showAddText = true } label: { Label("Текст", systemImage: "text.badge.plus") }
                .buttonStyle(GelButtonStyle(primary: true, fill: true))
            PhotosPicker(selection: $photoItems, maxSelectionCount: 10, matching: .images) {
                Label("Фото", systemImage: "photo.badge.plus")
            }
            .buttonStyle(GelButtonStyle(primary: true, fill: true))
            .onChange(of: photoItems) { _, items in uploadPhotos(items) }
        }
        if !rules.isEmpty {
            Button { startRulesQuiz() } label: { Label("Все правила", systemImage: "checklist") }
                .buttonStyle(GelButtonStyle(fill: true))
        }
        libraryStatus
        if let note = uploadNote { Text(note).font(Gel.manrope(13, heavy: false)).opacity(0.8) }
        if !sets.isEmpty || !rules.isEmpty {
            Text("«Цель» — тема недели: она займёт 60% карточек и тестов, остальное — слова и повторение.")
                .font(Gel.manrope(13, heavy: false)).opacity(0.75)
        }
        if sets.isEmpty && rules.isEmpty {
            Text("Добавьте слова, текст урока или скриншоты упражнений — здесь появятся тесты по ним.")
                .font(Gel.manrope(15, heavy: false))
        }
        if !sets.isEmpty {
            Text("Мои слова").font(Gel.manrope(22)).padding(.top, 4)
            ForEach(sets, id: \.key) { key, title in
                let items = state.store.items.filter { $0.topic == key }
                let learned = items.filter { state.store.memory[$0.id]?.isMastered ?? false }.count
                GelCard {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(title).font(Gel.manrope(17))
                            Text("выучено \(learned) из \(items.count)").font(Gel.manrope(13, heavy: false)).opacity(0.7)
                        }
                        Spacer(minLength: 8)
                        goalButton(title: title, topics: [key], rules: [])
                        Button("Тест") { startSetQuiz(key, title: title) }.buttonStyle(GelButtonStyle(primary: true, compact: true))
                    }
                }
            }
        }
        if !rules.isEmpty {
            Text("Правила").font(Gel.manrope(22)).padding(.top, 4)
            ForEach(rules, id: \.id) { rule in
                let drills = state.store.drills.filter { $0.ruleId == rule.id }
                let learned = drills.filter { state.store.memory[$0.id]?.isMastered ?? false }.count
                GelCard {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top, spacing: 12) {
                            Text(rule.title).font(Gel.manrope(17)).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            goalButton(title: rule.title, topics: [], rules: [rule.id])
                            Button("Тест") { startRulesQuiz(rule.id, title: rule.title) }.buttonStyle(GelButtonStyle(primary: true, compact: true))
                        }
                        Text(rule.summary).font(Gel.manrope(14, heavy: false)).fixedSize(horizontal: false, vertical: true)
                        if let ex = rule.examples.first { Text(ex).font(Gel.hand(20)).foregroundStyle(Gel.blue) }
                        Text("закреплено \(learned) из \(drills.count)").font(Gel.manrope(12, heavy: false)).opacity(0.6)
                    }
                }
            }
        }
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
            // Есть ключ Claude — разбираем на телефоне, иначе отправляем на мак
            if PhoneLibrary.hasKey { uploadNote = nil; library.addPhotos(datas) }
            else { sync.upload(datas) { _ in uploadNote = sync.status } }
        }
    }

    // Все каналы: по каждому — ролики с превью
    @ViewBuilder private var videoScreen: some View {
        let sources = state.store.profile.sources.filter(\.enabled)
        HStack(spacing: 8) {
            TextField("Ссылка YouTube: канал, плейлист или видео", text: $videoURL)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .font(Gel.manrope(14, heavy: false))
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Gel.navy.opacity(0.4), lineWidth: 1.5))
                .onSubmit { library.addSource(videoURL); videoURL = "" }
            Button { library.addSource(videoURL); videoURL = "" } label: { Image(systemName: "plus") }
                .buttonStyle(GelButtonStyle(primary: true, compact: true))
                .disabled(videoURL.isEmpty || library.busy)
        }
        libraryStatus
        if sources.isEmpty {
            Text("Пока нет каналов. Вставьте ссылку выше.")
                .font(Gel.manrope(15, heavy: false))
        } else {
            let next = Videos.queue(state.store).first
            if let v = next {
                Button { Videos.open(v.id) } label: { Label("Включить следующее", systemImage: "play.fill") }
                    .buttonStyle(GelButtonStyle(primary: true, big: true))
            }
            ForEach(sources, id: \.url) { src in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text(src.title).font(Gel.manrope(20)).lineLimit(1)
                        Spacer(minLength: 4)
                        if let v = src.videos.first {
                            Button { library.buildFromVideo(id: v.id, title: v.title) } label: { Image(systemName: "text.badge.plus") }
                                .buttonStyle(GelButtonStyle(compact: true)).disabled(library.busy)
                                .accessibilityLabel("Фразы из последнего ролика")
                        }
                        Button(role: .destructive) { library.removeSource(src) } label: { Image(systemName: "trash") }
                            .buttonStyle(GelButtonStyle(compact: true))
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            ForEach(src.videos.prefix(15), id: \.id) { v in
                                VStack(alignment: .leading, spacing: 6) {
                                    // Скачанный — смотрим на телефоне без сети, иначе в YouTube
                                    Button { if let f = PhoneVideo.file(v.id) { watching = f } else { Videos.open(v.id) } } label: { videoCard(v) }
                                        .buttonStyle(.plain)
                                    videoDownload(v.id)
                                }
                            }
                        }
                        .padding(.bottom, 6)
                    }
                }
            }
        }
    }

    @ViewBuilder private var libraryStatus: some View {
        if library.busy || library.status != nil {
            HStack(spacing: 8) {
                if library.busy { ProgressView() }
                if let s = library.status { Text(s).font(Gel.manrope(13, heavy: false)).opacity(0.8).fixedSize(horizontal: false, vertical: true) }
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

    // Под роликом: скачать для просмотра без интернета
    @ViewBuilder private func videoDownload(_ id: String) -> some View {
        if PhoneVideo.file(id) != nil {
            Label("Скачано — смотреть без сети", systemImage: "checkmark.circle.fill")
                .font(Gel.manrope(13)).foregroundStyle(Gel.green)
        } else if sync.code.count == 6 {
            HStack(spacing: 8) {
                Button { sync.downloadVideo(id) } label: { Label("Скачать", systemImage: "arrow.down.circle") }
                    .buttonStyle(GelButtonStyle(compact: true))
                    .disabled(sync.videoBusy.contains(id))
                if sync.videoBusy.contains(id) { ProgressView() }
            }
            if let n = sync.videoNote[id] {
                Text(n).font(Gel.manrope(12, heavy: false)).opacity(0.8).frame(width: 220, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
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
        quizTitle = "Тест"
        var b = QuizBuilder(store: state.store)
        b.speakingEnabled = false
        b.phoneVoice = VoicePrefs.on(locale: "en-US")
        b.voiceFocus = true
        quiz = b.quiz(scope: .learned, count: 8, adaptive: true)
    }

    // Карточка Gelato: тап — переворот на перевод
    private func card(_ item: Item) -> some View {
        let flip = state.flipped
        return VStack(alignment: .leading, spacing: 12) {
            Text(flip ? item.ru : item.en)
                .font(Gel.manrope(28))
                .fixedSize(horizontal: false, vertical: true)
            // Оборот: перевод слова и перевод примера; лицо — пример
            let ex = flip ? (item.exRu ?? "") : item.example
            if !ex.isEmpty {
                Text(ex).font(Gel.manrope(18)).foregroundStyle(Gel.blue).fixedSize(horizontal: false, vertical: true)
            }
            if flip, let lit = item.lit {
                Text(lit).font(Gel.manrope(14, heavy: false)).opacity(0.7).fixedSize(horizontal: false, vertical: true)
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
    @State private var apiKey = ""
    @State private var keySaved = PhoneLibrary.hasKey
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Мини-тесты в уведомлениях") {
                    Stepper("В день: \(settings.perDay)", value: $settings.perDay, in: 0...12)
                    Stepper("С \(settings.fromHour):00", value: $settings.fromHour, in: 6...(settings.toHour - 1))
                    Stepper("До \(settings.toHour):00", value: $settings.toHour, in: (settings.fromHour + 1)...23)
                    Toggle("Мини-тест в Dynamic Island", isOn: Binding(get: { IslandQuiz.enabled }, set: {
                        IslandQuiz.enabled = $0
                        if !$0 { Task { await IslandQuiz.stopAll() } }
                    }))
                    Picker("В острове", selection: Binding(get: { IslandQuiz.mode }, set: {
                        IslandQuiz.mode = $0
                        // Сменили режим — текущий остров снимаем, новый появится при уходе из приложения
                        Task { await IslandQuiz.stopAll() }
                    })) {
                        Text("Тест").tag(IslandQuiz.Mode.quiz)
                        Text("Напоминание").tag(IslandQuiz.Mode.remind)
                        Text("Перевёртыш").tag(IslandQuiz.Mode.cards)
                    }
                    Text("На экране блокировки всегда тест.").font(.footnote).foregroundStyle(.secondary)
                    Toggle("Голосовые упражнения в тестах", isOn: Binding(get: { VoicePrefs.enabled }, set: { VoicePrefs.enabled = $0 }))
                }
                Section {
                    SecureField("sk-ant-…", text: $apiKey)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Сохранить ключ") {
                        try? Claude.setAPIKey(apiKey)
                        keySaved = PhoneLibrary.hasKey
                    }
                    Text(keySaved ? "Ключ сохранён — материалы разбираются на телефоне." : "Ключа нет.").font(.footnote).foregroundStyle(.secondary)
                } header: { Text("Claude") } footer: {
                    Text("Ключ Anthropic API нужен, чтобы разбирать тексты, скриншоты и видео прямо на iPhone, без мака. Пустое поле удаляет ключ.")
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
                } header: { Text("Синхронизация с маком (необязательно)") } footer: {
                    Text("Без кода приложение работает само по себе. С кодом: мак и iPhone в одной Wi‑Fi сети, EnglishBar на маке запущен; переносятся наборы, видео и прогресс.")
                }
            }
            .navigationTitle("Настройки")
            .toolbar { Button("Готово") { settings.save(); Notifier.shared.reschedule(); dismiss() } }
            .onAppear { code = sync.code }
        }
    }
}

// Подробно: цель, разбор от Claude, что слабее и что пропускаем
struct CoachInfoView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        let coach = Coach(store: state.store)
        let n = coach.answersSinceReview, need = Coach.reviewThreshold
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Тренер").font(Gel.hand(30)).foregroundStyle(Gel.blue)
                let goals = coach.activeGoals()
                if !goals.isEmpty {
                    ForEach(goals, id: \.id) { g in
                        let p = coach.goalProgress(g)
                        Text("Цель: \(g.title)").font(Gel.manrope(17)).fixedSize(horizontal: false, vertical: true)
                        ProgressView(value: p).tint(Gel.navy)
                        Text("\(Int(p * 100))% · осталось \(coach.daysLeft(g)) дн.").font(Gel.manrope(13, heavy: false)).opacity(0.7)
                    }
                    Text("Цели вместе занимают 60% тестов, остальное — слова и повторение.")
                        .font(Gel.manrope(13, heavy: false)).opacity(0.7).fixedSize(horizontal: false, vertical: true)
                    let past = state.store.goals.filter { !$0.active || $0.end <= Date() }.suffix(5)
                    if !past.isEmpty {
                        Text("Прошлые цели").font(Gel.manrope(15)).padding(.top, 4)
                        ForEach(Array(past), id: \.id) { g in
                            Text("\(g.title) — \(Int(coach.goalProgress(g) * 100))%").font(Gel.manrope(13, heavy: false)).opacity(0.7)
                        }
                    }
                } else {
                    Text("Цель не выбрана — поставьте её в «Материалах» кнопкой «Цель».").font(Gel.manrope(15, heavy: false))
                }
                Divider()
                if let plan = state.store.plan {
                    Text("Разбор от Claude").font(Gel.manrope(18))
                    Text(plan.summary).font(Gel.manrope(15, heavy: false)).fixedSize(horizontal: false, vertical: true)
                    if !plan.focus.isEmpty { Text(plan.focus.joined(separator: " · ")).font(Gel.hand(20)).foregroundStyle(Gel.blue) }
                    Text(plan.date.formatted(date: .abbreviated, time: .shortened)).font(Gel.manrope(12, heavy: false)).opacity(0.5)
                }
                if let w = state.store.plan?.writing {
                    Divider()
                    Text("Английский в переписке").font(Gel.manrope(18))
                    Text(w).font(Gel.manrope(15, heavy: false)).fixedSize(horizontal: false, vertical: true)
                }
                let sp = coach.speechStats()
                if sp.count > 0 || state.store.plan?.speaking != nil {
                    Divider()
                    Text("Произношение").font(Gel.manrope(18))
                    if sp.count > 0 {
                        Text("Средняя оценка за 2 недели: \(sp.avg) из 100 (\(sp.count) попыток)").font(Gel.manrope(15, heavy: false))
                    }
                    if !sp.weak.isEmpty {
                        Text("Телефон чаще всего не расслышал эти слова, когда вы говорили фразу вслух:")
                            .font(Gel.manrope(14, heavy: false)).fixedSize(horizontal: false, vertical: true)
                        Text(sp.weak.prefix(6).map { w in
                            "«\(w.word)» — \(w.misses) раз" + (sp.phrase[w.word].map { " (в «\($0)»)" } ?? "")
                        }.joined(separator: "\n"))
                            .font(Gel.manrope(14, heavy: false)).foregroundStyle(Gel.red).fixedSize(horizontal: false, vertical: true)
                    }
                    if let t = state.store.plan?.speaking {
                        Text(t).font(Gel.manrope(15, heavy: false)).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text("К следующему разбору: \(n) ответов (норма \(need)) — чем больше, тем точнее подстройка. Ночью в 3:00 на маке.")
                    .font(Gel.manrope(13, heavy: false)).opacity(0.7).fixedSize(horizontal: false, vertical: true)
                Divider()
                StatsWeek(store: state.store)
                Divider()
                Text("Сейчас").font(Gel.manrope(18))
                Text(coach.insight()).font(Gel.manrope(15, heavy: false)).fixedSize(horizontal: false, vertical: true)
            }
            .padding(22)
        }
        .foregroundStyle(Gel.navy)
        .background(Gel.cream.ignoresSafeArea())
    }
}

// Статистика за 7 дней: ответы (верные — жёлтым), карточки и видео
struct StatsWeek: View {
    let store: Store

    var body: some View {
        let days = (0..<7).reversed().map { Calendar.current.date(byAdding: .day, value: -$0, to: Date())! }
        let data = days.map { store.day($0) }
        let maxA = max(1, data.map { $0["answers"] ?? 0 }.max() ?? 1)
        let total = store.stats.values.reduce(into: [String: Int]()) { acc, c in for (k, v) in c { acc[k, default: 0] += v } }
        VStack(alignment: .leading, spacing: 10) {
            Text("Статистика").font(Gel.manrope(18))
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(Array(days.enumerated()), id: \.offset) { i, d in
                    let a = data[i]["answers"] ?? 0, c = data[i]["correct"] ?? 0
                    VStack(spacing: 4) {
                        Text("\(a)").font(Gel.manrope(11)).monospacedDigit()
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 5).fill(Gel.navy.opacity(0.15))
                                .frame(height: max(4, 90 * CGFloat(a) / CGFloat(maxA)))
                            RoundedRectangle(cornerRadius: 5).fill(Gel.yellow)
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(Gel.navy, lineWidth: 1.2))
                                .frame(height: a == 0 ? 0 : max(4, 90 * CGFloat(c) / CGFloat(maxA)))
                        }
                        .frame(height: 90, alignment: .bottom)
                        Text(d.formatted(.dateTime.weekday(.short))).font(Gel.manrope(11, heavy: false)).opacity(0.6)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            Text("Всего: ответов \(total["answers"] ?? 0), верно \(total["correct"] ?? 0), карточек \(total["cards"] ?? 0), «знаю» \(total["known"] ?? 0), видео \(total["videos"] ?? 0)")
                .font(Gel.manrope(13, heavy: false)).opacity(0.75).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// Добавление своего материала: слова, фразы, текст урока или ссылка на видео
struct AddMaterialView: View {
    @ObservedObject var library: PhoneLibrary
    @State private var title = ""
    @State private var text = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Название, например «Урок 3»", text: $title)
                    TextEditor(text: $text).frame(minHeight: 220)
                } footer: {
                    Text("Слова, фразы или любой текст — урок, статью, переписку. Claude вытащит полезное и добавит живые фразы. Можно вставить ссылку на видео YouTube — возьму фразы из субтитров.")
                }
                if library.busy || library.status != nil {
                    Section {
                        HStack(spacing: 8) {
                            if library.busy { ProgressView() }
                            if let s = library.status { Text(s).font(.footnote) }
                        }
                    }
                }
            }
            .navigationTitle("Материал")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Разобрать") {
                        library.addText(title: title, text: text)
                        // Без ключа текст оставляем — пользователь добавит ключ и повторит
                        if PhoneLibrary.hasKey { title = ""; text = "" }
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || library.busy)
                }
            }
        }
    }
}
