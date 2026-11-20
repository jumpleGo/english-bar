import Foundation

// Разбор своих материалов: слова, фразы или любой текст → элементы набора
public enum Materials {
    struct Row: Decodable {
        let kind: ItemKind
        let en: String
        let ru: String
        let ex: String
        let level: Level?
    }

    public static func prompt(text: String, level: Level) -> String {
        """
        A Russian speaker (English level about \(level.title)) learns English for work video calls and for understanding videos without subtitles.
        Below is material they study: a word list, phrases, or any text (maybe mixed Russian/English).
        1) Extract every useful English word/phrase from it (translate Russian entries into natural English).
        2) For each key word add 1-2 short natural spoken phrases that use it, the way native speakers say it on calls.
        Reply ONLY with a JSON array of objects:
        {"kind":"word"|"phrase","en":"...","ru":"natural Russian translation","ex":"short example sentence","level":"a2"|"b1"|"b2"|"c1"}
        Material:
        ---
        \(text.prefix(12000))
        ---
        """
    }

    // Битые строки пропускаем
    public static func parse(_ raw: String, setKey: String) -> [Item] {
        guard let data = Claude.extractJSON(raw),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return [] }
        return arr.compactMap { el in
            guard let d = try? JSONSerialization.data(withJSONObject: el),
                  let r = try? JSONDecoder().decode(Row.self, from: d), !r.en.isEmpty else { return nil }
            return Item(id: "m:" + r.en.lowercased(), kind: r.kind, en: r.en, ru: r.ru,
                        example: r.ex, topic: setKey, level: r.level ?? .b1)
        }
    }

    public static func build(text: String, level: Level, setKey: String) async -> [Item] {
        guard let raw = try? await Claude.ask(prompt(text: text, level: level), timeout: 240) else { return [] }
        return parse(raw, setKey: setKey)
    }
}

// YouTube без ключей: ID из ссылок, канал со страницы, ролики из RSS
public enum YouTube {
    public struct Video: Codable, Hashable, Sendable {
        public var id: String
        public var title: String
        public init(id: String, title: String) { self.id = id; self.title = title }
    }

    public struct Feed: Sendable {
        public var title: String
        public var videos: [Video]
    }

    static func firstMatch(_ pattern: String, in s: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: s) else { return nil }
        return String(s[r])
    }

    public static func videoID(_ url: String) -> String? {
        firstMatch(#"(?:[?&]v=|youtu\.be/|/shorts/|/embed/|/live/)([A-Za-z0-9_-]{11})"#, in: url)
    }

    public static func playlistID(_ url: String) -> String? {
        firstMatch(#"[?&]list=([A-Za-z0-9_-]+)"#, in: url)
    }

    public static func channelID(fromHTML html: String) -> String? {
        firstMatch(#"youtube\.com/channel/(UC[A-Za-z0-9_-]{22})"#, in: html)
            ?? firstMatch(#""(?:channelId|externalId)":"(UC[A-Za-z0-9_-]{22})""#, in: html)
    }

    public static func parseFeed(_ xml: String) -> Feed {
        let decode: (String) -> String = { s in
            s.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "'").replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
        }
        let title = firstMatch(#"<title>([^<]*)</title>"#, in: xml).map(decode) ?? "Канал"
        var videos: [Video] = []
        for entry in xml.components(separatedBy: "<entry>").dropFirst() {
            guard let id = firstMatch(#"<yt:videoId>([^<]+)</yt:videoId>"#, in: entry) else { continue }
            let t = firstMatch(#"<title>([^<]*)</title>"#, in: entry).map(decode) ?? id
            videos.append(Video(id: id, title: t))
        }
        return Feed(title: title, videos: videos)
    }

    // Ссылка на канал, плейлист или видео → название и список роликов
    public static func resolve(_ url: String) async -> (title: String, videos: [Video])? {
        if let pl = playlistID(url), videoID(url) == nil {
            return await feed("https://www.youtube.com/feeds/videos.xml?playlist_id=\(pl)")
        }
        if let v = videoID(url) {
            let title = await oembedTitle(v) ?? "Видео"
            return (title, [Video(id: v, title: title)])
        }
        guard let u = URL(string: url), let html = try? await fetch(u), let cid = channelID(fromHTML: html) else { return nil }
        return await feed("https://www.youtube.com/feeds/videos.xml?channel_id=\(cid)")
    }

    static func feed(_ s: String) async -> (title: String, videos: [Video])? {
        guard let u = URL(string: s), let xml = try? await fetch(u) else { return nil }
        let f = parseFeed(xml)
        return f.videos.isEmpty ? nil : (f.title, f.videos)
    }

    static func oembedTitle(_ id: String) async -> String? {
        guard let u = URL(string: "https://www.youtube.com/oembed?format=json&url=https://www.youtube.com/watch?v=\(id)"),
              let s = try? await fetch(u), let d = s.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        return obj["title"] as? String
    }

    static func fetch(_ url: URL) async throws -> String {
        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        req.setValue("en-US,en", forHTTPHeaderField: "Accept-Language")
        let (data, _) = try await URLSession.shared.data(for: req)
        return String(decoding: data, as: UTF8.self)
    }
}
