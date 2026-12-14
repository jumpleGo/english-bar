import Foundation
import Network
import CryptoKit
import EnglishBarCore

// Синхронизация с маком: находим EnglishBar в Wi‑Fi через Bonjour, отправляем свою базу, получаем объединённую,
// затем скачиваем озвучку Kokoro (голос, выбранный на маке)
@MainActor
final class SyncClient: ObservableObject {
    @Published var status = "Не синхронизировано"
    @Published var busy = false
    @Published var voiceProgress: String?
    // Скачивание по наборам (подготовка к полёту): идёт сейчас / итог
    @Published var setProgress: [String: String] = [:]
    @Published var setStatus: [String: String] = [:]
    // Скачивание роликов с вкладки «Видео»
    @Published var videoBusy = Set<String>()
    @Published var videoNote: [String: String] = [:]
    private var browser: NWBrowser?
    private var downloading = false
    // Последний найденный мак — чтобы дозаказать озвучку прямо во время теста
    nonisolated(unsafe) static var lastEndpoint: NWEndpoint?

    var code: String {
        get { Shared.defaults.string(forKey: "syncCode") ?? "" }
        set { Shared.defaults.set(newValue, forKey: "syncCode"); objectWillChange.send() }
    }

    // Отправить скриншоты упражнений на мак — он разберёт их в правила и тесты
    func upload(_ images: [Data], onDone: @escaping (Bool) -> Void) {
        guard code.count == 6 else { status = "Сначала введите код из меню EnglishBar на маке"; onDone(false); return }
        status = "Ищу мак в Wi‑Fi…"
        let b = NWBrowser(for: .bonjour(type: "_englishbar._tcp", domain: nil), using: .tcp)
        var started = false
        b.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in
                guard let self, !started, let r = results.first else { return }
                started = true
                b.cancel()
                var ok = 0
                for (i, img) in images.enumerated() {
                    self.status = "Отправляю скриншот \(i + 1) из \(images.count)…"
                    if let resp = await HTTP.request(r.endpoint, path: "/grammar-image", code: self.code, body: img, contentType: "image/jpeg"),
                       resp.status == 200 { ok += 1 }
                }
                self.status = ok > 0 ? "Отправлено \(ok). Мак разберёт за минуту — тесты придут при синхронизации." : "Не удалось отправить"
                onDone(ok > 0)
            }
        }
        b.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard !started else { return }
            b.cancel()
            self?.status = "Мак не найден. EnglishBar должен быть запущен, оба устройства — в одной сети."
            onDone(false)
        }
    }

    // voiceFirst — что озвучить в первую очередь (например, база для «Полёта»)
    func sync(voiceFirst: [String] = [], onDone: @escaping () -> Void = {}) {
        guard !busy else { return }
        guard code.count == 6 else { status = "Введите код из меню EnglishBar на маке"; return }
        busy = true
        status = "Ищу мак в Wi‑Fi…"
        let b = NWBrowser(for: .bonjour(type: "_englishbar._tcp", domain: nil), using: .tcp)
        browser = b
        var started = false
        b.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in
                guard let self, !started, let r = results.first else { return }
                started = true
                b.cancel()
                await self.exchange(with: r.endpoint, voiceFirst: voiceFirst, onDone: onDone)
            }
        }
        b.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, !started else { return }
            b.cancel()
            self.busy = false
            self.status = "Мак не найден. EnglishBar должен быть запущен, оба устройства — в одной сети."
        }
    }

    private func exchange(with endpoint: NWEndpoint, voiceFirst: [String], onDone: @escaping () -> Void) async {
        status = "Синхронизирую…"
        let store = Shared.store()
        let r = await HTTP.request(endpoint, path: "/sync", code: code, body: store.exportData() ?? Data())
        busy = false
        guard let r else { status = "Нет ответа от мака"; return }
        if r.status == 403 { status = "Неверный код"; return }
        store.merge(r.body)
        store.save()
        if let v = r.headers["x-eb-voice"] { PhoneVoice.voice = v }
        let f = DateFormatter(); f.dateFormat = "d MMM HH:mm"
        status = "Синхронизировано \(f.string(from: Date()))"
        Shared.defaults.set(Date(), forKey: "lastSync")
        onDone()
        await downloadVoices(endpoint, store: store, first: voiceFirst)
    }

    // Озвучка: сначала заказанное (first), потом то, что скоро покажем, потом всё остальное.
    // Качаем параллельно: по одной фразе за раз тысячи файлов идут очень долго
    private func downloadVoices(_ endpoint: NWEndpoint, store: Store, first: [String]) async {
        SyncClient.lastEndpoint = endpoint
        guard !downloading else { return }
        downloading = true
        defer { downloading = false; voiceProgress = nil }
        let upcoming = Shared.upcoming(store, count: 60)
        // Всё, что может прозвучать: фразы всех наборов, примеры и предложения из упражнений
        let rest = store.items.filter { store.profile.enabledSets.contains($0.topic) } + store.items
        var texts: [String] = []
        var seen = Set<String>()
        for t in first + (upcoming + rest).flatMap({ [$0.en, $0.example] }) + store.drills.map(\.full)
        where !t.isEmpty && seen.insert(t).inserted && PhoneVoice.file(t) == nil { texts.append(t) }
        let queue = Array(texts.prefix(3000))
        let firstLeft = Set(first).intersection(queue).count
        _ = await fetchVoices(queue, from: endpoint) { [weak self] done in
            self?.voiceProgress = done <= firstLeft
                ? "Озвучка для\u{00A0}полёта: \(done) из\u{00A0}\(firstLeft)"
                : "Озвучка: \(done) из\u{00A0}\(queue.count)"
        }
    }

    // Скачать озвучку по 6 фраз параллельно; progress — сколько обработано. Ответ — сколько сохранено
    private func fetchVoices(_ queue: [String], from endpoint: NWEndpoint, progress: (Int) -> Void) async -> Int {
        let code = self.code
        var done = 0
        var saved = 0
        var next = 0
        await withTaskGroup(of: (String, Data?).self) { group in
            func add() {
                guard next < queue.count else { return }
                let t = queue[next]
                next += 1
                group.addTask {
                    let r = await HTTP.request(endpoint, path: "/voice", code: code, body: Data(t.utf8), timeout: 10)
                    return (t, r?.status == 200 && r?.body.isEmpty == false ? r?.body : nil)
                }
            }
            for _ in 0..<6 { add() }
            for await (t, data) in group {
                if let data { PhoneVoice.save(data, for: t); saved += 1 }
                done += 1
                if done % 5 == 0 || done == queue.count { progress(done) }
                add()
            }
        }
        return saved
    }

    // Найти мак в Wi‑Fi (последний найденный — сразу)
    private func findMac() async -> NWEndpoint? {
        if let e = SyncClient.lastEndpoint { return e }
        return await withCheckedContinuation { cont in
            let b = NWBrowser(for: .bonjour(type: "_englishbar._tcp", domain: nil), using: .tcp)
            var done = false
            let finish: (NWEndpoint?) -> Void = { e in
                guard !done else { return }
                done = true
                b.cancel()
                if let e { SyncClient.lastEndpoint = e }
                cont.resume(returning: e)
            }
            b.browseResultsChangedHandler = { results, _ in finish(results.first?.endpoint) }
            b.start(queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { finish(nil) }
        }
    }

    // Ролик с мака кусками по 4 МБ прямо в файл (целиком в одном ответе обрывался по Wi‑Fi).
    // nil — скачан, иначе что сказать пользователю; progress — «N из M МБ»
    private func fetchVideo(_ id: String, from endpoint: NWEndpoint, progress: (String) -> Void = { _ in }) async -> String? {
        let part = PhoneVideo.dir.appendingPathComponent("\(id).part")
        try? FileManager.default.createDirectory(at: PhoneVideo.dir, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: part)
        FileManager.default.createFile(atPath: part.path, contents: nil)
        guard let out = try? FileHandle(forWritingTo: part) else { return "Нет места на телефоне" }
        defer { try? out.close() }
        var offset = 0
        var total = 0
        repeat {
            var r: HTTP.Response?
            for _ in 0..<3 {
                r = await HTTP.request(endpoint, path: "/video", code: code, body: Data("\(id) \(offset)".utf8), timeout: 30)
                if r != nil { break }
            }
            guard let r else { return "Связь с маком оборвалась — нажмите ещё раз" }
            if r.status == 202 { return "Мак скачивает ролик — нажмите через пару минут" }
            if r.status == 500 { return "Мак не скачал ролик: " + String(decoding: r.body, as: UTF8.self) }
            guard r.status == 200, let t = Int(r.headers["x-eb-total"] ?? "") else { return "Не скачать: на маке нет yt-dlp" }
            total = t
            guard !r.body.isEmpty || offset >= total else { return "Мак прислал пустой кусок — нажмите ещё раз" }
            out.write(r.body)
            offset += r.body.count
            progress("Скачиваю: \(offset >> 20) из\u{00A0}\(total >> 20) МБ")
        } while offset < total
        try? out.close()
        try? FileManager.default.removeItem(at: PhoneVideo.dir.appendingPathComponent("\(id).mp4"))
        try? FileManager.default.moveItem(at: part, to: PhoneVideo.dir.appendingPathComponent("\(id).mp4"))
        return nil
    }

    // Один ролик с вкладки «Видео» — смотреть без сети. Прогресс и итог — в videoNote[id]
    func downloadVideo(_ id: String) {
        guard videoBusy.insert(id).inserted else { return }
        guard code.count == 6 else { videoBusy.remove(id); videoNote[id] = "Нужен код синхронизации с маком"; return }
        videoNote[id] = "Скачиваю…"
        Task {
            defer { videoBusy.remove(id) }
            guard let endpoint = await findMac() else { videoNote[id] = "Мак не найден в Wi‑Fi"; return }
            videoNote[id] = await fetchVideo(id, from: endpoint) { [weak self] p in self?.videoNote[id] = p }
        }
    }

    // Один набор целиком для полёта: озвучка его фраз и примеров, затем ролик, если набор из видео.
    // Прогресс — в setProgress[key]
    func downloadSet(_ key: String, store: Store) {
        guard setProgress[key] == nil, code.count == 6 else { return }
        setProgress[key] = "Ищу мак…"
        Task {
            defer { setProgress[key] = nil; objectWillChange.send() }
            guard let endpoint = await findMac() else { setStatus[key] = "Мак не найден в Wi‑Fi"; return }
            var seen = Set<String>()
            let texts = store.items.filter { $0.topic == key }.flatMap { [$0.en, $0.example] }
                .filter { !$0.isEmpty && seen.insert($0).inserted && PhoneVoice.file($0) == nil }
            var missing = 0
            if !texts.isEmpty {
                let saved = await fetchVoices(texts, from: endpoint) { [weak self] done in
                    self?.setProgress[key] = "Озвучка: \(done) из\u{00A0}\(texts.count)"
                }
                missing = texts.count - saved
            }
            var note = missing > 0 ? "Мак ещё озвучивает \(missing) — нажмите позже" : "Озвучка скачана"
            if let id = store.videoID(forSet: key), PhoneVideo.file(id) == nil {
                setProgress[key] = "Скачиваю ролик…"
                let r = await fetchVideo(id, from: endpoint) { [weak self] p in self?.setProgress[key] = p }
                note += r == nil ? ", ролик скачан" : ". " + r!
            }
            setStatus[key] = note
        }
    }
}

