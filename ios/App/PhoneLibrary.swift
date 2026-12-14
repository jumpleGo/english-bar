import Foundation
import EnglishBarCore

// Автономный режим: материалы разбираются прямо на телефоне по ключу Claude API, без мака
@MainActor
final class PhoneLibrary: ObservableObject {
    @Published var busy = false
    @Published var status: String?

    static var hasKey: Bool { Claude.apiKey != nil }
    private static let noKey = "Добавьте ключ Claude API в настройках — без него материалы не разобрать."

    private var state: AppState { AppState.shared }
    private var level: Level { state.store.profile.level ?? .b1 }

    private func finish(_ text: String) {
        busy = false
        status = text
        state.save()
        state.reload()
    }

    // Текст или ссылка на видео YouTube
    func addText(title: String, text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !busy else { return }
        guard Self.hasKey else { status = Self.noKey; return }
        if !t.contains(" "), let vid = YouTube.videoID(t) {
            Task {
                let name = await YouTube.resolve(t)?.title ?? "Видео"
                buildFromVideo(id: vid, title: name)
            }
            return
        }
        busy = true
        status = "Claude разбирает материал… (до пары минут)"
        let name = title.trimmingCharacters(in: .whitespaces).isEmpty ? "Мои слова" : title
        Task {
            let items = await Materials.build(text: t, level: level, setKey: "tmp")
            guard !items.isEmpty else { busy = false; status = "Не получилось разобрать — попробуйте ещё раз или короче."; return }
            state.store.addSet(title: name, items: items)
            finish("Готово: \(items.count) элементов в наборе «\(name)».")
        }
    }

    // Скриншоты упражнений → правила и упражнения
    func addPhotos(_ jpegs: [Data]) {
        guard !jpegs.isEmpty, !busy else { return }
        guard Self.hasKey else { status = Self.noKey; return }
        busy = true
        status = "Claude читает скриншоты (\(jpegs.count))…"
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eb-shots-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let urls = jpegs.enumerated().map { i, d in
            let u = dir.appendingPathComponent("\(i).jpg")
            try? d.write(to: u)
            return u
        }
        Task {
            let r = await Grammar.build(text: "", images: urls, level: level)
            try? FileManager.default.removeItem(at: dir)
            guard !r.drills.isEmpty else { busy = false; status = "Не получилось разобрать — попробуйте другой скриншот."; return }
            state.store.addGrammar(rules: r.rules, drills: r.drills)
            finish("Готово: правил \(r.rules.count), упражнений \(r.drills.count).")
        }
    }

    // Канал, плейлист или видео YouTube
    func addSource(_ url: String) {
        let u = url.trimmingCharacters(in: .whitespaces)
        guard !u.isEmpty, !busy else { return }
        busy = true
        status = "Ищу ролики…"
        Task {
            guard let r = await YouTube.resolve(u) else {
                busy = false
                status = "Не нашёл ролики. Нужна ссылка на канал, плейлист или видео YouTube."
                return
            }
            state.store.profile.sources.removeAll { $0.url == u }
            state.store.profile.sources.append(VideoSource(url: u, title: r.title, videos: r.videos))
            finish("Добавлено: «\(r.title)», роликов: \(r.videos.count).")
        }
    }

    func removeSource(_ src: VideoSource) {
        state.store.profile.sources.removeAll { $0 == src }
        state.save()
        state.reload()
    }

    // Фразы из ролика: субтитры → Claude выбирает то, что реально звучит
    func buildFromVideo(id: String, title: String) {
        guard !busy else { return }
        guard Self.hasKey else { status = Self.noKey; return }
        busy = true
        status = "Скачиваю субтитры «\(title)»…"
        Task {
            guard let transcript = await YouTube.transcript(videoID: id) else {
                busy = false
                status = "У этого видео нет английских субтитров."
                return
            }
            status = "Claude выбирает полезные фразы из видео…"
            let raw = try? await Claude.ask(Subtitles.prompt(title: title, transcript: transcript, level: level), timeout: 240)
            let items = raw.map { Materials.parse($0, setKey: "tmp") } ?? []
            guard !items.isEmpty else { busy = false; status = "Не получилось выбрать фразы — попробуйте ещё раз."; return }
            let name = "Видео: " + String(title.prefix(40))
            state.store.addSet(title: name, items: items, video: id)
            finish("Готово: \(items.count) фраз в наборе «\(name)».")
        }
    }
}
