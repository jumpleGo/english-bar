import Foundation

public enum ClaudeError: Error { case notFound, failed(String) }

// Вызов локального `claude -p` по подписке
public enum Claude {
    static var binary: String? {
        let home = NSHomeDirectory()
        return ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public static var isAvailable: Bool { binary != nil }

    // allowRead — разрешить claude читать файлы (скриншоты упражнений)
    public static func ask(_ prompt: String, timeout: TimeInterval = 90, allowRead: Bool = false) async throws -> String {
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
    public static func local(expected: String, transcript: String) -> Judgement {
        let norm: (String) -> Set<String> = { s in
            Set(s.lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { $0.count > 1 })
        }
        let e = norm(expected), t = norm(transcript)
        let ratio = e.isEmpty ? 0 : Double(e.intersection(t).count) / Double(e.count)
        return Judgement(score: Int((ratio * 5).rounded()), better: expected,
                         note: ratio > 0.7 ? "Близко к эталону." : "Сравните с эталоном.")
    }

    public static func judge(russian: String, expected: String, transcript: String) async -> Judgement {
        let prompt = """
        You are an English speaking coach for a Russian speaker preparing for work video calls.
        Task given (in Russian): "\(russian)". Reference answer: "\(expected)".
        Learner said (speech-to-text): "\(transcript)".
        Judge meaning and naturalness, not exact match. Reply ONLY with JSON:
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
