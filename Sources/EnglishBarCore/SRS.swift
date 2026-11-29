import Foundation

// Состояние запоминания одного элемента (SM-2)
public struct Memory: Codable, Equatable, Sendable {
    public var ease: Double
    public var interval: Int
    public var reps: Int
    public var due: Date
    public var lapses: Int
    public var seen: Int
    // Когда карточку последний раз показывали (для круга по всей базе)
    public var shown: Date?

    // Уверенно знает: пауза до повтора 14+ дней — слово уходит из активных
    public var isMastered: Bool { interval >= 14 }
    var isConsolidated: Bool { reps >= 2 || isMastered }

    public static func new(now: Date) -> Memory {
        Memory(ease: 2.5, interval: 0, reps: 0, due: now, lapses: 0, seen: 0)
    }
}

public enum SRS {
    // «Уже знаю»: сразу в выученные, проверка через 60 дней
    public static func markKnown(_ m: Memory, now: Date) -> Memory {
        var r = m
        r.seen += 1
        r.reps = max(r.reps, 3)
        r.interval = max(r.interval, 60)
        r.ease = max(r.ease, 2.6)
        r.due = now.addingTimeInterval(Double(r.interval) * 86_400)
        return r
    }

    // quality: 0…5, где ≥3 — правильный ответ
    public static func review(_ m: Memory, quality: Int, now: Date) -> Memory {
        var r = m
        if !r.ease.isFinite { r.ease = 2.5 }
        r.seen += 1
        if quality < 3 {
            r.reps = 0
            r.lapses += 1
            r.interval = 0
            r.ease = max(1.3, r.ease - 0.2)
            r.due = min(Date.distantFuture, now.addingTimeInterval(600))
            return r
        }
        r.reps += 1
        switch r.reps {
        case 1: r.interval = 1
        case 2: r.interval = 6
        default:
            // В Int попадает только конечное число в безопасных границах.
            let product = Double(r.interval) * r.ease
            let days = product.rounded()
            if days >= 365_000 {
                r.interval = 365_000
            } else if days.isFinite && product >= 0 {
                r.interval = Int(days)
            } else {
                r.interval = min(365_000, max(0, r.interval))
            }
        }
        let q = Double(quality)
        r.ease = max(1.3, r.ease + 0.1 - (5 - q) * (0.08 + (5 - q) * 0.02))
        r.due = min(Date.distantFuture, now.addingTimeInterval(Double(r.interval) * 86_400))
        return r
    }
}
