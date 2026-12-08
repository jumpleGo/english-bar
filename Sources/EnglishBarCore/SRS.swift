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
    // Сколько раз фразу верно выдали сами (ввод, речь, история)
    public var produced: Int?
    // Заявлено как известное — проверить вводом
    public var verify: Bool?

    // Уверенно знает: пауза до повтора 14+ дней — слово уходит из активных
    public var isMastered: Bool { interval >= 14 }
    // Закреплено: выучено или повторено дважды и хотя бы раз выдано самостоятельно
    var isConsolidated: Bool { isMastered || (reps >= 2 && (produced ?? 0) >= 1) }

    public static func new(now: Date) -> Memory {
        Memory(ease: 2.5, interval: 0, reps: 0, due: now, lapses: 0, seen: 0)
    }
}

public enum SRS {
    // «Уже знаю»: заявлено как известное — проверить вводом через сутки
    public static func markKnown(_ m: Memory, now: Date) -> Memory {
        var r = m
        r.seen += 1
        r.reps = max(r.reps, 2)
        r.interval = max(r.interval, 1)
        r.verify = true
        r.due = now.addingTimeInterval(86_400)
        return r
    }

    // quality: 0…5, где ≥3 — правильный ответ; maxInterval — потолок паузы в днях
    public static func review(_ m: Memory, quality: Int, now: Date, maxInterval: Int? = nil) -> Memory {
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
        if let cap = maxInterval { r.interval = min(r.interval, max(1, cap)) }
        let q = Double(quality)
        r.ease = max(1.3, r.ease + 0.1 - (5 - q) * (0.08 + (5 - q) * 0.02))
        r.due = min(Date.distantFuture, now.addingTimeInterval(Double(r.interval) * 86_400))
        return r
    }
}
