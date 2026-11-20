import SwiftUI
import UIKit
import EnglishBarCore

// Палитра Gelato: кремовая бумага, тёмно-синие обводки, жёлтый акцент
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

// Полосатая маркиза Gelato с фестонами снизу
struct Awning: View {
    var body: some View {
        GeometryReader { g in
            let stripe: CGFloat = 16
            let count = Int(ceil(g.size.width / stripe))
            ZStack(alignment: .top) {
                HStack(spacing: 0) {
                    ForEach(0..<count, id: \.self) { i in
                        (i % 2 == 0 ? Gel.blue : Gel.cream).frame(width: stripe)
                    }
                }
                .frame(height: 12)
                .mask(Scallops(stripe: stripe))
                Scallops(stripe: stripe).stroke(Gel.navy, lineWidth: 1.5).frame(height: 12)
            }
        }
        .frame(height: 12)
    }
}

struct Scallops: Shape {
    let stripe: CGFloat
    func path(in r: CGRect) -> Path {
        var p = Path()
        let top: CGFloat = r.height - 5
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


// Кнопка в стиле Gelato для приложения: заливка, обводка, «тень-подставка»
struct GelButtonStyle: ButtonStyle {
    var primary = false
    var big = false
    // fill — на всю доступную ширину (ряды из равных кнопок), compact — мельче текст и поля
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
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(primary ? Gel.yellow : Gel.cream))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Gel.navy, lineWidth: 2))
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Gel.navy).offset(y: configuration.isPressed ? 1 : 4))
            .offset(y: configuration.isPressed ? 3 : 0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// Ролики с закреплённых каналов
enum Videos {
    static var watched: Set<String> {
        get { Set(Shared.defaults.stringArray(forKey: "phoneWatched") ?? []) }
        set { Shared.defaults.set(Array(Array(newValue).suffix(2000)), forKey: "phoneWatched") }
    }

    // Непросмотренные сначала, по очереди из всех включённых источников
    static func queue(_ store: Store) -> [YouTube.Video] {
        let lists = store.profile.sources.filter(\.enabled).map(\.videos)
        var out: [YouTube.Video] = []
        let maxLen = lists.map(\.count).max() ?? 0
        for i in 0..<maxLen { for l in lists where i < l.count { out.append(l[i]) } }
        let w = watched
        return out.filter { !w.contains($0.id) } + out.filter { w.contains($0.id) }
    }

    static func thumb(_ id: String, hq: Bool = false) -> URL {
        URL(string: "https://i.ytimg.com/vi/\(id)/\(hq ? "hqdefault" : "mqdefault").jpg")!
    }

    // Открыть в приложении YouTube (с Premium), иначе в браузере
    @available(iOSApplicationExtension, unavailable)
    static func open(_ id: String) {
        var w = watched; w.insert(id); watched = w
        let s = Shared.store(); s.bump("videos"); s.save()
        let app = URL(string: "youtube://watch?v=\(id)")!
        let web = URL(string: "https://www.youtube.com/watch?v=\(id)")!
        UIApplication.shared.open(app) { ok in if !ok { UIApplication.shared.open(web) } }
    }
}

// Карточка Gelato: кремовая плашка, синяя обводка, «тень-подставка»
struct GelCard<Content: View>: View {
    var radius: CGFloat = 20
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Gel.cream))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(Gel.navy, lineWidth: 2))
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Gel.navy).offset(y: 5))
    }
}
