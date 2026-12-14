import AppKit
import AVFoundation
import CoreAudio
import CryptoKit
import EnglishBarCore

// Озвучка системным голосом
final class Speaker {
    static let shared = Speaker()
    private let synth = AVSpeechSynthesizer()

    private lazy var voice: AVSpeechSynthesisVoice? = {
        let en = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en-") }
        // Лучшее качество: premium → enhanced → любой en-US
        return en.first { $0.quality == .premium && $0.language == "en-US" }
            ?? en.first { $0.quality == .enhanced && $0.language == "en-US" }
            ?? en.first { $0.quality == .premium }
            ?? AVSpeechSynthesisVoice(language: "en-US")
    }()

    // Голос собеседника в диалоге: английский другого пола, иначе любой другой английский
    private lazy var partnerVoice: AVSpeechSynthesisVoice? = {
        guard let main = voice else { return nil }
        let en = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en-") && $0.identifier != main.identifier }
        let other = en.filter { $0.gender != main.gender && $0.gender != .unspecified }
        return other.first { $0.language == main.language && $0.quality != .default }
            ?? other.first { $0.language == main.language }
            ?? other.first
            ?? en.first { $0.language == main.language }
    }()

    private var player: AVAudioPlayer?
    private var lastRequest = UUID()

    // force — явное нажатие пользователя на динамик
    func say(_ text: String, slow: Bool = false, force: Bool = false) {
        if !force && Silence.isSilentNow() { return }
        synth.stopSpeaking(at: .immediate)
        player?.stop()
        let token = UUID()
        lastRequest = token
        if let url = NeuralVoice.cached(text) { play(url, slow: slow); return }
        // Нейроголос ещё не озвучил фразу — ждём его, системный голос только если Kokoro недоступен
        if NeuralVoice.isReady {
            NeuralVoice.request(text) { [weak self] url in
                guard let self, self.lastRequest == token, let url else { return }
                self.play(url, slow: slow)
            }
            return
        }
        // Диалог — реплики по очереди разными голосами, метки говорящих не читаем
        let lines = Dialogue.parse(text) ?? [Dialogue.Line(speaker: 0, text: text)]
        for line in lines {
            let u = AVSpeechUtterance(string: line.text)
            let alt = line.speaker % 2 == 1
            u.voice = alt ? (partnerVoice ?? voice) : voice
            // Второго голоса нет — отличаем собеседника высотой
            if alt && partnerVoice == nil { u.pitchMultiplier = 0.8 }
            u.rate = slow ? 0.38 : 0.48
            u.postUtteranceDelay = lines.count > 1 ? 0.25 : 0
            synth.speak(u)
        }
    }

    private func play(_ url: URL, slow: Bool) {
        guard let p = try? AVAudioPlayer(contentsOf: url) else { return }
        p.enableRate = true
        p.rate = slow ? 0.8 : 1.0
        player = p
        p.play()
    }
}

// Нейросетевой голос Kokoro: постоянный фоновый процесс с загруженной моделью, результат — в кеш
enum NeuralVoice {
    static var voice = "af_heart"

    // Голоса Kokoro: американский и британский акценты
    static let voices: [(id: String, title: String)] = [
        ("af_heart", "Хартт — американский, женский"),
        ("af_bella", "Белла — американский, женский"),
        ("am_michael", "Майкл — американский, мужской"),
        ("am_fenrir", "Фенрир — американский, мужской"),
        ("bf_emma", "Эмма — британский, женский"),
        ("bf_isabella", "Изабелла — британский, женский"),
        ("bm_george", "Джордж — британский, мужской"),
        ("bm_lewis", "Льюис — британский, мужской"),
    ]
    static var lang: String { voice.hasPrefix("b") ? "en-gb" : "en-us" }
    static var base: URL { Store.defaultURL.deletingLastPathComponent() }
    static var modelDir: URL { base.appendingPathComponent("kokoro") }
    static var cacheDir: URL { base.appendingPathComponent("voice-cache/\(voice)") }
    static let uv = ["/opt/homebrew/bin/uv", "\(NSHomeDirectory())/.local/bin/uv"].first { FileManager.default.isExecutableFile(atPath: $0) }

