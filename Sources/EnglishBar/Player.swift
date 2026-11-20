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
        let html = """
        <!doctype html><html><head><meta name="viewport" content="width=device-width">
        <style>html,body{margin:0;height:100%;background:#000;overflow:hidden}iframe{border:0;width:100%;height:100%}</style>
        </head><body>
        <iframe src="https://www.youtube.com/embed/\(video.id)?autoplay=1&playsinline=1&cc_load_policy=0&rel=0&modestbranding=1"
          allow="autoplay; encrypted-media; picture-in-picture" allowfullscreen></iframe>
        </body></html>
        """
        // Базовый адрес нужен YouTube, иначе встроенный плеер выдаёт ошибку
        web?.loadHTMLString(html, baseURL: URL(string: "https://www.youtube.com"))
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

    func openInBrowser() {
        guard let v = current, let u = URL(string: "https://www.youtube.com/watch?v=\(v.id)") else { return }
        NSWorkspace.shared.open(u)
    }

    private func ensurePanel() {
        guard panel == nil else { return }
        let cfg = WKWebViewConfiguration()
        cfg.mediaTypesRequiringUserActionForPlayback = []
        let w = WKWebView(frame: .zero, configuration: cfg)
        w.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"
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
