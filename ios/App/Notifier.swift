import Foundation
import UserNotifications
import WidgetKit
import EnglishBarCore

// Мини-тесты в уведомлениях: фраза по-русски и 3 варианта ответа кнопками
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    private let center = UNUserNotificationCenter.current()

    struct Settings {
        var perDay: Int
        var fromHour: Int
        var toHour: Int

        static var current: Settings {
            let d = Shared.defaults
            return Settings(perDay: d.object(forKey: "perDay") as? Int ?? 4,
                            fromHour: d.object(forKey: "fromHour") as? Int ?? 10,
                            toHour: d.object(forKey: "toHour") as? Int ?? 21)
        }

        func save() {
            let d = Shared.defaults
            d.set(perDay, forKey: "perDay"); d.set(fromHour, forKey: "fromHour"); d.set(toHour, forKey: "toHour")
        }
    }

    func setup() {
        center.delegate = self
    }

    func requestAccess() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    // Расписание на 2 дня вперёд: равномерно в рабочие часы
    func reschedule() {
        let s = Settings.current
        center.removeAllPendingNotificationRequests()
        guard s.perDay > 0, s.toHour > s.fromHour else { return }
        let store = Shared.store()
        var builder = QuizBuilder(store: store)
        builder.speakingEnabled = false
        builder.listeningEnabled = false
        let items = Shared.upcoming(store, count: s.perDay * 2)
        var categories = Set<UNNotificationCategory>()
        let cal = Calendar.current
        let now = Date()
        var idx = 0
        for day in 0..<2 {
            guard let base = cal.date(byAdding: .day, value: day, to: cal.startOfDay(for: now)) else { continue }
            let span = Double(s.toHour - s.fromHour) * 3600
            for k in 0..<s.perDay {
                guard idx < items.count else { break }
                // Равные промежутки со случайным сдвигом ±15 минут, чтобы не было «по будильнику»
                let offset = span * (Double(k) + 0.5) / Double(s.perDay) + Double.random(in: -900...900)
                let fire = base.addingTimeInterval(Double(s.fromHour) * 3600 + offset)
                guard fire > now.addingTimeInterval(60) else { idx += 1; continue }
                let q = builder.question(.reverse, for: items[idx])
                idx += 1
                let catId = "q.\(UUID().uuidString)"
                let actions = q.options.enumerated().map { i, opt in
                    UNNotificationAction(identifier: "opt.\(i)", title: opt, options: [])
                }
                categories.insert(UNNotificationCategory(identifier: catId, actions: actions, intentIdentifiers: []))
                let content = UNMutableNotificationContent()
                content.title = "Как сказать по-английски?"
                content.body = "«\(q.item.ru)» — зажмите, чтобы выбрать ответ"
                content.categoryIdentifier = catId
                content.sound = .default
                content.interruptionLevel = .passive
                content.userInfo = ["itemId": q.item.id, "answer": q.answer, "options": q.options, "en": q.item.en, "ru": q.item.ru]
                let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
                center.add(UNNotificationRequest(identifier: catId, content: content,
                                                 trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
            }
        }
        center.setNotificationCategories(categories)
    }

    // Ответ прямо из уведомления
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard let itemId = info["itemId"] as? String, let answer = info["answer"] as? String,
              let options = info["options"] as? [String] else { return }
        if response.actionIdentifier.hasPrefix("opt."), let i = Int(response.actionIdentifier.dropFirst(4)), i < options.count {
            let correct = options[i] == answer
            let store = Shared.store()
            Tutor(store: store).record(itemId: itemId, correct: correct, skill: "meaning", picked: options[i])
            store.save()
            Stats.bump(correct: correct)
            WidgetCenter.shared.reloadAllTimelines()
            let c = UNMutableNotificationContent()
            c.title = correct ? "Верно" : "Почти"
            c.body = correct ? "\(answer) — \(info["ru"] as? String ?? "")" : "Правильно: \(answer)"
            c.interruptionLevel = .passive
            try? await center.add(UNNotificationRequest(identifier: "fb.\(UUID().uuidString)", content: c,
                                                        trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)))
        } else if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            // Тап по уведомлению — открыть тест в приложении
            await MainActor.run { AppState.shared.pendingQuiz = true }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
