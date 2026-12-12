import Foundation
#if canImport(FoundationNetworking)
// Linux: URLSession вынесен в отдельный модуль (нужно для тестов без мака)
import FoundationNetworking
#endif

public enum ClaudeError: Error { case notFound, failed(String) }

// Claude: по ключу Anthropic API (если задан) или через локальный `claude -p` по подписке
public enum Claude {
    static var binary: String? {
        let home = NSHomeDirectory()
        return ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public static let model = "claude-sonnet-5-5"

    // Файл с ключом API рядом со store.json (права 600), в репо не попадает
    public static var keyURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EnglishBar/anthropic-key")
    }

    public static var apiKey: String? {
        if let env = ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"], !env.isEmpty { return env }
        guard let raw = try? String(contentsOf: keyURL, encoding: .utf8) else { return nil }
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return key.isEmpty ? nil : key
    }

    // Пустая строка удаляет ключ
    public static func setAPIKey(_ key: String) throws {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if k.isEmpty { try? FileManager.default.removeItem(at: keyURL); return }
        try FileManager.default.createDirectory(at: keyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try k.write(to: keyURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyURL.path)
    }

    public static var isAvailable: Bool { apiKey != nil || binary != nil }

    // allowRead — разрешить claude читать файлы (скриншоты упражнений); images — те же картинки для режима API
    public static func ask(_ prompt: String, timeout: TimeInterval = 90, allowRead: Bool = false, images: [URL] = []) async throws -> String {
        if let key = apiKey { return try await askAPI(prompt, key: key, timeout: timeout, images: images) }
        #if os(macOS)
        guard let bin = binary else { throw ClaudeError.notFound }
        return try await withCheckedThrowingContinuation { cont in
            let p = Process()
            // Чистое окружение: иначе дочерний claude наследует настройки сессии
            p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            let home = NSHomeDirectory()
            // USER нужен, иначе claude не находит логин в связке ключей
            p.arguments = ["-i", "HOME=\(home)", "USER=\(NSUserName())", "LANG=en_US.UTF-8", "PATH=\(home)/.local/bin:/opt/homebrew/bin:/usr/bin:/bin",
                           bin, "-p", "--output-format", "text"] + (allowRead ? ["--allowedTools", "Read"] : []) + ["--", prompt]
            let out = Pipe()
            p.standardOutput = out
            p.standardError = Pipe()
            p.terminationHandler = { proc in
                let data = out.fileHandleForReading.readDataToEndOfFile()
                let text = String(decoding: data, as: UTF8.self)
                if proc.terminationStatus == 0 { cont.resume(returning: text) }
                else { cont.resume(throwing: ClaudeError.failed(text)) }
            }
            do { try p.run() } catch { cont.resume(throwing: error); return }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                guard p.isRunning else { return }
                p.terminate()
                // Если не завершился мягко — убиваем
                DispatchQueue.global().asyncAfter(deadline: .now() + 2) { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
            }
        }
        #else
        // На iPhone локального claude нет — вызывающий код уходит в запасной вариант
        throw ClaudeError.notFound
        #endif
    }

    // Тело запроса Messages API: картинки идут блоками base64 перед текстом
    static func requestBody(_ prompt: String, images: [URL]) -> [String: Any] {
        var content: [[String: Any]] = images.compactMap { url in
            guard let data = try? Data(contentsOf: url) else { return nil }
            let ext = url.pathExtension.lowercased()
            let type = ext == "png" ? "image/png" : ext == "gif" ? "image/gif" : ext == "webp" ? "image/webp" : "image/jpeg"
            return ["type": "image", "source": ["type": "base64", "media_type": type, "data": data.base64EncodedString()]]
        }
        content.append(["type": "text", "text": prompt])
        return ["model": model, "max_tokens": 16000, "messages": [["role": "user", "content": content]]]
    }

    static func parseResponse(_ data: Data) throws -> String {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ClaudeError.failed("bad response") }
        if let err = obj["error"] as? [String: Any] { throw ClaudeError.failed(err["message"] as? String ?? "api error") }
        let blocks = obj["content"] as? [[String: Any]] ?? []
        return blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined()
    }

    static func askAPI(_ prompt: String, key: String, timeout: TimeInterval, images: [URL]) async throws -> String {
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.httpBody = try JSONSerialization.data(withJSONObject: requestBody(prompt, images: images))
        let (data, _) = try await URLSession.shared.data(for: req)
        return try parseResponse(data)
    }

