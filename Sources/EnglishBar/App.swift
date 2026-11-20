import AppKit
import AVFoundation
import SwiftUI
import EnglishBarCore

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let store = Store()
    var statusItem: NSStatusItem!
    var current: Item?
    var timer: Timer?
    var quizWindow: NSWindow?
    var generating = false
    var downloading = false

    var tutor: Tutor { Tutor(store: store) }

    func applicationDidFinishLaunching(_ note: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        rotate(force: true)
        scheduleTimer()
        Silence.manualUntil = store.profile.silenceUntil
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.onboardIfNeeded() }
        // Раз в 30 с: цвет строки после созвона и отложенный онбординг
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateTitle(); self?.onboardIfNeeded() }
        }
        refillIfNeeded()
    }

    // Тест уровня при первом запуске — но не посреди созвона
    func onboardIfNeeded() {
        guard store.profile.level == nil, quizWindow?.isVisible != true, !Silence.isSilentNow() else { return }
        startLevelTest()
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
        let item = tutor.nextForBar(now: Date())
        current = item
        tutor.markShown(item, now: Date())
        store.save()
        updateTitle()
        refillIfNeeded()
    }

    func updateTitle() {
        guard let item = current, let button = statusItem.button else { return }
        var text = item.en
        if store.profile.showTranslationInBar { text += "  ·  " + item.ru }
        if text.count > 60 { text = String(text.prefix(57)) + "…" }
        let silent = Silence.isSilent(store.profile)
        button.attributedTitle = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .regular),
            .foregroundColor: silent ? NSColor.tertiaryLabelColor : NSColor.labelColor,
        ])
        button.toolTip = "\(item.en)\n\(item.ru)\n\n\(item.example)"
    }

    // MARK: меню

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if let item = current {
            menu.addItem(headerItem(item))
            menu.addItem(action("Произнести", #selector(speakCurrent), key: "s"))
            menu.addItem(action("Знаю — следующую", #selector(knowCurrent), key: "k"))
            menu.addItem(action("Не помню — следующую", #selector(forgotCurrent), key: "n"))
            menu.addItem(.separator())
        }

        let learnedCount = tutor.learned().count
        menu.addItem(action("Пройти тест (пройденное: \(learnedCount))", #selector(quickQuiz), key: "t"))
        let topics = NSMenuItem(title: "Тест по теме", action: nil, keyEquivalent: "")
        let topicsMenu = NSMenu()
        for (key, title) in Content.topicTitles.sorted(by: { $0.value < $1.value }) {
            let it = action(title, #selector(topicQuiz(_:)))
            it.representedObject = key
            it.isEnabled = store.items.contains { $0.topic == key }
            topicsMenu.addItem(it)
        }
        topics.submenu = topicsMenu
        menu.addItem(topics)
        menu.addItem(.separator())

        let sets = NSMenuItem(title: "Что показывать", action: nil, keyEquivalent: "")
        let setsMenu = NSMenu()
        for (key, title) in Content.topicTitles.sorted(by: { $0.value < $1.value }) {
            let it = action(title, #selector(toggleSet(_:)))
            it.representedObject = key
            it.state = store.profile.enabledSets.contains(key) ? .on : .off
            setsMenu.addItem(it)
        }
        setsMenu.addItem(.separator())
        let tr = action("Перевод прямо в строке", #selector(toggleTranslation))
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

        let lvl = store.profile.level.map { " (сейчас \($0.title))" } ?? ""
        menu.addItem(action("Тест уровня\(lvl)", #selector(startLevelTest)))
        menu.addItem(action(generating ? "Пополняю фразы…" : "Пополнить фразы (Claude)", #selector(refillNow)))
        if !Whisper.isReady {
            menu.addItem(action(downloading ? "Скачиваю модель речи…" : "Скачать модель речи (140\u{00A0}МБ)", #selector(downloadModel)))
        }
        menu.addItem(.separator())
        menu.addItem(action("Выход", #selector(quit), key: "q"))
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
        let view = NSView(frame: NSRect(x: 0, y: 0, width: max(size.width, 220) + 28, height: size.height + 12))
        label.frame = NSRect(x: 14, y: 6, width: size.width, height: size.height)
        view.addSubview(label)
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

    @objc func knowCurrent() {
        if let i = current { tutor.record(itemId: i.id, correct: true); store.save() }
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
        openQuiz(QuizModel(store: store, title: "Тест по пройденному", mode: .quiz(b.quiz(scope: .learned, count: 8))))
    }

    @objc func topicQuiz(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        let b = builder()
        let title = "Тема: \(Content.topicTitles[key] ?? key)"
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

    @objc func quit() { NSApp.terminate(nil) }

    // MARK: окно теста

    func openQuiz(_ model: QuizModel) {
        quizWindow?.close()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 480),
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
        let app = NSApplication.shared
        let controller = AppController()
        app.delegate = controller
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(controller) { app.run() }
    }

    @MainActor static func snapshot(to dir: String) {
        let store = Store(url: FileManager.default.temporaryDirectory.appendingPathComponent("eb-snap/store.json"))
        let b = QuizBuilder(store: store)
        let item = store.items.first { $0.en.hasPrefix("Sorry to interrupt") }!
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
    }
}
