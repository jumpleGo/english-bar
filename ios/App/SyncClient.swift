import Foundation
import Network
import EnglishBarCore

// Синхронизация с маком: находим EnglishBar в Wi‑Fi через Bonjour, отправляем свою базу, получаем объединённую
@MainActor
final class SyncClient: ObservableObject {
    @Published var status = "Не синхронизировано"
    @Published var busy = false
    private var browser: NWBrowser?

    var code: String {
        get { Shared.defaults.string(forKey: "syncCode") ?? "" }
        set { Shared.defaults.set(newValue, forKey: "syncCode"); objectWillChange.send() }
    }

    func sync(onDone: @escaping () -> Void = {}) {
        guard !busy else { return }
        guard code.count == 6 else { status = "Введите код из меню EnglishBar на маке"; return }
        busy = true
        status = "Ищу мак в Wi‑Fi…"
        let b = NWBrowser(for: .bonjour(type: "_englishbar._tcp", domain: nil), using: .tcp)
        browser = b
        var started = false
        b.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in
                guard let self, !started, let r = results.first else { return }
                started = true
                b.cancel()
                self.exchange(with: r.endpoint, onDone: onDone)
            }
        }
        b.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, !started else { return }
            b.cancel()
            self.busy = false
            self.status = "Мак не найден. EnglishBar должен быть запущен, оба устройства — в одной сети."
        }
    }

    private func exchange(with endpoint: NWEndpoint, onDone: @escaping () -> Void) {
        status = "Синхронизирую…"
        let store = Shared.store()
        let body = store.exportData() ?? Data()
        let head = "POST /sync HTTP/1.1\r\nHost: mac\r\nX-EB-Code: \(code)\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        let conn = NWConnection(to: endpoint, using: .tcp)
        conn.start(queue: .main)
        conn.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in })
        receiveAll(conn, Data()) { [weak self] data in
            guard let self else { return }
            self.busy = false
            guard let split = data.range(of: Data("\r\n\r\n".utf8)) else { self.status = "Нет ответа от мака"; return }
            let statusLine = String(decoding: data[..<split.lowerBound], as: UTF8.self).components(separatedBy: "\r\n").first ?? ""
            if statusLine.contains("403") { self.status = "Неверный код"; return }
            store.merge(data[split.upperBound...])
            store.save()
            let f = DateFormatter(); f.dateFormat = "d MMM HH:mm"
            self.status = "Синхронизировано \(f.string(from: Date()))"
            Shared.defaults.set(Date(), forKey: "lastSync")
            onDone()
        }
    }

    private func receiveAll(_ conn: NWConnection, _ acc: Data, done: @escaping (Data) -> Void) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, complete, error in
            Task { @MainActor in
                var buf = acc
                if let data { buf.append(data) }
                if complete || error != nil {
                    conn.cancel()
                    done(buf)
                } else {
                    self?.receiveAll(conn, buf, done: done)
                }
            }
        }
    }
}