    // Достаёт первый JSON-объект или массив из ответа модели
    public static func extractJSON(_ text: String) -> Data? {
        let chars = Array(text)
        guard let start = chars.firstIndex(where: { $0 == "{" || $0 == "[" }) else { return nil }
        let open = chars[start], close: Character = open == "{" ? "}" : "]"
        var depth = 0, inString = false, escape = false
        for i in start..<chars.count {
            let c = chars[i]
            if escape { escape = false; continue }
            if c == "\\" { escape = true; continue }
            if c == "\"" { inString.toggle(); continue }
            if inString { continue }
            if c == open { depth += 1 }
            if c == close { depth -= 1; if depth == 0 { return String(chars[start...i]).data(using: .utf8) } }
        }
        return nil
    }
}

public struct Judgement: Codable, Sendable {
    public var score: Int
    public var better: String
    public var note: String

    public init(score: Int, better: String, note: String) {
        self.score = score; self.better = better; self.note = note
    }
}

// Оценка устного ответа: claude, при сбое — локально по словам
public enum SpeechJudge {
    // Зачёт устного ответа: от 4 и выше
    public static let passScore = 4

    public static func local(expected: String, transcript: String) -> Judgement {
        let exp = AnswerCheck.core(AnswerCheck.normalize(expected))
        let got = AnswerCheck.core(AnswerCheck.normalize(transcript))
        let matched = AnswerCheck.align(exp, got).compactMap { $0 }.count
        let ratio = exp.isEmpty ? 0 : Double(matched) / Double(exp.count)
        // Без ИИ высокий балл — только за почти дословный эталон
        let score = ratio == 1 ? 5 : ratio >= 0.85 ? 4 : min(2, Int((ratio * 3).rounded()))
        return Judgement(score: score, better: expected,
                         note: score >= passScore ? "Близко к\u{00A0}эталону." : "Сравните с\u{00A0}эталоном.")
    }

    public static func judge(russian: String, expected: String, transcript: String) async -> Judgement {
        let prompt = """
        You are an English speaking coach for a Russian speaker preparing for work video calls.
        Task given (in Russian): "\(russian)". Reference answer: "\(expected)".
        Learner said (speech-to-text): "\(transcript)".
        Judge meaning and naturalness, not exact match.
        Give score 4-5 only if the key words and the construction of the reference were actually said and the meaning is right.
        A paraphrase that avoids the target phrase gets at most 3.
        Reply ONLY with JSON:
        {"score": 0-5, "better": "most natural way to say it", "note": "one short tip in Russian"}
        """
        guard let raw = try? await Claude.ask(prompt, timeout: 20),
              let data = Claude.extractJSON(raw),
              let j = try? JSONDecoder().decode(Judgement.self, from: data) else {
            return local(expected: expected, transcript: transcript)
        }
        return j
    }
}

// Пополнение базы новыми фразами под уровень и темы
public enum ContentGenerator {
    struct Row: Decodable { let kind: ItemKind; let en: String; let ru: String; let ex: String; let topic: String? }

    public static func generate(level: Level, topic: String, avoid: [String], count: Int = 15) async -> [Item] {
        let prompt = """
        Generate \(count) useful spoken English items for a Russian speaker at CEFR \(level.title),
        topic "\(topic)" (calls = work video calls, work = tasks and projects, smalltalk, opinion = agree/disagree, words = frequent words).
        Prefer natural conversational phrases used by native speakers. Do not repeat: \(avoid.prefix(80).joined(separator: "; ")).
        Reply ONLY with a JSON array of {"kind":"phrase"|"word","en":"...","ru":"...","ex":"example sentence","topic":"\(topic)"}.
        """
        guard let raw = try? await Claude.ask(prompt, timeout: 150) else { return [] }
        return parse(raw, level: level, topic: topic)
    }

    // Битые строки пропускаем, остальные берём
    public static func parse(_ raw: String, level: Level, topic: String) -> [Item] {
        guard let data = Claude.extractJSON(raw),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return [] }
        return arr.compactMap { el in
            guard let d = try? JSONSerialization.data(withJSONObject: el),
                  let r = try? JSONDecoder().decode(Row.self, from: d), !r.en.isEmpty else { return nil }
            return Item(id: "g:" + r.en.lowercased(), kind: r.kind, en: r.en, ru: r.ru,
                        example: r.ex, topic: topic, level: level)
        }
    }
}
