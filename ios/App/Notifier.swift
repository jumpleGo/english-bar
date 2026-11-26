import Foundation
import UserNotifications
import WidgetKit
import EnglishBarCore

// Мини-тесты в уведомлениях: фраза по-русски и 3 варианта ответа кнопками
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    private let center = UNUserNotificationCenter.current()
    @MainActor private var scheduling = false

    struct Settings {
        var perDay: Int
        var fromHour: Int
        var toHour: Int

        var scheduleKey: String { "\(perDay):\(fromHour):\(toHour)" }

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

    @MainActor
    func pruneDeferredPending(itemId: String? = nil) async {
        let pending = await center.pendingNotificationRequests()
        pruneDeferredPending(from: pending, using: QuizBuilder(store: Shared.store()), itemId: itemId)
    }

    @MainActor
    @discardableResult
    private func pruneDeferredPending(from pending: [UNNotificationRequest], using builder: QuizBuilder,
                                      itemId: String? = nil) -> Set<String> {
        let identifiers = pending.compactMap { request -> String? in
            guard request.identifier.hasPrefix("q."),
                  let id = request.content.userInfo["itemId"] as? String, itemId == nil || itemId == id,
                  let fire = (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate(),
                  !builder.isQuizEligible(id, now: fire) else { return nil }
            return request.identifier
        }
        if !identifiers.isEmpty { center.removePendingNotificationRequests(withIdentifiers: identifiers) }
        return Set(identifiers)
    }

    // Расписание на 2 дня вперёд: равномерно в рабочие часы
    func reschedule() {
        Task { @MainActor in await updateSchedule() }
    }

    @MainActor
    private func updateSchedule() async {
        guard !scheduling else { return }
        scheduling = true
        defer { scheduling = false }
        let pending = await center.pendingNotificationRequests()
        let delivered = await center.deliveredNotifications().map(\.request)
        let registeredCategories = await center.notificationCategories()
        let settings = Settings.current
        let defaults = Shared.defaults
        let previousKey = defaults.string(forKey: "quizNotificationSettings")
        let changedSettings = previousKey.map { $0 != settings.scheduleKey } ?? false
        let enabled = settings.perDay > 0 && settings.toHour > settings.fromHour
        let quizRequests = pending.filter { $0.identifier.hasPrefix("q.") }
        if (changedSettings || !enabled) && !quizRequests.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: quizRequests.map(\.identifier))
        }
        defaults.set(settings.scheduleKey, forKey: "quizNotificationSettings")
        guard enabled else {
            defaults.removeObject(forKey: "quizNotificationSlots")
            return
        }

        var builder = QuizBuilder(store: Shared.store())
        builder.speakingEnabled = false
        builder.listeningEnabled = false
        let pruned = changedSettings ? [] : pruneDeferredPending(from: quizRequests, using: builder)
        let retained = changedSettings ? [] : quizRequests.filter { !pruned.contains($0.identifier) }
        let calendar = Calendar.current
        let now = Date()
        func fireDate(_ request: UNNotificationRequest) -> Date? {
            guard let trigger = request.trigger as? UNCalendarNotificationTrigger else { return nil }
            return calendar.date(from: trigger.dateComponents)
        }

        let occupied = Set(retained.compactMap(fireDate))
        let priorSlots = changedSettings ? [:] : defaults.dictionary(forKey: "quizNotificationSlots") as? [String: [Date]] ?? [:]
        let existingFires = changedSettings ? [] : (quizRequests + delivered.filter { $0.identifier.hasPrefix("q.") }).compactMap(fireDate)
        var slots: [String: [Date]] = [:]
        var openFires: [Date] = []
        for day in 0..<2 {
            guard let base = calendar.date(byAdding: .day, value: day, to: calendar.startOfDay(for: now)) else { continue }
            let key = String(base.timeIntervalSinceReferenceDate)
            let fires = priorSlots[key] ?? makeSlots(for: base, settings: settings, calendar: calendar,
                                                     existing: existingFires.filter { calendar.isDate($0, inSameDayAs: base) })
            slots[key] = fires
            openFires += fires.filter { $0 > now.addingTimeInterval(60) && !occupied.contains($0) }
        }
        defaults.set(slots, forKey: "quizNotificationSlots")

        let retainedItems = Set(retained.compactMap { $0.content.userInfo["itemId"] as? String })
        let items = builder.upcoming(count: openFires.count + retainedItems.count, now: now)
            .filter { !retainedItems.contains($0.id) }
        guard !openFires.isEmpty, !items.isEmpty else { return }
        let retainedCategories = Set((retained + delivered).map { $0.content.categoryIdentifier })
        var categories = registeredCategories.filter { !$0.identifier.hasPrefix("q.") || retainedCategories.contains($0.identifier) }
        for (fire, item) in zip(openFires, items) {
            let question = builder.question(.reverse, for: item)
            let categoryId = "q.\(UUID().uuidString)"
            let actions = question.options.enumerated().map { index, option in
                UNNotificationAction(identifier: "opt.\(index)", title: option, options: [])
            }
            categories.insert(UNNotificationCategory(identifier: categoryId, actions: actions, intentIdentifiers: []))
            let content = UNMutableNotificationContent()
            content.title = "Как сказать по-английски?"
            content.body = "«\(question.item.ru)» — зажмите, чтобы выбрать ответ"
            content.categoryIdentifier = categoryId
            content.sound = .default
            content.interruptionLevel = .passive
            content.userInfo = ["itemId": question.item.id, "answer": question.answer, "options": question.options,
                                "en": question.item.en, "ru": question.item.ru]
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
            center.add(UNNotificationRequest(identifier: "q.\(fire.timeIntervalSinceReferenceDate).\(item.id)", content: content,
                                             trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)),
                       withCompletionHandler: nil)
        }
        center.setNotificationCategories(categories)
    }

    private func makeSlots(for day: Date, settings: Settings, calendar: Calendar, existing: [Date]) -> [Date] {
        let start = calendar.date(bySettingHour: settings.fromHour, minute: 0, second: 0, of: day) ?? day
        let spacing = Double(settings.toHour - settings.fromHour) * 3600 / Double(settings.perDay)
        let jitter = min(900, spacing / 2)
        var midpoints = (0..<settings.perDay).map { start.addingTimeInterval(spacing * (Double($0) + 0.5)) }
        let existing = Set(existing)
        for fire in existing.sorted() {
            if let closest = midpoints.indices.min(by: {
                abs(midpoints[$0].timeIntervalSince(fire)) < abs(midpoints[$1].timeIntervalSince(fire))
            }) {
                midpoints.remove(at: closest)
            }
        }
        let newFires = midpoints.map { midpoint in
            let fire = midpoint.addingTimeInterval(Double.random(in: -jitter..<jitter))
            return calendar.dateInterval(of: .minute, for: fire)?.start ?? fire
        }
        return existing.union(newFires).sorted()
    }

    // Ответ прямо из уведомления
    @MainActor
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard let itemId = info["itemId"] as? String, let answer = info["answer"] as? String,
              let options = info["options"] as? [String] else { return }
        if response.actionIdentifier.hasPrefix("opt."), let index = Int(response.actionIdentifier.dropFirst(4)), options.indices.contains(index) {
            let store = Shared.store()
            let now = Date()
            let builder = QuizBuilder(store: store)
            guard builder.isQuizEligible(itemId, now: now) else { return }
            let correct = options[index] == answer
            Tutor(store: store).record(itemId: itemId, correct: correct, skill: "meaning", picked: options[index], now: now)
            store.save()
            Stats.bump(correct: correct)
            WidgetCenter.shared.reloadAllTimelines()
            if !builder.isQuizEligible(itemId, now: now) { await pruneDeferredPending(itemId: itemId) }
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
        let request = notification.request
        if request.identifier.hasPrefix("q."), let id = request.content.userInfo["itemId"] as? String,
           !QuizBuilder(store: Shared.store()).isQuizEligible(id, now: Date()) { return [] }
        return [.banner, .sound]
    }
}