// Ролики наборов из видео — смотреть в полёте без сети
enum PhoneVideo {
    static var dir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("video")
    }

    static func file(_ id: String) -> URL? {
        let p = dir.appendingPathComponent("\(id).mp4")
        return FileManager.default.fileExists(atPath: p.path) ? p : nil
    }
}

// Простой HTTP поверх NWConnection — эндпоинт из Bonjour не имеет обычного адреса
enum HTTP {
    struct Response {
        let status: Int
        let headers: [String: String]
        let body: Data
    }

    static func request(_ endpoint: NWEndpoint, path: String, code: String, body: Data, contentType: String = "application/json", timeout: Double = 30) async -> Response? {
        await withCheckedContinuation { cont in
            let conn = NWConnection(to: endpoint, using: .tcp)
            var acc = Data()
            var finished = false
            let finish: (Response?) -> Void = { r in
                guard !finished else { return }
                finished = true
                conn.cancel()
                cont.resume(returning: r)
            }
            func receive() {
                conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, complete, error in
                    if let data { acc.append(data) }
                    if complete || error != nil { finish(parse(acc)) } else { receive() }
                }
            }
            conn.stateUpdateHandler = { state in
                if case .failed = state { finish(nil) }
            }
            conn.start(queue: .global())
            let head = "POST \(path) HTTP/1.1\r\nHost: mac\r\nX-EB-Code: \(code)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            conn.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in })
            receive()
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { finish(nil) }
        }
    }

    static func parse(_ data: Data) -> Response? {
        guard let split = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let lines = String(decoding: data[..<split.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let status = Int(lines.first?.split(separator: " ").dropFirst().first ?? "") ?? 0
        var h: [String: String] = [:]
        for l in lines.dropFirst() {
            if let i = l.firstIndex(of: ":") { h[l[..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces) }
        }
        return Response(status: status, headers: h, body: Data(data[split.upperBound...]))
    }
}

// Локальный кеш озвучки с мака
enum PhoneVoice {
    static var voice: String {
        get { Shared.defaults.string(forKey: "phoneVoice") ?? "af_heart" }
        set { Shared.defaults.set(newValue, forKey: "phoneVoice") }
    }

    static var dir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("voice/\(voice)")
    }

    static func path(_ text: String) -> URL {
        // Ключ как на маке: у диалогов свой, без старых записей с прочитанными метками
        let h = SHA256.hash(data: Data(Dialogue.cacheKey(text).utf8)).map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent(String(h.prefix(24)) + ".m4a")
    }

    static func file(_ text: String) -> URL? {
        let p = path(text)
        return FileManager.default.fileExists(atPath: p.path) ? p : nil
    }

    static func save(_ data: Data, for text: String) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: path(text))
    }
}
