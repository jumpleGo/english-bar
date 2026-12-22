import ActivityKit
import BackgroundTasks
import SwiftUI
import AVFoundation
import WidgetKit
import EnglishBarCore

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()
    @Published var store = Shared.store()
    @Published var current: Item?
    @Published var flipped = false
    @Published var pendingQuiz = false

    var tutor: Tutor { Tutor(store: store) }

    func reload() {
        store = Shared.store()
        if current == nil {
            next()
        } else {
            WidgetCenter.shared.reloadAllTimelines()
        }
        Task { await IslandQuiz.endUnavailable(in: store) }
    }

    private var recent: [String] = []

    func next() {
        if let c = current { recent = Array((recent + [c.id]).suffix(15)) }
        let item = tutor.nextForBar(now: Date(), excluding: Set(recent))
        tutor.markShown(item, now: Date())
        current = item
        flipped = false
        save()
    }

    func know() {
        if let i = current { tutor.markKnown(i.id) }
        next()
    }

    func save() {
        objectWillChange.send()
        store.save()
        WidgetCenter.shared.reloadAllTimelines()
    }
}

// Озвучка с мака; системный запасной голос не включаем.
@MainActor
final class PhoneSpeaker {
    static let shared = PhoneSpeaker()
    private let synth = AVSpeechSynthesizer()
    private lazy var voice: AVSpeechSynthesisVoice? = {
        let en = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "en-US" || $0.language == "en-GB" }
        return en.first { $0.quality == .premium } ?? en.first { $0.quality == .enhanced } ?? AVSpeechSynthesisVoice(language: "en-US")
    }()

    private var player: AVAudioPlayer?

    private var attempt = UUID()

    func cancel(_ token: UUID? = nil) {
        guard token == nil || token == attempt else { return }
        attempt = UUID()
        synth.stopSpeaking(at: .immediate)
        player?.stop(); player = nil
    }

    @discardableResult
    func say(_ text: String, slow: Bool = false, completion: ((Bool) -> Void)? = nil) -> UUID {
        cancel()
        let token = attempt
        // После записи сессия остаётся в режиме measurement и выключенной — без явного возврата звук молчит
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [.duckOthers])
            try session.setActive(true)
        } catch {
            completion?(false)
            return token
        }
        if let url = PhoneVoice.file(text), play(try? AVAudioPlayer(contentsOf: url), slow: slow) {
            completion?(true)
            return token
        }
        // Без мака (автономный режим) — лучший системный голос, иначе молчали бы все фразы
        let code = Shared.defaults.string(forKey: "syncCode") ?? ""
        if code.count != 6 {
            let u = AVSpeechUtterance(string: text)
            u.voice = voice
            u.rate = slow ? 0.42 : AVSpeechUtteranceDefaultSpeechRate
            synth.speak(u)
            completion?(true)
            return token
        }
        // Нет в кеше — просим мак озвучить сейчас; системный робот-голос не включаем
        guard let ep = SyncClient.lastEndpoint else { completion?(false); return token }
        Task {
            let r = await HTTP.request(ep, path: "/voice", code: code, body: Data(text.utf8))
            guard self.attempt == token else { return }
            guard let r, r.status == 200, !r.body.isEmpty else { completion?(false); return }
            let ok = self.play(try? AVAudioPlayer(data: r.body), slow: slow)
            if ok { PhoneVoice.save(r.body, for: text) }
            completion?(ok)
        }
        return token
    }

    // Своя запись — послушать рядом с эталоном
    func playFile(_ url: URL) {
        cancel()
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.duckOthers])
        try? session.setActive(true)
        _ = play(try? AVAudioPlayer(contentsOf: url), slow: false)
    }

    private func play(_ p: AVAudioPlayer?, slow: Bool) -> Bool {
        guard let p else { return false }
        p.enableRate = true
        p.rate = slow ? 0.8 : 1.0
        guard p.prepareToPlay(), p.play() else { return false }
        player = p
        return true
    }
}

@main
struct EnglishBarPhoneApp: App {
    @StateObject private var state = AppState.shared
    @Environment(\.scenePhase) private var phase