    static var isReady: Bool {
        uv != nil && FileManager.default.fileExists(atPath: modelDir.appendingPathComponent("kokoro-v1.0.onnx").path)
    }

    // parts — реплики диалога со своими голосами; пусто для обычной фразы
    private struct Part: Encodable { let text: String; let voice: String }
    private struct Job { let text: String; let out: URL; let voice: String; let lang: String; let parts: [Part] }
    private struct Wire: Encodable { let text: String; let out: String; let voice: String; let lang: String; let parts: [Part] }

    // Голос собеседника: тот же акцент, другой пол
    static func partner(of v: String) -> String {
        switch v.prefix(2) {
        case "af": return "am_michael"
        case "am": return "af_heart"
        case "bf": return "bm_george"
        default: return "bf_emma"
        }
    }

    private static var server: Process?
    private static var input: FileHandle?
    private static var serverReady = false
    private static var buffer = ""
    private static var urgent: [Job] = []
    private static var background: [Job] = []
    private static var inFlight: Job?
    private static var waiters: [String: [(URL?) -> Void]] = [:]

    static func file(_ text: String) -> URL {
        let digest = SHA256.hash(data: Data(Dialogue.cacheKey(text).utf8)).map { String(format: "%02x", $0) }.joined()
        return cacheDir.appendingPathComponent(String(digest.prefix(24)) + ".wav")
    }

    static func cached(_ text: String) -> URL? {
        let f = file(text)
        return FileManager.default.fileExists(atPath: f.path) ? f : nil
    }

    static func select(_ id: String) {
        voice = id
        background.removeAll()
    }

    private static func job(_ text: String) -> Job {
        let voices = [voice, partner(of: voice)]
        let parts = (Dialogue.parse(text) ?? []).map { Part(text: $0.text, voice: voices[$0.speaker % 2]) }
        return Job(text: text, out: file(text), voice: voice, lang: lang, parts: parts)
    }

    // Срочно: нужна прямо сейчас (вызывать с главного потока)
    static func request(_ text: String, done: @escaping (URL?) -> Void) {
        let j = job(text)
        waiters[j.out.path, default: []].append(done)
        if inFlight?.out != j.out && !urgent.contains(where: { $0.out == j.out }) { urgent.insert(j, at: 0) }
        pump()
    }

    // Фоном: озвучить заранее
    static func enqueue(_ texts: [String]) {
        guard isReady else { return }
        let known = Set(background.map(\.out))
        background += texts.filter { cached($0) == nil }.map(job).filter { !known.contains($0.out) }
        pump()
    }

    private static func pump() {
        guard isReady else { return }
        if server == nil { startServer(); return }
        guard serverReady, inFlight == nil else { return }
        var next: Job?
        while next == nil, !(urgent.isEmpty && background.isEmpty) {
            let j = urgent.isEmpty ? background.removeFirst() : urgent.removeFirst()
            if FileManager.default.fileExists(atPath: j.out.path) { finish(j.out.path, ok: true) } else { next = j }
        }
        guard let j = next else { return }
        inFlight = j
        try? FileManager.default.createDirectory(at: j.out.deletingLastPathComponent(), withIntermediateDirectories: true)
        let wire = Wire(text: j.text, out: j.out.path, voice: j.voice, lang: j.lang, parts: j.parts)
        if var data = try? JSONEncoder().encode(wire) {
            data.append(0x0A)
            input?.write(data)
        }
    }

    private static func finish(_ path: String, ok: Bool) {
        let url = ok ? URL(fileURLWithPath: path) : nil
        waiters.removeValue(forKey: path)?.forEach { $0(url) }
    }

