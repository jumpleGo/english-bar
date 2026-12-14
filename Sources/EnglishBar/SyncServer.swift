import Foundation
import Network
import EnglishBarCore

// Синхронизация с iPhone по Wi‑Fi: Bonjour-сервис в локальной сети, доступ по коду
@MainActor
final class SyncServer {
    static let serviceType = "_englishbar._tcp"
    private var listener: NWListener?
    private let store: Store
    var onMerged: () -> Void = {}
    private(set) var lastSync: Date?

    // Код для пары: генерируется один раз и хранится
    let code: String = {
        if let c = UserDefaults.standard.string(forKey: "syncCode") { return c }
        let c = String(format: "%06d", Int.random(in: 0...999_999))
        UserDefaults.standard.set(c, forKey: "syncCode")
        return c
    }()

    init(store: Store) { self.store = store }

    func start() {
        guard listener == nil, let l = try? NWListener(using: .tcp) else { return }
        l.service = NWListener.Service(name: "EnglishBar \(Host.current().localizedName ?? "Mac")", type: SyncServer.serviceType)
        l.newConnectionHandler = { [weak self] conn in
            Task { @MainActor in self?.handle(conn) }
        }
        l.start(queue: .main)
        listener = l
    }

    private func handle(_ conn: NWConnection) {
        conn.start(queue: .main)
        receive(conn, buffer: Data())
    }

    // Читаем HTTP-запрос целиком: заголовки + тело по Content-Length
    private func receive(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, error in
            Task { @MainActor in
                guard let self else { return }
                var buf = buffer
                if let data { buf.append(data) }
                if let req = HTTPRequest(buf) {
                    self.respond(conn, req)
                } else if done || error != nil || buf.count > 50_000_000 {
                    conn.cancel()
                } else {
                    self.receive(conn, buffer: buf)
                }
            }
        }
    }

    private func respond(_ conn: NWConnection, _ req: HTTPRequest) {
        var status = "200 OK"
        var body = Data()
        var contentType = "application/json"
        var extra = ""
        if req.headers["x-eb-code"] != code {
            status = "403 Forbidden"
        } else if req.path == "/sync" {
            // Телефон присылает свою базу, получает объединённую
            if req.method == "POST", !req.body.isEmpty {
                store.merge(req.body)
                store.save()
                onMerged()
            }
            body = store.exportData() ?? Data()
            lastSync = Date()
        } else if req.path == "/grammar-image", req.method == "POST", !req.body.isEmpty {
            // Скриншот упражнений с iPhone — во входящие и в очередь разбора
            let ext = (req.headers["content-type"] ?? "").contains("png") ? "png" : "jpg"
            GrammarInbox.shared?.addFromPhone(GrammarInbox.save(Data(req.body), ext: ext))
            body = Data("{\"ok\":true}".utf8)
        } else if req.path == "/voice", req.method == "POST" {
            // Озвучка Kokoro для телефона: текст в теле, ответ — m4a из кеша
            let text = String(decoding: req.body, as: UTF8.self)
            if let m4a = SyncServer.m4a(for: text) {
                body = m4a
                contentType = "audio/mp4"
            } else {
                NeuralVoice.enqueue([text])
                status = "404 Not Found"
            }
        } else if req.path == "/video", req.method == "POST" {
            // Ролик для просмотра в полёте, кусками по 4 МБ: тело «id» или «id смещение».
            // 200 — кусок и X-EB-Total (весь размер), 202 — мак ещё скачивает, 500 — ошибка yt-dlp
            let parts = String(decoding: req.body, as: UTF8.self).split(separator: " ")
            let id = parts.first.map(String.init) ?? ""
            let offset = parts.count > 1 ? UInt64(parts[1]) ?? 0 : 0
            if let e = VideoFetcher.takeError(id) {
                status = "500 Internal Server Error"
                body = Data(e.utf8)
            } else if VideoFetcher.prepare(id), let f = VideoFetcher.file(id), let h = try? FileHandle(forReadingFrom: f) {
                let total = (try? h.seekToEnd()) ?? 0
                try? h.seek(toOffset: min(offset, total))
                body = (try? h.read(upToCount: 4 << 20)) ?? Data()
                try? h.close()
                extra = "X-EB-Total: \(total)\r\n"
                contentType = "video/mp4"
            } else {
                status = SubtitleFetcher.isAvailable ? "202 Accepted" : "404 Not Found"
            }
        } else {
            status = "404 Not Found"
        }
        var head = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\n\(extra)X-EB-Voice: \(NeuralVoice.voice)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        if status != "200 OK" { head = head.replacingOccurrences(of: "application/json", with: "text/plain") }
        conn.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in conn.cancel() })
    }
}

extension SyncServer {
    // Сжатая копия wav из кеша Kokoro (m4a ~15 КБ вместо ~200 КБ)
    static func m4a(for text: String) -> Data? {
        guard let wav = NeuralVoice.cached(text) else { return nil }
        let out = wav.deletingPathExtension().appendingPathExtension("m4a")
        if !FileManager.default.fileExists(atPath: out.path) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
            p.arguments = ["-f", "m4af", "-d", "aac", "-b", "48000", wav.path, out.path]
            try? p.run()
            p.waitUntilExit()
        }
        return try? Data(contentsOf: out)
    }
}

struct HTTPRequest {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    // nil — запрос ещё не пришёл целиком
    init?(_ data: Data) {
        guard let range = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[..<range.lowerBound], as: UTF8.self)
        var lines = head.components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ")
        guard first.count >= 2 else { return nil }
        var h: [String: String] = [:]
        for l in lines {
            if let i = l.firstIndex(of: ":") {
                h[l[..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)
            }
        }
        let bodyStart = range.upperBound
        let length = Int(h["content-length"] ?? "0") ?? 0
        guard data.count - bodyStart >= length else { return nil }
        method = String(first[0]); path = String(first[1]); headers = h
        body = data[bodyStart..<(bodyStart + length)]
    }
}
