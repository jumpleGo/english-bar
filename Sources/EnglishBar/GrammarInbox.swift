import AppKit
import EnglishBarCore

// Очередь разбора упражнений: текст и скриншоты (с мака и с iPhone) → правила и упражнения
@MainActor
final class GrammarInbox: ObservableObject {
    static var shared: GrammarInbox!

    let store: Store
    var onChange: () -> Void = {}
    @Published var status: String?
    @Published var busy = false

    private var queue: [(text: String, images: [URL])] = []
    private var pendingPhone: [URL] = []
    private var phoneTimer: Timer?

    static var dir: URL {
        let d = Store.defaultURL.deletingLastPathComponent().appendingPathComponent("inbox")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    init(store: Store) { self.store = store }

    // Сохранить картинку во входящие (из буфера, перетаскивания, с телефона)
    static func save(_ data: Data, ext: String = "png") -> URL {
        let url = dir.appendingPathComponent("\(UUID().uuidString).\(ext)")
        try? data.write(to: url)
        return url
    }

    func add(text: String, images: [URL]) {
        queue.append((text, images))
        run()
    }

    // С телефона скриншоты приходят по одному — собираем пачку 6 секунд и разбираем вместе
    func addFromPhone(_ image: URL) {
        pendingPhone.append(image)
        phoneTimer?.invalidate()
        phoneTimer = Timer.scheduledTimer(withTimeInterval: 6, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.pendingPhone.isEmpty else { return }
                self.add(text: "", images: self.pendingPhone)
                self.pendingPhone = []
            }
        }
    }

    private func run() {
        guard !busy, !queue.isEmpty else { return }
        let job = queue.removeFirst()
        busy = true
        status = job.images.isEmpty ? "Claude разбирает упражнения…" : "Claude читает скриншоты (\(job.images.count))…"
        let level = store.profile.level ?? .b1
        Task {
            let r = await Grammar.build(text: job.text, images: job.images, level: level)
            busy = false
            if r.drills.isEmpty {
                status = "Не получилось разобрать — попробуйте ещё раз или другой скриншот."
            } else {
                store.addGrammar(rules: r.rules, drills: r.drills)
                store.save()
                NeuralVoice.enqueue(r.drills.map(\.full))
                status = "Готово: правил \(r.rules.count), упражнений \(r.drills.count)."
                onChange()
            }
            run()
        }
    }

    func more(_ rule: GrammarRule) {
        guard !busy else { return }
        busy = true
        status = "Придумываю новые упражнения на «\(rule.title)»…"
        let avoid = store.drills.filter { $0.ruleId == rule.id }.map(\.prompt)
        let level = store.profile.level ?? .b1
        Task {
            let d = await Grammar.more(rule: rule, avoid: avoid, level: level)
            busy = false
            store.addGrammar(rules: [], drills: d)
            store.save()
            NeuralVoice.enqueue(d.map(\.full))
            status = d.isEmpty ? "Не получилось — попробуйте ещё раз." : "Добавлено упражнений: \(d.count)."
            onChange()
            run()
        }
    }
}