    private static func startServer() {
        guard let uv, let script = Bundle.main.url(forResource: "kokoro_tts", withExtension: "py")
                ?? Bundle.module.url(forResource: "kokoro_tts", withExtension: "py") else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: uv)
        p.arguments = ["run", "-q", "--python", "3.12", "--with", "kokoro-onnx", "--with", "soundfile",
                       "python", script.path, modelDir.path]
        let inPipe = Pipe(), outPipe = Pipe()
        p.standardInput = inPipe
        p.standardOutput = outPipe
        p.standardError = FileHandle.nullDevice
        outPipe.fileHandleForReading.readabilityHandler = { h in
            let chunk = String(decoding: h.availableData, as: UTF8.self)
            DispatchQueue.main.async { handle(chunk) }
        }
        p.terminationHandler = { _ in
            DispatchQueue.main.async {
                // Сервер упал — сбрасываем ожидающих, следующий запрос поднимет его заново
                server = nil; input = nil; serverReady = false
                if let j = inFlight { finish(j.out.path, ok: false) }
                inFlight = nil
            }
        }
        do { try p.run() } catch { return }
        server = p
        input = inPipe.fileHandleForWriting
    }

    private static func handle(_ chunk: String) {
        buffer += chunk
        while let nl = buffer.firstIndex(of: "\n") {
            let line = String(buffer[..<nl])
            buffer.removeSubrange(...nl)
            if line == "ready" {
                serverReady = true
            } else if line.hasPrefix("ok ") || line.hasPrefix("err") {
                let path = line.hasPrefix("ok ") ? String(line.dropFirst(3)) : (inFlight?.out.path ?? "")
                finish(path, ok: line.hasPrefix("ok "))
                inFlight = nil
            }
        }
        pump()
    }

    static func shutdown() { server?.terminate() }
}

// Режим тишины: ручной или когда микрофон занят (созвон)
enum Silence {
    static var recording = false
    static var manualUntil: Date?

    static func isSilentNow() -> Bool {
        if let u = manualUntil, u > Date() { return true }
        return isMicInUse()
    }

    static func isMicInUse() -> Bool {
        if recording { return false }
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &device) == noErr else { return false }
        var running: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        addr.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &running) == noErr else { return false }
        return running != 0
    }

    static func isSilent(_ profile: Profile, now: Date = Date()) -> Bool {
        if let until = profile.silenceUntil, until > now { return true }
        return isMicInUse()
    }
}

// Запись голоса в WAV 16 кГц для whisper
final class Recorder: NSObject {
    private var recorder: AVAudioRecorder?
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("englishbar-answer.wav")

    static func requestAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    var isRecording: Bool { recorder != nil }

    func start() -> Bool {
        guard recorder == nil else { return false }
        let settings: [String: Int] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM), AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
        ]
        guard let r = try? AVAudioRecorder(url: url, settings: settings) else { return false }
        recorder = r
        Silence.recording = true
        return r.record()
    }

    func stop() {
        recorder?.stop()
        recorder = nil
        Silence.recording = false
    }
}

// Распознавание речи локальным whisper-cli
enum Whisper {
    static var modelURL: URL { Store.defaultURL.deletingLastPathComponent().appendingPathComponent("ggml-base.en.bin") }
    static let binary = ["/opt/homebrew/bin/whisper-cli", "/usr/local/bin/whisper-cli"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }

    static var isReady: Bool { binary != nil && FileManager.default.fileExists(atPath: modelURL.path) }

    static func transcribe(_ wav: URL) async -> String? {
        guard let bin = binary, isReady else { return nil }
        return await withCheckedContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: bin)
            p.arguments = ["-m", modelURL.path, "-f", wav.path, "-l", "en", "-nt", "-np"]
            let out = Pipe()
            p.standardOutput = out
            p.standardError = Pipe()
            p.terminationHandler = { _ in
                let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                cont.resume(returning: text.isEmpty ? nil : text)
            }
            do { try p.run() } catch { cont.resume(returning: nil); return }
            DispatchQueue.global().asyncAfter(deadline: .now() + 60) { if p.isRunning { p.terminate() } }
        }
    }

    // Скачивание модели (~140 МБ, бесплатно, с huggingface)
    static func downloadModel() async -> Bool {
        let src = URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.en.bin")!
        guard let (tmp, resp) = try? await URLSession.shared.download(from: src),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return false }
        try? FileManager.default.removeItem(at: modelURL)
        return (try? FileManager.default.moveItem(at: tmp, to: modelURL)) != nil
    }
}

// Английские субтитры ролика через yt-dlp
enum SubtitleFetcher {
    static let binary = ["\(NSHomeDirectory())/.local/bin/yt-dlp", "/opt/homebrew/bin/yt-dlp", "/usr/local/bin/yt-dlp"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }

