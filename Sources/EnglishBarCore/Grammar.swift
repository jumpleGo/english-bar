import Foundation

// Правило с занятий и упражнения к нему
public struct GrammarRule: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var summary: String
    public var examples: [String]
}

public struct Drill: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var ruleId: String
    public var prompt: String
    public var options: [String]
    public var answer: String
    public var explain: String
    public var full: String
    // Перевод полного предложения и разбор, как оно построено
    public var ru: String?
    public var how: String?
}

public enum Grammar {
    struct RawRule: Decodable { let key: String; let title: String; let summary: String; let examples: [String]? }
    struct RawDrill: Decodable { let rule: String; let prompt: String; let options: [String]; let answer: String; let explain: String?; let full: String?; let ru: String?; let how: String? }

    // Стабильный хеш (FNV-1a) — одинаковый на маке и iPhone
    static func stableHash(_ s: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return String(h, radix: 36)
    }

    static func ruleId(_ key: String) -> String { "r:" + key.lowercased().replacingOccurrences(of: " ", with: "-") }

    static let format = """
    Reply ONLY with JSON:
    {"rules":[{"key":"short-id","title":"rule name","summary":"2-3 sentences in Russian: when and how to use","examples":["English example"]}],
     "drills":[{"rule":"short-id","prompt":"exercise text (use ___ for a gap; Russian instruction if needed)","options":["3-4 options, one correct"],"answer":"exact correct option","explain":"one short sentence in Russian why","full":"the full correct English sentence","ru":"natural Russian translation of the full sentence","how":"short Russian breakdown of how the sentence is built, e.g. I + have + already + sent (V3 от send) — «я уже отправил»"}]}
    Mix exercise types: fill the gap with the right form, choose the correct sentence, find the mistake, choose the right translation of a Russian sentence.
    Use natural everyday and work-call contexts. Options must be plausible mistakes a Russian speaker makes.
    """

    // Промпт по тексту и/или скриншотам (пути к картинкам Claude прочитает сам)
    public static func prompt(text: String, images: [String], level: Level, perRule: Int = 12) -> String {
        var p = """
        A Russian speaker (English level about \(level.title)) studies grammar with a teacher and wants to reinforce the rules from the lessons.
        Identify the grammar rules practised in the material below and write \(perRule) new exercises for EACH rule.
        """
        if !images.isEmpty {
            p += "\nThe material is in these screenshots (attached, or open these files): " + images.joined(separator: ", ")
        }
        if !text.isEmpty { p += "\nMaterial text:\n---\n\(text.prefix(12000))\n---" }
        return p + "\n" + format
    }

    public static func morePrompt(rule: GrammarRule, avoid: [String], level: Level, count: Int = 10) -> String {
        """
        A Russian speaker (English level about \(level.title)) practises the rule "\(rule.title)": \(rule.summary)
        Write \(count) NEW exercises for this rule (key "\(rule.id.dropFirst(2))"). Do not repeat these: \(avoid.prefix(60).joined(separator: " | "))
        \(format)
        """
    }

    public static func parse(_ raw: String) -> (rules: [GrammarRule], drills: [Drill]) {
        guard let data = Claude.extractJSON(raw),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return ([], []) }
        let decode: (Any) -> Data? = { try? JSONSerialization.data(withJSONObject: $0) }
        let rules: [GrammarRule] = ((obj["rules"] as? [Any]) ?? []).compactMap { el in
            guard let d = decode(el), let r = try? JSONDecoder().decode(RawRule.self, from: d) else { return nil }
            return GrammarRule(id: ruleId(r.key), title: r.title, summary: r.summary, examples: r.examples ?? [])
        }
        let drills: [Drill] = ((obj["drills"] as? [Any]) ?? []).compactMap { el in
            guard let d = decode(el), let r = try? JSONDecoder().decode(RawDrill.self, from: d),
                  r.options.count >= 3, r.options.filter({ $0 == r.answer }).count == 1,
                  Set(r.options.map { AnswerCheck.normalize($0) }).count == r.options.count else { return nil }
            let id = "d:" + stableHash(r.rule + "|" + r.prompt)
            return Drill(id: id, ruleId: ruleId(r.rule), prompt: r.prompt, options: r.options, answer: r.answer,
                         explain: r.explain ?? "", full: r.full ?? r.answer, ru: r.ru, how: r.how)
        }
        return (rules, drills)
    }

    public static func build(text: String, images: [URL], level: Level) async -> (rules: [GrammarRule], drills: [Drill]) {
        let p = prompt(text: text, images: images.map(\.path), level: level)
        guard let raw = try? await Claude.ask(p, timeout: 400, allowRead: !images.isEmpty, images: images) else { return ([], []) }
        return parse(raw)
    }

    public static func more(rule: GrammarRule, avoid: [String], level: Level) async -> [Drill] {
        guard let raw = try? await Claude.ask(morePrompt(rule: rule, avoid: avoid, level: level), timeout: 240) else { return [] }
        return parse(raw).drills.map { var d = $0; d.ruleId = rule.id; return d }
    }
}
