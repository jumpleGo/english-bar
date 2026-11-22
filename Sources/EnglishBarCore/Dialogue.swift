import Foundation

// Диалог для озвучки: метки говорящих («A:», «B -», «Tom:») не читаются вслух,
// реплики разных говорящих озвучиваются разными голосами
public enum Dialogue {
    public struct Line: Equatable, Sendable {
        public let speaker: Int   // номер говорящего в порядке первого появления
        public let text: String
        public init(speaker: Int, text: String) { self.speaker = speaker; self.text = text }
    }

    // Метка стоит в начале текста, строки или после конца предложения.
    // Однобуквенная метка допускает двоеточие или тире, имя — только двоеточие
    private static let label = try! NSRegularExpression(
        pattern: #"(?:^|(?<=[\n.!?。！？…"”»)]))[ \t]*(?:([A-Z])[ \t]*(?:[:：]|[ \t][-–—](?=[ \t]))|([A-Z][a-z]{1,14})[ \t]*[:：])[ \t]*"#,
        options: [.anchorsMatchLines]
    )

    // Реплики диалога или nil, если текст не диалог (меньше двух разных говорящих)
    public static func parse(_ text: String) -> [Line]? {
        let ns = text as NSString
        let matches = label.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard matches.count >= 2, let first = matches.first else { return nil }
        // До первой метки не должно быть текста — иначе это обычная фраза с двоеточием
        guard ns.substring(to: first.range.location).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }

        var names: [String] = []
        var lines: [Line] = []
        for (i, m) in matches.enumerated() {
            let nameRange = m.range(at: 1).location != NSNotFound ? m.range(at: 1) : m.range(at: 2)
            let name = ns.substring(with: nameRange)
            let start = m.range.location + m.range.length
            let end = i + 1 < matches.count ? matches[i + 1].range.location : ns.length
            let body = ns.substring(with: NSRange(location: start, length: max(0, end - start)))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if body.isEmpty { continue }
            if !names.contains(name) { names.append(name) }
            lines.append(Line(speaker: names.firstIndex(of: name) ?? 0, text: body))
        }
        return names.count >= 2 ? lines : nil
    }

    // Текст для озвучки одним голосом: без меток говорящих
    public static func spoken(_ text: String) -> String {
        guard let lines = parse(text) else { return text }
        return lines.map(\.text).joined(separator: " ")
    }

    // Ключ кеша озвучки: у диалогов свой, чтобы старые записи с прочитанными метками не использовались
    public static func cacheKey(_ text: String) -> String {
        parse(text) == nil ? text : "dialogue-v1\n" + text
    }
}
