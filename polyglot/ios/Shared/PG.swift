import SwiftUI
import AVFoundation
import CryptoKit
import EnglishBarCore

// Языки «Полиглота»
enum Lang: String, CaseIterable, Identifiable, Codable {
    case zh, es, de, fr
    var id: String { rawValue }

    var native: String {
        switch self { case .zh: "中文"; case .es: "Español"; case .de: "Deutsch"; case .fr: "Français" }
    }
    var russian: String {
        switch self { case .zh: "китайский"; case .es: "испанский"; case .de: "немецкий"; case .fr: "французский" }
    }
    // Голос системы — запасной, если вдруг нет заранее озвученного файла
    var speechCode: String {
        switch self { case .zh: "zh-CN"; case .es: "es-ES"; case .de: "de-DE"; case .fr: "fr-FR" }
    }
}

enum PG {
    static let group = "group.dev.emil.polyglot.shared"
    static var defaults: UserDefaults { UserDefaults(suiteName: group) ?? .standard }

    static var lang: Lang {
        get { Lang(rawValue: defaults.string(forKey: "lang") ?? "") ?? .es }
        set { defaults.set(newValue.rawValue, forKey: "lang") }
    }

    static func storeURL(_ l: Lang) -> URL {
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("\(l.rawValue).json")
    }

    // База языка: стартовые фразы из приложения + прогресс из общего контейнера
    static func starter(_ l: Lang) -> [Item] {
        guard let url = Bundle.main.url(forResource: l.rawValue, withExtension: "json", subdirectory: "Content")
                ?? mainAppBundle?.url(forResource: l.rawValue, withExtension: "json", subdirectory: "Content"),
              let data = try? Data(contentsOf: url) else { return [] }
        return Content.load(data, prefix: l.rawValue)
    }

    static func store(_ l: Lang = lang) -> Store {
        let s = Store(url: storeURL(l), starter: starter(l))
        // Убираем английскую базу ядра, если она попала в файл при первом запуске
        s.items.removeAll { $0.id.hasPrefix("s:") }
        return s
    }

    // Из виджета ресурсы приложения лежат на два уровня выше
    static var mainAppBundle: Bundle? {
        let url = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        return Bundle(url: url)
    }

    static func audio(_ text: String, _ l: Lang = lang) -> URL? {
        let h = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        let name = String(h.prefix(24))
        return Bundle.main.url(forResource: name, withExtension: "m4a", subdirectory: "Audio/\(l.rawValue)")
    }

    static func upcoming(_ store: Store, count: Int, now: Date = Date()) -> [Item] {
        let tutor = Tutor(store: store)
        let candidates = tutor.due(now: now) + tutor.learned(now: now).shuffled() + tutor.fresh()
        let builder = QuizBuilder(store: store)
        var seen = Set<String>()
        let eligible = candidates.filter { builder.isQuizEligible($0.id, now: now) && seen.insert($0.id).inserted }
        return Array(eligible.prefix(count))
    }
}

// Озвучка: заранее записанный нейроголос из приложения, иначе системный
final class Voice {
    static let shared = Voice()
    private var player: AVAudioPlayer?
    private let synth = AVSpeechSynthesizer()

    func say(_ text: String, slow: Bool = false) {
        // После записи сессия выключена и в режиме measurement — возвращаем воспроизведение явно
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.duckOthers])
        try? session.setActive(true)
        player?.stop()
        synth.stopSpeaking(at: .immediate)
        if let url = PG.audio(text), let p = try? AVAudioPlayer(contentsOf: url) {
            p.enableRate = true
            p.rate = slow ? 0.75 : 1
            player = p
            p.play()
            return
        }
        // Робот-голос системы не включаем: все фразы озвучены заранее нейроголосом
    }
}

// MARK: стиль Gelato

enum Gel {
    static let cream = Color(red: 0.992, green: 0.988, blue: 0.933)
    static let navy = Color(red: 0.063, green: 0.149, blue: 0.278)
    static let yellow = Color(red: 0.996, green: 0.831, blue: 0.325)
    static let blue = Color(red: 0.157, green: 0.298, blue: 0.502)
    static let green = Color(red: 0.188, green: 0.451, blue: 0.290)
    static let red = Color(red: 0.765, green: 0.169, blue: 0.141)
    static func manrope(_ size: CGFloat, heavy: Bool = true) -> Font { .custom(heavy ? "Manrope-ExtraBold" : "Manrope-Medium", size: size) }
    static func hand(_ size: CGFloat) -> Font { .custom("BIPs", size: size) }
}

struct Awning: View {
    var body: some View {
        GeometryReader { g in
            let stripe: CGFloat = 16
            HStack(spacing: 0) {
                ForEach(0..<Int(ceil(g.size.width / stripe)), id: \.self) { i in
                    (i % 2 == 0 ? Gel.blue : Gel.cream).frame(width: stripe)
                }
            }
            .frame(height: 12)
            .mask(Scallops(stripe: stripe))
            .overlay(Scallops(stripe: stripe).stroke(Gel.navy, lineWidth: 1.5))
        }
        .frame(height: 12)
    }
}

struct Scallops: Shape {
    let stripe: CGFloat
    func path(in r: CGRect) -> Path {
        var p = Path()
        let top = r.height - 5
        p.move(to: .zero)
        p.addLine(to: CGPoint(x: r.width, y: 0))
        p.addLine(to: CGPoint(x: r.width, y: top))
        var x = r.width
        while x > 0 {
            let nx = max(0, x - stripe)
            p.addQuadCurve(to: CGPoint(x: nx, y: top), control: CGPoint(x: (x + nx) / 2, y: r.height + 4))
            x = nx
        }
        p.closeSubpath()
        return p
    }
}

struct GelButtonStyle: ButtonStyle {
    var primary = false
    var big = false
    var selected = false
    // fill — растянуть на доступную ширину (для рядов из равных кнопок)
    var fill = false
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Gel.manrope(big ? 18 : (compact ? 13 : 15)))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .foregroundStyle(Gel.navy)
            .padding(.horizontal, big ? 20 : (compact ? 8 : 14)).padding(.vertical, big ? 14 : 9)
            .frame(maxWidth: big || fill ? .infinity : nil)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(primary || selected ? Gel.yellow : Gel.cream))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Gel.navy, lineWidth: 2))
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Gel.navy).offset(y: configuration.isPressed ? 1 : 4))
            .offset(y: configuration.isPressed ? 3 : 0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct Paper: View {
    var size = "large"
    var body: some View {
        Gel.cream
            .overlay { if let img = UIImage(named: "bg_paper_\(size)") { Image(uiImage: img).resizable().scaledToFill().opacity(0.9) } }
            .clipped()
    }
}