    init() {
        Notifier.shared.setup()
        IslandSweeper.register()
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(state)
                .task {
                    // В режиме скриншотов системный запрос не нужен
                    if UserDefaults.standard.object(forKey: "shotTab") == nil { _ = await Notifier.shared.requestAccess() }
                    Notifier.shared.reschedule()
                }
        }
        .onChange(of: phase) { _, p in
            // Уходя из приложения, оставляем мини-тест в Dynamic Island
            if p == .inactive {
                Task {
                    await IslandQuiz.sweep()
                    if !Activity<IslandQuizAttributes>.activities.isEmpty {
                        await IslandQuiz.endUnavailable(in: Shared.store())
                    }
                    IslandQuiz.start()
                    IslandTicker.start()
                }
            }
            if p == .active {
                IslandTicker.stop()
                state.reload()
                Notifier.shared.reschedule()
            }
        }
    }
}

// Перевёртыш в свёрнутом острове, как карточка в строке меню мака.
// iOS не обновляет Live Activity по таймеру сама, а push на бесплатном аккаунте нет,
// поэтому в фоне держим беззвучный звук: пока он играет, приложение живо и меняет слово.
@MainActor
enum IslandTicker {
    // Слово держится 5 минут и всё это время переворачивается
    static let wordSeconds: TimeInterval = 5 * 60
    static let enSeconds: TimeInterval = 7
    static let ruSeconds: TimeInterval = 3.5
    private static var engine: AVAudioEngine?
    private static var timer: Timer?
    private static var item: Item?
    private static var since = Date.distantPast
    private static var flipped = false
    private static var recent: [String] = []

    static func start() {
        guard IslandQuiz.enabled, IslandQuiz.mode == .cards, timer == nil,
              !Activity<IslandQuizAttributes>.activities.isEmpty else { return }
        guard startSilence() else { return }
        tick()
    }

    static func stop() {
        timer?.invalidate(); timer = nil
        engine?.stop(); engine = nil
    }

    // Следующее слово тем же выбором, что на маке (nextForBar), но только короткое
    private static func nextItem() -> Item? {
        let store = Shared.store()
        let tutor = Tutor(store: store)
        var skip = Set(recent)
        for _ in 0..<40 {
            let it = tutor.nextForBar(now: Date(), excluding: skip)
            if IslandQuiz.isShort(it) {
                tutor.markShown(it, now: Date())
                store.save()
                return it
            }
            skip.insert(it.id)
        }
        return IslandQuiz.shortPool().randomElement()
    }

    private static func tick() {
        let now = Date()
        if item == nil || now.timeIntervalSince(since) >= wordSeconds {
            if let it = nextItem() {
                item = it; since = now; flipped = false
                recent = Array((recent + [it.id]).suffix(15))
            }
        } else {
            flipped.toggle()
        }
        guard let it = item else { stop(); return }
        let list = Activity<IslandQuizAttributes>.activities
        if list.isEmpty { stop(); return }
        let word = flipped ? it.ru : it.en, f = flipped
        Task {
            for a in list {
                // Меняем только слово в острове: тест на экране блокировки остаётся как есть
                var s = a.content.state
                s.mode = IslandQuiz.Mode.cards.rawValue
                s.word = word
                s.flipped = f
                await a.update(.init(state: s, staleDate: nil))
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: flipped ? ruSeconds : enSeconds, repeats: false) { _ in
            Task { @MainActor in tick() }
        }
    }

    // Беззвучная петля поверх чужой музыки, без значка «Сейчас играет»
    private static func startSilence() -> Bool {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, options: [.mixWithOthers])
        try? session.setActive(true)
        let e = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100) else { return false }
        buf.frameLength = buf.frameCapacity
        e.attach(player)
        e.connect(player, to: e.mainMixerNode, format: format)
        guard (try? e.start()) != nil else { return false }
        player.scheduleBuffer(buf, at: nil, options: .loops)
        player.play()
        engine = e
        return true
    }
}

// Фоновая проверка: убрать мини-тест через 2 минуты после последнего ответа
enum IslandSweeper {
    static let id = Shared.prefix + ".island"

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: nil) { task in
            Task {
                await IslandQuiz.sweep()
                // Остров ещё жив — проверим ещё раз позже
                if !Activity<IslandQuizAttributes>.activities.isEmpty { schedule() }
                task.setTaskCompleted(success: true)
            }
        }
        IslandQuiz.scheduleSweep = { schedule() }
    }

    static func schedule() {
        let r = BGAppRefreshTaskRequest(identifier: id)
        r.earliestBeginDate = Date().addingTimeInterval(IslandQuiz.idle + 5)
        try? BGTaskScheduler.shared.submit(r)
    }
}