    static var isAvailable: Bool { binary != nil }

    static func transcript(videoID: String) async -> String? {
        guard let bin = binary else { return nil }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eb-subs-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let ok: Bool = await withCheckedContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: bin)
            // Только оригинальные английские дорожки: переводные языки YouTube режет по лимиту
            p.arguments = ["-q", "--no-warnings", "--skip-download", "--write-subs", "--write-auto-subs",
                           "--sub-langs", "en,en-orig,en-US,en-GB", "--sub-format", "vtt",
                           "-o", dir.appendingPathComponent("%(id)s").path, "https://www.youtube.com/watch?v=\(videoID)"]
            p.standardOutput = Pipe()
            p.standardError = Pipe()
            p.terminationHandler = { _ in cont.resume(returning: true) }
            do { try p.run() } catch { cont.resume(returning: false); return }
            DispatchQueue.global().asyncAfter(deadline: .now() + 90) { if p.isRunning { p.terminate() } }
        }
        guard ok, let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return nil }
        // Ручные субтитры точнее автоматических: en.vtt раньше en-orig
        let vtts = files.filter { $0.pathExtension == "vtt" }.sorted { a, b in
            let rank: (URL) -> Int = { $0.lastPathComponent.contains(".en.") ? 0 : ($0.lastPathComponent.contains("orig") ? 2 : 1) }
            return rank(a) < rank(b)
        }
        for f in vtts {
            if let raw = try? String(contentsOf: f, encoding: .utf8) {
                let text = Subtitles.plainText(fromVTT: raw)
                if text.count > 80 { return text }
            }
        }
        return nil
    }
}

// Ролик для телефона (смотреть в полёте): yt-dlp, mp4 до 480p, кеш на маке
@MainActor
enum VideoFetcher {
    static var dir: URL { NeuralVoice.base.appendingPathComponent("video") }
    private static var running = Set<String>()
    // Последняя ошибка yt-dlp по ролику: отдаём её телефону один раз, следующее нажатие пробует снова
    private static var failed: [String: String] = [:]
    // JS-движок нужен yt-dlp для обычных mp4 с YouTube; у приложения из Finder нет PATH Homebrew
    private static let node = ["/opt/homebrew/bin/node", "/usr/local/bin/node", "/opt/homebrew/bin/deno"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }

    static func takeError(_ id: String) -> String? { failed.removeValue(forKey: id) }

    static func file(_ id: String) -> URL? {
        let f = dir.appendingPathComponent("\(id).mp4")
        return FileManager.default.fileExists(atPath: f.path) ? f : nil
    }

    // false — ролика пока нет (скачивание запущено или yt-dlp не найден)
    static func prepare(_ id: String) -> Bool {
        if file(id) != nil { return true }
        guard let bin = SubtitleFetcher.binary, !running.contains(id),
              id.range(of: "^[A-Za-z0-9_-]{6,20}$", options: .regularExpression) != nil else { return false }
        running.insert(id)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        // Готовый mp4 без склейки (ffmpeg не нужен); файл появляется под своим именем только целиком
        let js = node.map { ["--js-runtimes", ($0.hasSuffix("deno") ? "deno:" : "node:") + $0] } ?? []
        p.arguments = js + ["-q", "--no-warnings", "-f", "b[height<=480][ext=mp4]/b[ext=mp4]/b",
                       "-o", dir.appendingPathComponent("\(id).part.mp4").path, "https://www.youtube.com/watch?v=\(id)"]
        p.standardOutput = Pipe()
        let err = Pipe()
        p.standardError = err
        p.terminationHandler = { _ in
            let log = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            Task { @MainActor in
                let part = dir.appendingPathComponent("\(id).part.mp4")
                try? FileManager.default.moveItem(at: part, to: dir.appendingPathComponent("\(id).mp4"))
                if file(id) == nil {
                    let line = log.split(separator: "\n").last { $0.hasPrefix("ERROR") } ?? "yt-dlp не скачал ролик"
                    failed[id] = String(line.prefix(200))
                }
                running.remove(id)
            }
        }
        if (try? p.run()) == nil { running.remove(id) }
        return false
    }
}
