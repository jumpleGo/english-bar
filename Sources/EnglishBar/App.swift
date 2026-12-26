import AppKit
import AVFoundation
import SwiftUI
import EnglishBarCore

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let store = Store()
    var statusItem: NSStatusItem!
    lazy var sync = SyncServer(store: store)
    var cardView: BarCardView?
    var shownId: String?
    var current: Item?
    var recentShown: [String] = []
    var timer: Timer?
    var quizWindow: NSWindow?
    var generating = false
    var downloading = false
    var reviewing = false
    var explaining = false

    var tutor: Tutor { Tutor(store: store) }

    func applicationDidFinishLaunching(_ note: Notification) {
        installEditMenu()
        registerFonts()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        rotate(force: true)
        scheduleTimer()
        Silence.manualUntil = store.profile.silenceUntil
        NeuralVoice.voice = store.profile.voice
        sync.onMerged = { [weak self] in self?.rotate(force: false) }
        GrammarInbox.shared = GrammarInbox(store: store)
        sync.start()
        refreshSources()
        prefetchVoice()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.onboardIfNeeded() }
        // Раз в 30 с: цвет строки после созвона и отложенный онбординг
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateTitle(); self?.onboardIfNeeded(); self?.reviewIfNeeded(); self?.explainMissing() }
        }
        refillIfNeeded()
    }

    // Тест уровня при первом запуске — но не посреди созвона
    func onboardIfNeeded() {
        guard store.profile.level == nil, quizWindow?.isVisible != true, !Silence.isSilentNow() else { return }
        startLevelTest()
    }

    // Шрифты Gelato из ресурсов приложения
    func registerFonts() {
        guard let dir = Bundle.main.resourceURL,
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for f in files where f.pathExtension == "ttf" {
            CTFontManagerRegisterFontsForURL(f as CFURL, .process, nil)
        }
    }

    // Без главного меню в приложении-агенте не работают ⌘V/⌘C/⌘A/⌘Z в полях ввода
    func installEditMenu() {
        let main = NSMenu()
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Правка")
        edit.addItem(withTitle: "Отменить", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Повторить", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Вырезать", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Копировать", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Вставить", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Выбрать всё", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        let winItem = NSMenuItem()
        let win = NSMenu(title: "Окно")
        win.addItem(withTitle: "Закрыть", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        winItem.submenu = win
        main.addItem(winItem)
        NSApp.mainMenu = main
    }

    // MARK: статус-бар

    func scheduleTimer() {
        timer?.invalidate()
        let interval = TimeInterval(max(1, store.profile.rotationMinutes) * 60)
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.rotate(force: false) }
        }
    }

    func rotate(force: Bool) {
        // Во время созвона и в тишине строка не меняется
        if !force && Silence.isSilent(store.profile) { updateTitle(); return }
        if let c = current { recentShown = Array((recentShown + [c.id]).suffix(15)) }
        let item = tutor.nextForBar(now: Date(), excluding: Set(recentShown))
        current = item
        tutor.markShown(item, now: Date())
        store.save()
        updateTitle()
        refillIfNeeded()
    }

    func updateTitle() {
        guard let item = current, let button = statusItem.button else { return }
        let silent = Silence.isSilent(store.profile)
        button.title = ""
        button.image = nil
        BarCardView.barHeight = button.bounds.height > 0 ? button.bounds.height : NSStatusBar.system.thickness
        let width = BarCardView.width(en: item.en, ru: item.ru)
        statusItem.length = width
        if cardView == nil {
            let v = BarCardView(frame: NSRect(x: 0, y: 0, width: width, height: button.bounds.height))
            v.autoresizingMask = [.width, .height]
            button.addSubview(v)
            cardView = v
        }
        cardView?.frame = button.bounds
        cardView?.dimmed = silent
        // Карточка переворачивается сама, если перевод включён и не идёт созвон
        cardView?.flipping = store.profile.showTranslationInBar && !silent
        if shownId != item.id {
            shownId = item.id
            cardView?.show(en: item.en, ru: item.ru)
        }
        button.toolTip = "\(item.en)\n\(item.ru)\n\n\(item.example)"
    }

    // MARK: меню

    func menuWillOpen(_ menu: NSMenu) {
        Player.shared.checkLogin { [weak self] ok in self?.youtubeLoggedIn = ok }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if let item = current {
            menu.addItem(headerItem(item))
            menu.addItem(action("Уже знаю — проверить в тесте", #selector(masterCurrent), key: "k"))
            menu.addItem(action("Помню — следующую", #selector(knowCurrent)))
            menu.addItem(action("Не помню — следующую", #selector(forgotCurrent), key: "n"))
            menu.addItem(.separator())
        }

        addCoachItems(to: menu)

        let learnedCount = tutor.learned().count
        menu.addItem(action("Пройти тест (активных: \(learnedCount))", #selector(quickQuiz), key: "t"))
        menu.addItem(action("Порядок слов", #selector(wordOrderQuiz)))
        let masteredCount = tutor.mastered().count
        if masteredCount > 0 {
            let m = NSMenuItem(title: "Выучено: \(masteredCount) — вернутся на проверку реже", action: nil, keyEquivalent: "")
            m.isEnabled = false
            menu.addItem(m)
        }
        let topics = NSMenuItem(title: "Тест по теме", action: nil, keyEquivalent: "")
        let topicsMenu = NSMenu()
        for (key, title) in store.topics.sorted(by: { $0.value < $1.value }) {
            let it = action(title, #selector(topicQuiz(_:)))
            it.representedObject = key
            it.isEnabled = store.items.contains { $0.topic == key }
            topicsMenu.addItem(it)
        }
        topics.submenu = topicsMenu
        menu.addItem(topics)
        menu.addItem(.separator())

        // Видео
        let video = NSMenuItem(title: Player.shared.current.map { "Видео: \(BarCardView.clip($0.title))" } ?? "Видео", action: nil, keyEquivalent: "")
        let videoMenu = NSMenu()
        let sources = store.profile.sources
        if Player.shared.isActive {
            videoMenu.addItem(action(Player.shared.isVisible ? "Скрыть плеер (звук остаётся)" : "Показать плеер", #selector(togglePlayer), key: "v"))
            videoMenu.addItem(action("Следующее видео", #selector(nextVideo)))
            videoMenu.addItem(action("Взять фразы из этого видео", #selector(phrasesFromVideo)))
            videoMenu.addItem(action("Открыть на YouTube", #selector(openVideo)))
            videoMenu.addItem(action("Выключить видео", #selector(stopVideo), key: "x"))
            videoMenu.addItem(.separator())
        } else if !sources.isEmpty {
            videoMenu.addItem(action("Включить видео", #selector(nextVideo), key: "v"))
            videoMenu.addItem(action("Включить только звуком", #selector(nextAudio)))
            videoMenu.addItem(.separator())
        }
        for src in sources where src.enabled {
            let it = NSMenuItem(title: src.title, action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for v in src.videos.prefix(12) {
                let vi = action(BarCardView.clip(v.title), #selector(playVideo(_:)))
                vi.representedObject = v.id + "\t" + v.title
                vi.state = Player.shared.current?.id == v.id ? .on : .off
                sub.addItem(vi)
            }
            it.submenu = sub
            videoMenu.addItem(it)
        }
        if !sources.isEmpty { videoMenu.addItem(.separator()) }
        videoMenu.addItem(action("Мои каналы и видео…", #selector(openVideos)))
        videoMenu.addItem(action(youtubeLoggedIn ? "YouTube: вход выполнен — обновить из Chrome" : "Войти в YouTube через Chrome (Premium без рекламы)", #selector(loginYouTube)))
        video.submenu = videoMenu
        menu.addItem(video)
        menu.addItem(action("Мои слова и материалы…", #selector(openLibrary), key: "m"))
        if store.drills.isEmpty {
            menu.addItem(action("Правила: скинуть упражнения…", #selector(openRules)))
        } else {
            menu.addItem(action("Тест по правилам (\(store.rules.count))", #selector(rulesQuizMenu), key: "r"))
            menu.addItem(action("Мои правила…", #selector(openRules)))
        }
        menu.addItem(.separator())

        let sets = NSMenuItem(title: "Что показывать", action: nil, keyEquivalent: "")
        let setsMenu = NSMenu()
        for (key, title) in store.topics.sorted(by: { $0.value < $1.value }) {
            let it = action(title, #selector(toggleSet(_:)))
            it.representedObject = key
            it.state = store.profile.enabledSets.contains(key) ? .on : .off
            setsMenu.addItem(it)
        }
        setsMenu.addItem(.separator())
        let tr = action("Переворачивать на перевод", #selector(toggleTranslation))
        tr.state = store.profile.showTranslationInBar ? .on : .off
        setsMenu.addItem(tr)
        sets.submenu = setsMenu
        menu.addItem(sets)

        let every = NSMenuItem(title: "Менять каждые", action: nil, keyEquivalent: "")
        let everyMenu = NSMenu()
        for m in [3, 5, 10, 20, 30, 60] {
            let it = action("\(m)\u{00A0}мин", #selector(setRotation(_:)))
            it.tag = m
            it.state = store.profile.rotationMinutes == m ? .on : .off
            everyMenu.addItem(it)
        }
        every.submenu = everyMenu
        menu.addItem(every)

        if NeuralVoice.isReady {
            let voice = NSMenuItem(title: "Голос", action: nil, keyEquivalent: "")
            let voiceMenu = NSMenu()
            for v in NeuralVoice.voices {
                let it = action(v.title, #selector(selectVoice(_:)))
                it.representedObject = v.id
                it.state = store.profile.voice == v.id ? .on : .off
                voiceMenu.addItem(it)
            }
            voice.submenu = voiceMenu
            menu.addItem(voice)
        }

        let silence = NSMenuItem(title: silenceTitle(), action: nil, keyEquivalent: "")
        let silenceMenu = NSMenu()
        let h = action("На 1 час", #selector(silenceHour)); silenceMenu.addItem(h)
        let d = action("До завтра", #selector(silenceTomorrow)); silenceMenu.addItem(d)
        let off = action("Выключить тишину", #selector(silenceOff))
        off.isEnabled = store.profile.silenceUntil != nil
        silenceMenu.addItem(off)
        silence.submenu = silenceMenu
        menu.addItem(silence)
        menu.addItem(.separator())

        let syncTitle: String = {
            let f = DateFormatter(); f.dateFormat = "d MMM HH:mm"
            let last = sync.lastSync.map { " · синхр. \(f.string(from: $0))" } ?? ""
            return "iPhone: код \(sync.code)\(last)"
        }()
        let syncItem = NSMenuItem(title: syncTitle, action: nil, keyEquivalent: "")
        syncItem.isEnabled = false
        menu.addItem(syncItem)
        let lvl = store.profile.level.map { " (сейчас \($0.title))" } ?? ""
        menu.addItem(action("Тест уровня\(lvl)", #selector(startLevelTest)))
        menu.addItem(action(generating ? "Пополняю фразы…" : "Пополнить фразы (Claude)", #selector(refillNow)))
        menu.addItem(action(Claude.apiKey == nil ? "Ключ Claude API…" : "Ключ Claude API: задан", #selector(editAPIKey)))
        if !Whisper.isReady {
            menu.addItem(action(downloading ? "Скачиваю модель речи…" : "Скачать модель речи (140\u{00A0}МБ)", #selector(downloadModel)))
        }
        menu.addItem(.separator())
        menu.addItem(action("Выход", #selector(quit), key: "q"))
        limitWidth(menu)
    }

    private func headerItem(_ item: Item) -> NSMenuItem {
        let mi = NSMenuItem()
        let text = NSMutableAttributedString(string: item.en + "\n", attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .semibold)])
        text.append(NSAttributedString(string: item.ru + "\n", attributes: [.font: NSFont.systemFont(ofSize: 13)]))
        text.append(NSAttributedString(string: item.example, attributes: [
            .font: NSFont.systemFont(ofSize: 12).withTraits(.italic), .foregroundColor: NSColor.secondaryLabelColor,
        ]))
        let label = NSTextField(labelWithAttributedString: text)
        label.maximumNumberOfLines = 0
        label.preferredMaxLayoutWidth = 300
        let size = label.fittingSize
        // Кнопки внутри меню не закрывают его: можно слушать сколько угодно раз
        let buttons: [(String, String, Selector)] = [
            ("speaker.wave.2.fill", "Произнести", #selector(speakCurrent)),
            ("tortoise.fill", "Медленно", #selector(speakSlow)),
            ("text.quote", "Пример целиком", #selector(speakExample)),
        ]
        let side: CGFloat = 26
        let view = NSView(frame: NSRect(x: 0, y: 0, width: max(size.width, 220) + 28 + side + 8, height: max(size.height, side * 3 + 4) + 12))
        label.frame = NSRect(x: 14, y: view.frame.height - 6 - size.height, width: size.width, height: size.height)
        view.addSubview(label)
        for (i, b) in buttons.enumerated() {
            let btn = NSButton(image: NSImage(systemSymbolName: b.0, accessibilityDescription: b.1)!, target: self, action: b.2)
            btn.bezelStyle = .accessoryBarAction
            btn.isBordered = false
            btn.toolTip = b.1
            btn.contentTintColor = i == 0 ? .controlAccentColor : .secondaryLabelColor
            btn.frame = NSRect(x: view.frame.width - side - 10, y: view.frame.height - 6 - side * CGFloat(i + 1) - CGFloat(i) * 2, width: side, height: side)
            view.addSubview(btn)
        }
        mi.view = view
        return mi
    }

    private func action(_ title: String, _ sel: Selector, key: String = "") -> NSMenuItem {
        let it = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        it.target = self
        return it
    }

    private func silenceTitle() -> String {
        if let until = store.profile.silenceUntil, until > Date() {
            let f = DateFormatter(); f.dateFormat = "HH:mm"
            return "Тишина до \(f.string(from: until))"
        }
        return Silence.isMicInUse() ? "Тишина (идёт созвон)" : "Тишина"
    }

    // MARK: действия

    @objc func speakCurrent() { if let i = current { Speaker.shared.say(i.en, force: true) } }
    @objc func speakSlow() { if let i = current { Speaker.shared.say(i.en, slow: true, force: true) } }
    @objc func speakExample() { if let i = current, !i.example.isEmpty { Speaker.shared.say(i.example, force: true) } }

    @objc func knowCurrent() {
        if let i = current { tutor.record(itemId: i.id, correct: true); store.save() }
        rotate(force: true)
    }

    @objc func masterCurrent() {
        if let i = current { tutor.markKnown(i.id); store.save() }
        rotate(force: true)
    }

    @objc func forgotCurrent() {
        if let i = current { tutor.record(itemId: i.id, correct: false); store.save() }
        rotate(force: true)
    }

    private func builder() -> QuizBuilder {
        var b = QuizBuilder(store: store)
        let silent = Silence.isSilentNow()
        b.speakingEnabled = !silent && Whisper.isReady && AVCaptureDevice.authorizationStatus(for: .audio) != .denied
        b.listeningEnabled = !silent
        return b
    }

    @objc func quickQuiz() {
        let b = builder()
        openQuiz(QuizModel(store: store, title: "Тест по пройденному", mode: .quiz(b.quiz(scope: .learned, count: 8, adaptive: true))))
    }

    @objc func wordOrderQuiz() {
        let b = builder()
        let model = QuizModel(store: store, title: "Порядок слов", mode: .quiz(b.wordOrderQuiz()))
        model.emptyText = b.wordOrderEmptyText()
        openQuiz(model)
    }

    @objc func topicQuiz(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        let b = builder()
        let title = "Тема: \(store.topics[key] ?? key)"
        openQuiz(QuizModel(store: store, title: title, mode: .quiz(b.quiz(scope: .topic(key), count: 8))))
    }

    @objc func startLevelTest() {
        let model = QuizModel(store: store, title: "Определяем уровень", mode: .level(LevelTest(items: store.items)))
        model.onFinish = { [weak self] _ in self?.rotate(force: true) }
        openQuiz(model)
    }

    @objc func toggleSet(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        if store.profile.enabledSets.contains(key) {
            if store.profile.enabledSets.count > 1 { store.profile.enabledSets.remove(key) }
        } else {
            store.profile.enabledSets.insert(key)
        }
        store.save()
        rotate(force: true)
    }

    @objc func toggleTranslation() {
        store.profile.showTranslationInBar.toggle()
        store.save()
        updateTitle()
    }

    @objc func setRotation(_ sender: NSMenuItem) {
        store.profile.rotationMinutes = sender.tag
        store.save()
        scheduleTimer()
    }

    @objc func silenceHour() { setSilence(Date().addingTimeInterval(3600)) }
    @objc func silenceTomorrow() {
        let cal = Calendar.current
        let tomorrow = cal.date(bySettingHour: 9, minute: 0, second: 0, of: cal.date(byAdding: .day, value: 1, to: Date())!)!
        setSilence(tomorrow)
    }
    @objc func silenceOff() { setSilence(nil) }

    private func setSilence(_ until: Date?) {
        store.profile.silenceUntil = until
        Silence.manualUntil = until
        store.save()
        updateTitle()
    }

    @objc func refillNow() { refill(force: true) }

    // Ключ Anthropic API: с ним ИИ работает без локального claude
    @objc func editAPIKey() {
        let a = NSAlert()
        a.messageText = "Ключ Claude API"
        a.informativeText = "Ключ из console.anthropic.com. С\u{00A0}ним разбор, пояснения и\u{00A0}пополнение работают без программы claude. Пустое поле удаляет ключ."
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.placeholderString = Claude.apiKey == nil ? "sk-ant-…" : "Ключ задан — введите новый"
        a.accessoryView = field
        a.addButton(withTitle: "Сохранить")
        a.addButton(withTitle: "Отмена")
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return }
        try? Claude.setAPIKey(field.stringValue)
    }

    // Фоновое пополнение, когда новых элементов мало
    func refillIfNeeded() {
        if tutor.fresh().count < 10 { refill(force: false) }
    }

    private func refill(force: Bool) {
        guard !generating, Claude.isAvailable else { return }
        let key = "lastRefill"
        if !force, let last = UserDefaults.standard.object(forKey: key) as? Date, Date().timeIntervalSince(last) < 6 * 3600 { return }
        UserDefaults.standard.set(Date(), forKey: key)
        generating = true
        let level = store.profile.level ?? .b1
        let topic = store.profile.enabledSets.randomElement() ?? "calls"
        let avoid = store.items.map(\.en)
        Task {
            let new = await ContentGenerator.generate(level: level, topic: topic, avoid: avoid)
            store.add(new)
            store.save()
            NeuralVoice.enqueue(new.map(\.en))
            generating = false
        }
    }

    @objc func downloadModel() {
        guard !downloading else { return }
        downloading = true
        Task {
            let ok = await Whisper.downloadModel()
            downloading = false
            if !ok {
                let a = NSAlert()
                a.messageText = "Не удалось скачать модель речи"
                a.informativeText = "Проверьте интернет и попробуйте снова."
                a.runModal()
            }
        }
    }

    // MARK: материалы и видео

    var libraryWindow: NSWindow?
    lazy var library: LibraryModel = {
        let m = LibraryModel(store: store)
        m.onChange = { [weak self] in self?.rotate(force: false) }
        m.onQuiz = { [weak self] key in
            guard let self else { return }
            let title = "Набор: \(self.store.topics[key] ?? key)"
            self.openQuiz(QuizModel(store: self.store, title: title, mode: .quiz(self.builder().quiz(scope: .topic(key), count: 10))))
        }
        m.onRuleQuiz = { [weak self] ruleId in self?.ruleQuiz(ruleId) }
        m.onPlay = { [weak self] src in
            guard let self else { return }
            _ = Player.shared.playNext(from: [src])
        }
        return m
    }()

    // MARK: тренер и цель

    private func addCoachItems(to menu: NSMenu) {
        let coach = Coach(store: store)
        let goals = coach.activeGoals()
        let goalItem: NSMenuItem
        let goalMenu = NSMenu()
        if goals.isEmpty {
            goalItem = NSMenuItem(title: "Поставить цель на неделю", action: nil, keyEquivalent: "")
        } else {
            let p = coach.activeGoal().map { Int(coach.goalProgress($0) * 100) } ?? 0
            goalItem = NSMenuItem(title: goals.count == 1 ? "Цель: \(short(goals[0].title, 24)) — \(p)%" : "Цели (\(goals.count)) — \(p)%", action: nil, keyEquivalent: "")
            for g in goals {
                let it = action("Завершить: \(g.title) — \(Int(coach.goalProgress(g) * 100))%", #selector(endGoal(_:)))
                it.representedObject = g.id
                goalMenu.addItem(it)
            }
            goalMenu.addItem(.separator())
        }
        if goals.count < Store.maxGoals || !goals.isEmpty {
            goalMenu.addItem(disabled(goals.isEmpty ? "Выбрать:" : "Добавить или заменить:"))
        }
        for (key, title) in store.profile.customSets.sorted(by: { $0.value < $1.value }) {
            let it = action("Набор: \(title)", #selector(setGoal(_:)))
            it.representedObject = "set\t" + key
            goalMenu.addItem(it)
        }
        for r in store.rules {
            let it = action("Правило: \(r.title)", #selector(setGoal(_:)))
            it.representedObject = "rule\t" + r.id
            goalMenu.addItem(it)
        }
        if store.profile.customSets.isEmpty && store.rules.isEmpty {
            goalMenu.addItem(disabled("Сначала добавьте материалы или правила"))
        }
        goalItem.submenu = goalMenu
        menu.addItem(goalItem)

        // Разбор и статистика — в подменю, чтобы меню оставалось коротким
        let n = coach.answersSinceReview, need = Coach.reviewThreshold
        let coachItem = NSMenuItem(title: n >= need ? "Тренер: \(n) из \(need) ✓" : "Тренер: \(n) из \(need) до разбора", action: nil, keyEquivalent: "")
        let coachMenu = NSMenu()
        let text = store.plan.map { $0.summary } ?? coach.insight()
        for line in wrap(text, width: 44) { coachMenu.addItem(disabled(line)) }
        if let w = store.plan?.writing {
            coachMenu.addItem(.separator())
            coachMenu.addItem(disabled("Ваш английский в переписке:"))
            for line in wrap(w, width: 44) { coachMenu.addItem(disabled(line)) }
        }
        coachMenu.addItem(.separator())
        let today = store.day(Date())
        coachMenu.addItem(disabled("Сегодня: ответов \(today["answers"] ?? 0), верно \(today["correct"] ?? 0)"))
        coachMenu.addItem(disabled("Карточек \(today["cards"] ?? 0), видео \(today["videos"] ?? 0)"))
        coachMenu.addItem(disabled(n > need ? "+\(n - need) сверх нормы — разбор будет точнее" : "Разбор ночью в 3:00"))
        coachMenu.addItem(action(reviewing ? "Тренер разбирает ваши ответы…" : "Разбор сейчас", #selector(reviewNow)))
        coachItem.submenu = coachMenu
        menu.addItem(coachItem)
        menu.addItem(.separator())
    }

    private func short(_ s: String, _ n: Int) -> String { s.count > n ? String(s.prefix(n - 1)).trimmingCharacters(in: .whitespaces) + "…" : s }

    // Меню не растягивается: длинные пункты укорачиваются, полный текст — во всплывающей подсказке
    private func limitWidth(_ menu: NSMenu, max n: Int = 46) {
        for it in menu.items {
            if it.view == nil, it.title.count > n {
                it.toolTip = it.title
                it.title = short(it.title, n)
            }
            if let sub = it.submenu { limitWidth(sub, max: n) }
        }
    }

    private func disabled(_ t: String) -> NSMenuItem {
        let it = NSMenuItem(title: t, action: nil, keyEquivalent: "")
        it.isEnabled = false
        return it
    }

    private func wrap(_ s: String, width: Int) -> [String] {
        var lines: [String] = [], cur = ""
        for w in s.split(separator: " ") {
            if cur.count + w.count + 1 > width, !cur.isEmpty { lines.append(cur); cur = "" }
            cur += (cur.isEmpty ? "" : " ") + w
        }
        if !cur.isEmpty { lines.append(cur) }
        return lines
    }

    @objc func setGoal(_ sender: NSMenuItem) {
        guard let parts = (sender.representedObject as? String)?.split(separator: "\t").map(String.init), parts.count == 2 else { return }
        let g = parts[0] == "set"
            ? Goal(title: store.profile.customSets[parts[1]] ?? "Цель", topics: [parts[1]], rules: [])
            : Goal(title: store.rules.first { $0.id == parts[1] }?.title ?? "Правило", topics: [], rules: [parts[1]])
        let coach = Coach(store: store)
        let current = coach.activeGoals()
        if current.isEmpty {
            store.addGoal(g, replace: false)
        } else {
            // Подтверждение: что уже есть, и совет брать связанные цели
            let a = NSAlert()
            a.messageText = "Уже есть цель"
            let list = current.map { "• \($0.title) — \(Int(coach.goalProgress($0) * 100))%" }.joined(separator: "\n")
            let unrelated = current.contains { !coach.related($0, g) }
            a.informativeText = list + "\n\nПрогресс прошлых целей сохранится.\n" + (unrelated
                ? "Новая цель не похожа на текущие: 60% тестов поделятся между ними, и каждая будет качаться медленнее. Лучше брать связанные темы."
                : "Цели похожи — их можно качать вместе.")
            if current.count < Store.maxGoals { a.addButton(withTitle: "Добавить второй целью") }
            a.addButton(withTitle: "Заменить")
            a.addButton(withTitle: "Отмена")
            NSApp.activate(ignoringOtherApps: true)
            let r = a.runModal()
            let addIdx: NSApplication.ModalResponse = current.count < Store.maxGoals ? .alertFirstButtonReturn : NSApplication.ModalResponse(rawValue: -1)
            let replaceIdx: NSApplication.ModalResponse = current.count < Store.maxGoals ? .alertSecondButtonReturn : .alertFirstButtonReturn
            if r == addIdx { store.addGoal(g, replace: false) }
            else if r == replaceIdx { store.addGoal(g, replace: true) }
            else { return }
        }
        store.save()
        rotate(force: true)
    }

    @objc func endGoal(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        store.endGoal(id)
        store.save()
    }

    @objc func reviewNow() { runReview() }

    // Фоном дописываем перевод и разбор к упражнениям и фразам, пачками
    func explainMissing() {
        guard !explaining, !reviewing, Claude.isAvailable, !Silence.isSilent(store.profile) else { return }
        let last = UserDefaults.standard.object(forKey: "lastExplainEmpty") as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 3600 else { return }
        explaining = true
        Task {
            let n = await Explainer.step(store)
            if n > 0 { store.save() } else { UserDefaults.standard.set(Date(), forKey: "lastExplainEmpty") }
            explaining = false
        }
    }

    func reviewIfNeeded() {
        // Неудачную попытку повторяем не чаще раза в 2 часа
        let last = UserDefaults.standard.object(forKey: "lastReviewTry") as? Date ?? .distantPast
        if Coach(store: store).needsReview(), Date().timeIntervalSince(last) > 7200 { runReview() }
    }

    private func runReview() {
        guard !reviewing, Claude.isAvailable else { return }
        reviewing = true
        UserDefaults.standard.set(Date(), forKey: "lastReviewTry")
        Task {
            if await Coach(store: store).review() {
                store.save()
                NeuralVoice.enqueue(store.items.filter { store.topics[$0.topic] == "Фокус от тренера" }.map(\.en))
            }
            reviewing = false
        }
    }

    @objc func openLibrary() { showLibrary(tab: 0) }
    @objc func openRules() { showLibrary(tab: 2) }

    @objc func rulesQuizMenu() { ruleQuiz(nil) }

    func ruleQuiz(_ ruleId: String?) {
        let qs = builder().grammarQuiz(ruleId: ruleId, count: 10)
        guard !qs.isEmpty else { openRules(); return }
        let title = ruleId.flatMap { id in store.rules.first { $0.id == id }?.title } ?? "Тест по правилам"
        openQuiz(QuizModel(store: store, title: title, mode: .quiz(qs)))
    }
    @objc func openVideos() { showLibrary(tab: 1) }

    private func showLibrary(tab: Int) {
        if libraryWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 560),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = "EnglishBar"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: LibraryView(model: library, initialTab: tab))
            w.center()
            libraryWindow = w
        } else {
            libraryWindow?.contentView = NSHostingView(rootView: LibraryView(model: library, initialTab: tab))
        }
        NSApp.activate(ignoringOtherApps: true)
        libraryWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func togglePlayer() { Player.shared.toggleVisible() }
    @objc func nextVideo() {
        store.bump("videos"); store.save()
        Player.shared.setAudioOnly(false)
        if !Player.shared.playNext(from: store.profile.sources) { openVideos() }
    }
    @objc func nextAudio() {
        store.bump("videos"); store.save()
        Player.shared.setAudioOnly(true)
        if !Player.shared.playNext(from: store.profile.sources) { openVideos() }
    }
    @objc func openVideo() { Player.shared.openInBrowser() }
    var youtubeLoggedIn = false
    @objc func loginYouTube() {
        Player.shared.importFromChrome { [weak self] count in
            Player.shared.checkLogin { ok in
                self?.youtubeLoggedIn = ok
                let a = NSAlert()
                a.messageText = ok ? "Вход в YouTube выполнен" : "Не получилось взять вход из Chrome"
                a.informativeText = ok
                    ? "Взята сессия из Chrome (\(count) кук). Видео в мини-плеере — с вашим аккаунтом и без рекламы."
                    : "Откройте youtube.com в Chrome, войдите в аккаунт и попробуйте снова."
                NSApp.activate(ignoringOtherApps: true)
                a.runModal()
            }
        }
    }
    @objc func phrasesFromVideo() {
        guard let v = Player.shared.current else { return }
        showLibrary(tab: 0)
        library.buildFromVideo(id: v.id, title: v.title)
    }
    @objc func stopVideo() { Player.shared.stop() }
    @objc func playVideo(_ sender: NSMenuItem) {
        store.bump("videos"); store.save()
        guard let raw = sender.representedObject as? String else { return }
        let parts = raw.split(separator: "\t", maxSplits: 1).map(String.init)
        Player.shared.play(YouTube.Video(id: parts[0], title: parts.count > 1 ? parts[1] : ""))
    }

    // Новые ролики закреплённых каналов — раз за запуск
    func refreshSources() {
        let srcs = store.profile.sources
        Task {
            for src in srcs {
                guard let r = await YouTube.resolve(src.url), let i = store.profile.sources.firstIndex(where: { $0.url == src.url }) else { continue }
                store.profile.sources[i].videos = r.videos
                store.profile.sources[i].updated = Date()
            }
            store.save()
        }
    }

    @objc func quit() {
        NeuralVoice.shutdown()
        NSApp.terminate(nil)
    }

    // Озвучить заранее: сначала текущая фраза и свой уровень
    func prefetchVoice() {
        let idx: (Level) -> Int = { Level.allCases.firstIndex(of: $0)! }
        let mine = idx(store.profile.level ?? .b1)
        let sorted = store.items.sorted { abs(idx($0.level) - mine) < abs(idx($1.level) - mine) }
        NeuralVoice.enqueue((current.map { [$0.en] } ?? []) + sorted.map(\.en) + sorted.map(\.example).filter { !$0.isEmpty })
    }

    @objc func selectVoice(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        store.profile.voice = id
        store.save()
        NeuralVoice.select(id)
        if let i = current { Speaker.shared.say(i.en, force: true) }
        prefetchVoice()
    }

    // MARK: окно теста

    func openQuiz(_ model: QuizModel) {
        quizWindow?.close()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 600),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.contentView = NSHostingView(rootView: QuizView(model: model) { [weak window] in window?.close() })
        window.center()
        quizWindow = window
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
            MainActor.assumeIsolated { model.stopRecording() }
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}

extension NSFont {
    func withTraits(_ traits: NSFontDescriptor.SymbolicTraits) -> NSFont {
        NSFont(descriptor: fontDescriptor.withSymbolicTraits(traits), size: pointSize) ?? self
    }
}

@main
enum Main {
    static func main() {
        // Отладка: отрисовать окно теста в PNG без запуска приложения
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
            MainActor.assumeIsolated { snapshot(to: CommandLine.arguments[i + 1]) }
            return
        }
        // Отладка: проверить разбор ссылки YouTube и материала без интерфейса
        if let i = CommandLine.arguments.firstIndex(of: "--resolve"), i + 1 < CommandLine.arguments.count {
            let sem = DispatchSemaphore(value: 0)
            Task.detached {
                let r = await YouTube.resolve(CommandLine.arguments[i + 1])
                print(r.map { "\($0.title): \($0.videos.count) — \($0.videos.first?.title ?? "")" } ?? "nil")
                sem.signal()
            }
            sem.wait(); return
        }
        if let i = CommandLine.arguments.firstIndex(of: "--video"), i + 1 < CommandLine.arguments.count {
            let sem = DispatchSemaphore(value: 0)
            Task.detached {
                guard let t = await SubtitleFetcher.transcript(videoID: CommandLine.arguments[i + 1]) else { print("нет субтитров"); sem.signal(); return }
                print("субтитры: \(t.count) симв.")
                let raw = try? await Claude.ask(Subtitles.prompt(title: "test", transcript: t, level: .b1), timeout: 240)
                for it in raw.map({ Materials.parse($0, setKey: "v") }) ?? [] { print("[\(it.level.title)] \(it.en) — \(it.ru)") }
                sem.signal()
            }
            sem.wait(); return
        }
        if let i = CommandLine.arguments.firstIndex(of: "--grammar"), i + 1 < CommandLine.arguments.count {
            let sem = DispatchSemaphore(value: 0)
            Task.detached {
                let r = await Grammar.build(text: "", images: [URL(fileURLWithPath: CommandLine.arguments[i + 1])], level: .b1)
                for rule in r.rules { print("ПРАВИЛО: \(rule.title) — \(rule.summary)") }
                for d in r.drills.prefix(6) { print("  • \(d.prompt)  [\(d.options.joined(separator: " / "))] → \(d.answer)") }
                print("упражнений: \(r.drills.count)")
                sem.signal()
            }
            sem.wait(); return
        }
        if let i = CommandLine.arguments.firstIndex(of: "--materials"), i + 1 < CommandLine.arguments.count {
            let sem = DispatchSemaphore(value: 0)
            Task.detached {
                let items = await Materials.build(text: CommandLine.arguments[i + 1], level: .b1, setKey: "test")
                for it in items { print("\(it.kind.rawValue) [\(it.level.title)] \(it.en) — \(it.ru)") }
                sem.signal()
            }
            sem.wait(); return
        }
        if CommandLine.arguments.contains("--yt-login-test") {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            MainActor.assumeIsolated {
                Player.shared.importFromChrome { n in
                    Player.shared.checkLogin { ok in print("кук: \(n), вход: \(ok)"); exit(ok ? 0 : 1) }
                }
            }
            app.run()
            return
        }
        if let i = CommandLine.arguments.firstIndex(of: "--player-snapshot"), i + 2 < CommandLine.arguments.count {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            let id = CommandLine.arguments[i + 1], out = CommandLine.arguments[i + 2]
            MainActor.assumeIsolated {
                Player.shared.play(YouTube.Video(id: id, title: "test"))
                DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
                    Player.shared.snapshot(to: out) { exit(0) }
                }
            }
            app.run()
            return
        }
        let app = NSApplication.shared
        let controller = AppController()
        app.delegate = controller
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(controller) { app.run() }
    }

    @MainActor static func snapshot(to dir: String) {
        AppController().registerFonts()
        let store = Store(url: FileManager.default.temporaryDirectory.appendingPathComponent("eb-snap/store.json"))
        let b = QuizBuilder(store: store)
        let item = store.items.first { $0.en.hasPrefix("Sorry to interrupt") }!
        let en = "Let's circle back to that.", ru = "Давайте вернёмся к этому позже."
        let card = BarCardView(frame: NSRect(x: 0, y: 0, width: BarCardView.width(en: en, ru: ru) + 40, height: 24))
        card.dimmed = false
        card.show(en: en, ru: ru)
        card.layout()
        for side in [false, true] {
            try? card.renderPNG(ru: side)?.write(to: URL(fileURLWithPath: "\(dir)/card-\(side ? "ru" : "en").png"))
        }
        for kind in [QuestionKind.listening, .build, .speaking, .meaning] {
            let m = QuizModel(store: store, title: "Тест по пройденному", mode: .quiz([b.question(kind, for: item)]))
            m.total = 8
            if kind == .meaning { m.choose(m.question!.options.first { $0 != item.ru }!) }
            let r = ImageRenderer(content: QuizView(model: m) {})
            r.scale = 2
            if let img = r.nsImage, let tiff = img.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: "\(dir)/\(kind.rawValue).png"))
            }
        }
        // Упражнение на правило из настоящей базы: до ответа и после (перевод и «как построено»)
        let real = Store()
        if let d = real.drills.first(where: { $0.ru != nil && $0.how != nil && !$0.prompt.contains("«") }) {
            for answered in [false, true] {
                let q = QuizBuilder(store: real).grammarQuestion(d)
                let m = QuizModel(store: Store(url: FileManager.default.temporaryDirectory.appendingPathComponent("eb-snap/g.json")), title: "Правила", mode: .quiz([q]))
                m.total = 10
                if answered { m.choose(q.answer) }
                let r = ImageRenderer(content: QuizView(model: m) {})
                r.scale = 2
                if let img = r.nsImage, let tiff = img.tiffRepresentation,
                   let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: "\(dir)/grammar\(answered ? "-done" : "").png"))
                }
            }
        }
    }
}

