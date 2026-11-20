import AppKit
import AVFoundation
import CoreAudio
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

    // force — явное нажатие пользователя на динамик
    func say(_ text: String, slow: Bool = false, force: Bool = false) {
        if !force && Silence.isSilentNow() { return }
        synth.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: text)
        u.voice = voice
        u.rate = slow ? 0.38 : 0.48
        synth.speak(u)
    }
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
