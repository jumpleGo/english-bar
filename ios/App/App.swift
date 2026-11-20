import ActivityKit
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
        if current == nil { next() }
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

// Озвучка на iPhone — системный голос лучшего доступного качества
final class PhoneSpeaker {
    static let shared = PhoneSpeaker()
    private let synth = AVSpeechSynthesizer()
    private lazy var voice: AVSpeechSynthesisVoice? = {
        let en = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "en-US" || $0.language == "en-GB" }
        return en.first { $0.quality == .premium } ?? en.first { $0.quality == .enhanced } ?? AVSpeechSynthesisVoice(language: "en-US")
    }()

    private var player: AVAudioPlayer?

    func say(_ text: String, slow: Bool = false) {
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.duckOthers])
        synth.stopSpeaking(at: .immediate)
        player?.stop()
        pending = nil
        // Голос с мака (Kokoro), если уже скачан; иначе системный
        if let url = PhoneVoice.file(text), let p = try? AVAudioPlayer(contentsOf: url) {
            p.enableRate = true
            p.rate = slow ? 0.8 : 1.0
            player = p
            p.play()
            return
        }
        // Нет в кеше — просим мак озвучить сейчас; системный робот-голос не включаем
        guard let ep = SyncClient.lastEndpoint else { return }
        let code = Shared.defaults.string(forKey: "syncCode") ?? ""
        let wanted = text
        pending = wanted
        Task {
            guard let r = await HTTP.request(ep, path: "/voice", code: code, body: Data(wanted.utf8)), r.status == 200, !r.body.isEmpty else { return }
            PhoneVoice.save(r.body, for: wanted)
            await MainActor.run { if self.pending == wanted { self.say(wanted, slow: slow) } }
        }
    }

    private var pending: String?
}

@main
struct EnglishBarPhoneApp: App {
    @StateObject private var state = AppState.shared
    @Environment(\.scenePhase) private var phase

    init() { Notifier.shared.setup() }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(state)
                .task {
                    _ = await Notifier.shared.requestAccess()
                    Notifier.shared.reschedule()
                }
        }
        .onChange(of: phase) { _, p in
            // Уходя из приложения, оставляем мини-тест в Dynamic Island
            if p == .inactive { IslandQuiz.start() }
            // Свернули — раскрываем остров с вариантами; фоновая задача не даёт iOS усыпить приложение раньше
            if p == .background, !Activity<IslandQuizAttributes>.activities.isEmpty {
                var bg = UIBackgroundTaskIdentifier.invalid
                bg = UIApplication.shared.beginBackgroundTask { UIApplication.shared.endBackgroundTask(bg) }
                Task {
                    try? await Task.sleep(for: .seconds(1.2))
                    await IslandQuiz.popUp()
                    try? await Task.sleep(for: .seconds(1))
                    UIApplication.shared.endBackgroundTask(bg)
                }
            }
            if p == .active {
                state.reload()
                Notifier.shared.reschedule()
            }
        }
    }
}
