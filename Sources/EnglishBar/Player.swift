import AppKit
import WebKit
import EnglishBarCore

// Мини-плеер YouTube поверх окон: скрыть одним кликом, режим «только звук»
@MainActor
final class Player: NSObject {
    static let shared = Player()

    private var panel: NSPanel?
    private var web: WKWebView?
    private(set) var current: YouTube.Video?
    private(set) var audioOnly = false
    var isActive: Bool { current != nil }
    var isVisible: Bool { panel?.isVisible == true && !audioOnly }

    private var watched: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "watchedVideos") ?? []) }
        set { UserDefaults.standard.set(Array(newValue.suffix(2000)), forKey: "watchedVideos") }
    }

    func play(_ video: YouTube.Video) {
        current = video
        watched.insert(video.id)
        ensurePanel()
        panel?.title = video.title
        // Встроенный плеер YouTube из приложения даёт ошибку 152 — открываем обычную страницу ролика,
        // а всё, кроме видео, прячем стилями (см. playerOnlyScript)
        if let u = URL(string: "https://www.youtube.com/watch?v=\(video.id)") { web?.load(URLRequest(url: u)) }
        if !audioOnly { show() }
    }

    // Следующий непросмотренный ролик из включённых источников
    func playNext(from sources: [VideoSource]) -> Bool {
        let all = sources.filter(\.enabled).flatMap(\.videos)
        guard let v = all.first(where: { !watched.contains($0.id) && $0.id != current?.id }) ?? all.randomElement() else { return false }
        play(v)
        return true
    }

    func show() {
        audioOnly = false
        guard let p = panel else { return }
        p.alphaValue = 1
        p.ignoresMouseEvents = false
        p.orderFrontRegardless()
    }

    // Скрыть, но продолжать звук
    func setAudioOnly(_ on: Bool) {
        audioOnly = on
        guard let p = panel else { return }
        if on {
            p.alphaValue = 0
            p.ignoresMouseEvents = true
        } else {
            show()
        }
    }

    func toggleVisible() { setAudioOnly(isVisible) }

    func stop() {
        web?.loadHTMLString("", baseURL: nil)
        panel?.orderOut(nil)
        current = nil
        audioOnly = false
    }

    // Отладка: снимок окна плеера в PNG
    func snapshot(to path: String, done: @escaping () -> Void) {
        web?.takeSnapshot(with: nil) { img, _ in
            if let img, let t = img.tiffRepresentation, let png = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: path))
            }
            done()
        }
    }

    private var loginWindow: NSWindow?
    static let safariUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    // Вход в Google: куки общие с плеером и сохраняются — Premium без рекламы
    func openLogin() {
        if loginWindow == nil {
            let w = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
            w.customUserAgent = Player.safariUA
            let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 680),
                               styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            win.title = "Вход в YouTube"
            win.isReleasedWhenClosed = false
            win.contentView = w
            win.center()
            loginWindow = win
            let u = URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&continue=https://www.youtube.com/account")!
            w.load(URLRequest(url: u))
        }
        NSApp.activate(ignoringOtherApps: true)
        loginWindow?.makeKeyAndOrderFront(nil)
    }

    // Вход через Chrome: берём сессию YouTube из локального профиля Chrome (Google не пускает вход во встроенном браузере)
    func importFromChrome(_ done: @escaping (Int) -> Void) {
        guard let uv = NeuralVoice.uv,
              let script = Bundle.main.url(forResource: "chrome_cookies", withExtension: "py")
                ?? Bundle.module.url(forResource: "chrome_cookies", withExtension: "py") else { done(0); return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: uv)
        p.arguments = ["run", "-q", "--python", "3.12", "--with", "cryptography", "python", script.path]
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        // Читаем вывод сразу, чтобы большой ответ не упёрся в буфер канала
        var data = Data()
        let readQueue = DispatchQueue(label: "chrome-cookies")
        out.fileHandleForReading.readabilityHandler = { h in
            let chunk = h.availableData
            readQueue.sync { data.append(chunk) }
        }
        p.terminationHandler = { proc in
            out.fileHandleForReading.readabilityHandler = nil
            let rest = out.fileHandleForReading.readDataToEndOfFile()
            let all: Data = readQueue.sync { data + rest }
            let errText = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            var rows = (try? JSONSerialization.jsonObject(with: all) as? [[String: Any]]) ?? []
            // macOS может не пускать приложение в папку Chrome — тогда берём сессию, переданную из терминала, и удаляем файл
            let handoff = NeuralVoice.base.appendingPathComponent("chrome-cookies.json")
            if rows.isEmpty, let d = try? Data(contentsOf: handoff) {
                rows = (try? JSONSerialization.jsonObject(with: d) as? [[String: Any]]) ?? []
                try? FileManager.default.removeItem(at: handoff)
            }
            // Лог без значений кук — для диагностики
            let log = "\(Date()) exit=\(proc.terminationStatus) bytes=\(all.count) rows=\(rows.count)\n\(errText.suffix(2000))\n"
            try? log.write(to: NeuralVoice.base.appendingPathComponent("chrome-import.log"), atomically: true, encoding: .utf8)
            DispatchQueue.main.async {
                let store = WKWebsiteDataStore.default().httpCookieStore
                let group = DispatchGroup()
                var count = 0
                for r in rows {
                    guard let domain = r["domain"] as? String, let name = r["name"] as? String, let value = r["value"] as? String else { continue }
                    var props: [HTTPCookiePropertyKey: Any] = [
                        .domain: domain, .name: name, .value: value, .path: (r["path"] as? String) ?? "/",
                    ]
                    if (r["secure"] as? Bool) == true { props[.secure] = "TRUE" }
                    if let exp = r["expires"] as? Double, exp > 0 { props[.expires] = Date(timeIntervalSince1970: exp) }
                    guard let c = HTTPCookie(properties: props) else { continue }
                    count += 1
                    group.enter()
                    store.setCookie(c) { group.leave() }
                }
                group.notify(queue: .main) { done(count) }
            }
        }
        do { try p.run() } catch { done(0) }
    }

    // Выполнен ли вход: есть куки сессии YouTube
    func checkLogin(_ done: @escaping (Bool) -> Void) {
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
            let ok = cookies.contains { $0.domain.contains("youtube.com") && ($0.name == "SAPISID" || $0.name == "__Secure-3PSID" || $0.name == "LOGIN_INFO") }
            DispatchQueue.main.async { done(ok) }
        }
    }

    func openInBrowser() {
        guard let v = current, let u = URL(string: "https://www.youtube.com/watch?v=\(v.id)") else { return }
        NSWorkspace.shared.open(u)
    }

    // Оставляем на странице только плеер на всё окно, без субтитров
    static let playerOnlyScript = """
    (function () {
      const css = `
        html, body { overflow: hidden !important; background: #000 !important; }
        #masthead-container, ytd-masthead, #secondary, #below, #comments, ytd-mini-guide-renderer,
        tp-yt-app-drawer, ytd-popup-container, .ytp-chrome-top, .ytp-pause-overlay, .ytp-ce-element { display: none !important; }
        #movie_player, #movie_player .html5-video-container, #movie_player video {
          position: fixed !important; inset: 0 !important; width: 100vw !important; height: 100vh !important;
          max-width: none !important; z-index: 2147483000 !important; background: #000 !important; object-fit: contain !important;
        }
        #movie_player .ytp-chrome-bottom { z-index: 2147483001 !important; width: calc(100vw - 24px) !important; left: 12px !important; }
        #movie_player .ytp-gradient-bottom { z-index: 2147483000 !important; }
      `;
      const add = () => {
        if (!document.getElementById('eb-style')) {
          const st = document.createElement('style'); st.id = 'eb-style'; st.textContent = css;
          (document.head || document.documentElement).appendChild(st);
        }
        const p = document.getElementById('movie_player');
        if (p) {
          // Субтитры выключены: учимся понимать на слух
          try { if (p.unloadModule) p.unloadModule('captions'); } catch (e) {}
          window.dispatchEvent(new Event('resize'));
          const v = p.querySelector('video');
          if (v && v.paused && !window.__ebStarted) { window.__ebStarted = true; v.play().catch(() => {}); }
        }
      };
      add();
      setInterval(add, 1000);
    })();
    """

    private func ensurePanel() {
        guard panel == nil else { return }
        let cfg = WKWebViewConfiguration()
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.userContentController.addUserScript(WKUserScript(source: Player.playerOnlyScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let w = WKWebView(frame: .zero, configuration: cfg)
        w.customUserAgent = Player.safariUA
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = NSSize(width: 400, height: 225)
        let p = NSPanel(contentRect: NSRect(x: screen.maxX - size.width - 20, y: screen.minY + 20, width: size.width, height: size.height),
                        styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.contentAspectRatio = NSSize(width: 16, height: 9)
        p.contentView = w
        p.delegate = self
        panel = p
        web = w
    }
}

extension Player: NSWindowDelegate {
    // Крестик окна — остановить видео целиком
    nonisolated func windowWillClose(_ notification: Notification) {
        MainActor.assumeIsolated {
            web?.loadHTMLString("", baseURL: nil)
            current = nil
            audioOnly = false
        }
    }
}
