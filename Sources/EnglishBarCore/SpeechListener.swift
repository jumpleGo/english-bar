#if os(iOS)
import AVFoundation
import Foundation
import Speech

// Запись с микрофона и распознавание Apple прямо на телефоне, без сети
@MainActor
public final class SpeechListener: ObservableObject {
    @Published public private(set) var listening = false
    @Published public private(set) var partial = ""

    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var last: SFSpeechRecognitionResult?
    private var finished: CheckedContinuation<[HeardWord], Never>?
    private var fallback: Task<Void, Never>?
    // Распознавание оборвалось ошибкой до «Стоп»
    private var failed = false

    public init() {}

    // Есть ли офлайн-распознавание для языка на этом устройстве
    nonisolated public static func available(locale: String) -> Bool {
        guard let r = SFSpeechRecognizer(locale: Locale(identifier: locale)) else { return false }
        return r.supportsOnDeviceRecognition
    }

    nonisolated public static func authorized() -> Bool {
        SFSpeechRecognizer.authorizationStatus() == .authorized
            && AVAudioApplication.shared.recordPermission == .granted
    }

    nonisolated public static func requestAccess() async -> Bool {
        let speech = await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        guard speech else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }

    @discardableResult
    public func start(locale: String) -> Bool {
        guard !listening, let r = SFSpeechRecognizer(locale: Locale(identifier: locale)), r.isAvailable else { return false }
        recognizer = r
        last = nil
        failed = false
        partial = ""
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch { return false }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.requiresOnDeviceRecognition = true
        req.shouldReportPartialResults = true
        request = req
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buf, _ in req.append(buf) }
        engine.prepare()
        do { try engine.start() } catch { input.removeTap(onBus: 0); return false }
        task = r.recognitionTask(with: req) { [weak self] result, error in
            Task { @MainActor in
                guard let self else { return }
                if let result {
                    self.last = result
                    self.partial = result.bestTranscription.formattedString
                }
                if error != nil || result?.isFinal == true {
                    if self.finished == nil { self.failed = true; self.stopAudio() } else { self.complete() }
                }
            }
        }
        listening = true
        return true
    }

    // Остановка: ждём финальный результат с уверенностью по словам
    public func stop() async -> [HeardWord] {
        guard listening else { return [] }
        stopAudio()
        request?.endAudio()
        return await withCheckedContinuation { c in
            finished = c
            // Уже закончилось ошибкой или финалом — отдаём сразу
            if failed { complete(); return }
            // Страховка: если финала нет за 3 секунды — берём что есть
            fallback = Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled { self.complete() }
            }
        }
    }

    public func cancel() {
        guard listening || finished != nil else { return }
        stopAudio()
        task?.cancel()
        fallback?.cancel()
        task = nil; request = nil; last = nil
        listening = false
        finished?.resume(returning: [])
        finished = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func stopAudio() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
    }

    private func complete() {
        guard let c = finished else { return }
        finished = nil
        fallback?.cancel()
        fallback = nil
        listening = false
        task = nil
        request = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        let segs = last?.bestTranscription.segments ?? []
        // У промежуточных результатов уверенность 0 — считаем такие слова уверенными наполовину
        c.resume(returning: segs.map { HeardWord(text: $0.substring, confidence: $0.confidence > 0 ? $0.confidence : 0.5) })
    }
}
#endif
