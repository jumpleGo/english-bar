#if canImport(AVFoundation) && canImport(CoreML)
import AVFoundation
import CoreML
import Foundation

// Фонемная модель wav2vec2 на устройстве: запись 16 кГц → вероятности звуков по кадрам.
// Файлы (модель, vocab.json, cmudict.txt) лежат в приложении, готовит Scripts/get-sound-model.sh
public actor SoundModel {
    private let model: MLModel
    private let vocab: [String: Int]
    public nonisolated let lexicon: SoundLexicon
    // Разбор эталонной озвучки не меняется — считаем один раз на фразу
    private var references: [String: SoundCheck.Analysis] = [:]

    static let rate = 16_000
    // Длины, с которыми модель собрана, в секундах; длиннее 12 с не разбираем
    static let lengths = [2, 3, 4, 6, 8, 12]
    static let blank = 0

    public init?(modelURL: URL, vocabURL: URL, lexiconURL: URL) {
        let cfg = MLModelConfiguration()
        // Процессор: втрое быстрее GPU на этой модели; Neural Engine зависает на подготовке, GPU симулятора врёт
        cfg.computeUnits = .cpuOnly
        guard let m = try? MLModel(contentsOf: modelURL, configuration: cfg),
              let vd = try? Data(contentsOf: vocabURL), let v = try? JSONDecoder().decode([String: Int].self, from: vd),
              let text = try? String(contentsOf: lexiconURL, encoding: .utf8) else { return nil }
        model = m; vocab = v; lexicon = SoundLexicon(cmudict: text)
    }

    // expected — фраза, audio — запись ученика, reference — нейтивная озвучка этой же фразы
    public func check(_ expected: String, audio: URL, reference: URL?) -> SoundReport? {
        guard let samples = Self.samples(audio), let mine = analyze(expected, samples) else { return nil }
        var ref: SoundCheck.Analysis?
        if let reference {
            let key = reference.path + "|" + expected
            ref = references[key] ?? Self.samples(reference).flatMap { analyze(expected, $0) }
            references[key] = ref
        }
        return SoundCheck.report(mine, reference: ref)
    }

    // Прогрев: первый запуск модели заметно дольше следующих
    public func warmUp() { _ = predict([Float](repeating: 0, count: Self.rate)) }

    func analyze(_ text: String, _ samples: [Float]) -> SoundCheck.Analysis? {
        guard let (logp, width) = predict(samples) else { return nil }
        return SoundCheck.analyze(text, logp: logp, width: width, vocab: vocab, blank: Self.blank, lexicon: lexicon)
    }

    private func predict(_ samples: [Float]) -> ([Float], Int)? {
        guard let sec = Self.lengths.first(where: { $0 * Self.rate >= samples.count }), samples.count > 4000 else { return nil }
        let n = sec * Self.rate
        guard let x = try? MLMultiArray(shape: [1, NSNumber(value: n)], dataType: .float32) else { return nil }
        // Нормировка, на которой модель училась; хвост — тишина
        let mean = samples.reduce(0, +) / Float(samples.count)
        let dev = (samples.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(samples.count)).squareRoot() + 1e-7
        x.withUnsafeMutableBufferPointer(ofType: Float.self) { p, _ in
            for i in 0..<n { p[i] = i < samples.count ? (samples[i] - mean) / dev : 0 }
        }
        guard let input = try? MLDictionaryFeatureProvider(dictionary: ["audio": x]),
              let y = try? model.prediction(from: input).featureValue(for: "logp")?.multiArrayValue else { return nil }
        let width = y.shape[2].intValue
        // Кадр — 320 отсчётов; кадры дополненной тишины отбрасываем
        let frames = min(y.shape[1].intValue, samples.count / 320)
        let flat = MLShapedArray<Float>(converting: y).scalars
        return (Array(flat.prefix(frames * width)), width)
    }

    // Любой аудиофайл → моно 16 кГц без тишины по краям
    static func samples(_ url: URL) -> [Float]? {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0,
              let src = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: src)) != nil,
              let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(rate), channels: 1, interleaved: false),
              let conv = AVAudioConverter(from: file.processingFormat, to: fmt),
              let dst = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(Double(src.frameLength) * Double(rate) / src.format.sampleRate) + 1024)
        else { return nil }
        nonisolated(unsafe) var fed = false
        nonisolated(unsafe) let input = src
        conv.convert(to: dst, error: nil) { _, status in
            if fed { status.pointee = .endOfStream; return nil }
            fed = true
            status.pointee = .haveData
            return input
        }
        guard dst.frameLength > 0, let ch = dst.floatChannelData?[0] else { return nil }
        return trim(Array(UnsafeBufferPointer(start: ch, count: Int(dst.frameLength))))
    }

    // Обрезаем тишину, оставляя по 0,2 с вокруг речи
    static func trim(_ x: [Float]) -> [Float] {
        let step = 320
        let levels = stride(from: 0, to: x.count, by: step).map { i in
            (x[i..<min(i + step, x.count)].reduce(0) { $0 + $1 * $1 } / Float(step)).squareRoot()
        }
        let peak = levels.max() ?? 0
        guard peak > 0, let a = levels.firstIndex(where: { $0 > peak * 0.05 }), let b = levels.lastIndex(where: { $0 > peak * 0.05 }) else { return x }
        return Array(x[max(0, (a - 10) * step)..<min(x.count, (b + 11) * step)])
    }
}
#endif
