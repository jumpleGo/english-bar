import AVFoundation
import Foundation
import EnglishBarCore

// Модель произношения в приложении: загружается при первом обращении и остаётся в памяти до закрытия тренировки
@MainActor
final class PhoneSounds {
    static let shared = PhoneSounds()
    private var loading: Task<SoundModel?, Never>?

    // Есть ли файлы модели в этой сборке
    nonisolated static var bundled: Bool { Bundle.main.url(forResource: "PhonemeNet", withExtension: "mlmodelc") != nil }

    func model() async -> SoundModel? {
        if let loading { return await loading.value }
        let task = Task.detached(priority: .userInitiated) { () -> SoundModel? in
            let b = Bundle.main
            guard let m = b.url(forResource: "PhonemeNet", withExtension: "mlmodelc"),
                  let v = b.url(forResource: "vocab", withExtension: "json"),
                  let d = b.url(forResource: "cmudict", withExtension: "txt"),
                  let model = SoundModel(modelURL: m, vocabURL: v, lexiconURL: d) else { return nil }
            await model.warmUp()
            return model
        }
        loading = task
        return await task.value
    }

    // Модель держит сотни мегабайт — освобождаем, когда говорить закончили
    func unload() { loading = nil }

    func check(_ text: String, _ audio: URL) async -> SoundReport? {
        guard let model = await model() else { return nil }
        let reference = if let f = PhoneVoice.file(text) { f } else { await systemReference(text) }
        return await model.check(text, audio: audio, reference: reference)
    }

    // Замер на устройстве: запуск с «-soundBench 1», время разбора — в консоль
    func bench(_ texts: [String]) async {
        let start = Date()
        guard let model = await model() else { print("BENCH модель не загрузилась"); return }
        print("BENCH загрузка", Date().timeIntervalSince(start))
        for t in texts {
            guard let f = PhoneVoice.file(t) else { continue }
            let a = Date()
            let r = await model.check(t, audio: f, reference: nil)
            print("BENCH", Date().timeIntervalSince(a), t, r?.score ?? -1)
        }
        print("BENCH конец")
    }

    private let synth = AVSpeechSynthesizer()

    // Нет озвучки Kokoro (отдельные слова, телефон без мака) — эталон для сравнения делает системный голос.
    // Вслух он не звучит: пишем в файл и только разбираем
    private func systemReference(_ text: String) async -> URL? {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sound-ref")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(PhoneVoice.path(text).deletingPathExtension().lastPathComponent + ".caf")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let part = url.appendingPathExtension("part.caf")
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: "en-US")
        let sink = VoiceSink(part)
        let ok = await withCheckedContinuation { c in
            sink.finish = { c.resume(returning: $0) }
            synth.write(u, toBufferCallback: sink.callback)
            // Голос не ответил — обходимся без эталона
            Task { try? await Task.sleep(for: .seconds(4)); sink.end(false) }
        }
        guard ok else { return nil }
        try? FileManager.default.moveItem(at: part, to: url)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

// Приёмник синтеза: буферы приходят с чужого потока, пустой буфер — конец
private final class VoiceSink: @unchecked Sendable {
    var finish: ((Bool) -> Void)?
    private let lock = NSLock()
    private let url: URL
    private var file: AVAudioFile?

    init(_ url: URL) { self.url = url }

    var callback: AVSpeechSynthesizer.BufferCallback {
        { [self] buffer in
            guard let b = buffer as? AVAudioPCMBuffer, b.frameLength > 0 else { end(true); return }
            lock.lock(); defer { lock.unlock() }
            guard finish != nil else { return }
            if file == nil {
                file = try? AVAudioFile(forWriting: url, settings: b.format.settings, commonFormat: b.format.commonFormat, interleaved: b.format.isInterleaved)
            }
            try? file?.write(from: b)
        }
    }

    func end(_ ok: Bool) {
        lock.lock()
        let f = finish, wrote = file != nil
        finish = nil
        file = nil
        lock.unlock()
        f?(ok && wrote)
    }
}
