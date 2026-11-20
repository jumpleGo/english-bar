import SwiftUI
import WidgetKit
import EnglishBarCore

@MainActor
final class PGState: ObservableObject {
    @Published var lang = PG.lang
    @Published var store = PG.store()
    @Published var current: Item?
    @Published var flipped = false
    private var recent: [String] = []

    var tutor: Tutor { Tutor(store: store) }
    var needsLevel: Bool { store.profile.level == nil && !store.items.isEmpty }

    func switchTo(_ l: Lang) {
        PG.lang = l
        lang = l
        store = PG.store(l)
        current = nil
        recent = []
        next()
        WidgetCenter.shared.reloadAllTimelines()
    }

    func reload() {
        store = PG.store(lang)
        if current == nil { next() }
    }

    func next() {
        if let c = current { recent = Array((recent + [c.id]).suffix(15)) }
        guard !store.items.isEmpty else { return }
        let it = tutor.nextForBar(now: Date(), excluding: Set(recent))
        tutor.markShown(it, now: Date())
        current = it
        flipped = false
        save()
    }

    func hard() {
        if let c = current { tutor.markHard(c.id) }
        next()
    }

    func know() {
        if let c = current { tutor.markKnown(c.id) }
        next()
    }

    func save() {
        store.save()
        WidgetCenter.shared.reloadAllTimelines()
    }
}

@main
struct PolyglotApp: App {
    @StateObject private var state = PGState()

    var body: some Scene {
        WindowGroup {
            PGHome().environmentObject(state)
        }
    }
}

struct PGHome: View {
    @EnvironmentObject var state: PGState
    @State private var quiz: QuizRun?

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    langPicker
                    if state.store.items.isEmpty {
                        Text("Фразы для этого языка ещё готовятся — загляните чуть позже.").font(Gel.manrope(16, heavy: false))
                    }
                    if let item = state.current { card(item) }
                    HStack(spacing: 12) {
                        Button { state.know() } label: { Label("Уже знаю", systemImage: "checkmark") }
                            .buttonStyle(GelButtonStyle(primary: true))
                        Button { state.hard() } label: { Label("Сложно", systemImage: "tortoise") }
                            .buttonStyle(GelButtonStyle())
                        Button { state.next() } label: { Label("Дальше", systemImage: "arrow.right") }
                            .buttonStyle(GelButtonStyle())
                        Spacer(minLength: 0)
                    }
                    Button { startQuiz() } label: { Label("Микротест", systemImage: "play.fill") }
                        .buttonStyle(GelButtonStyle(primary: true, big: true))
                    HStack(spacing: 12) {
                        Button { startLevel() } label: {
                            Text(state.store.profile.level.map { "Уровень \(levelName($0)) · проверить" } ?? "Определить уровень")
                        }
                        .buttonStyle(GelButtonStyle())
                        if state.store.profile.level == nil || state.store.profile.level != .a2 {
                            Button("Начинаю с нуля") {
                                state.store.profile.level = .a2
                                state.save()
                                state.next()
                            }
                            .buttonStyle(GelButtonStyle())
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 40)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
            Awning().frame(height: 12).ignoresSafeArea(edges: .top)
        }
        .background { Paper().ignoresSafeArea() }
        .foregroundStyle(Gel.navy)
        .onAppear {
            state.reload()
            if state.needsLevel { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { startLevel() } }
        }
        .fullScreenCover(item: $quiz) { run in
            PGQuizView(run: run) { quiz = nil; state.reload() }.environmentObject(state)
        }
    }

    private var langPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(Lang.allCases) { l in
                    Button {
                        state.switchTo(l)
                        if state.needsLevel { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { startLevel() } }
                    } label: { Text(l.native) }
                    .buttonStyle(GelButtonStyle(selected: state.lang == l))
                }
            }
            .padding(.vertical, 4).padding(.horizontal, 2)
        }
    }

    private func levelName(_ l: Level) -> String {
        switch l { case .a2: "A1–A2"; case .b1: "B1"; case .b2: "B2"; case .c1: "B2+" }
    }

    private func startQuiz() {
        var b = QuizBuilder(store: state.store)
        b.speakingEnabled = false
        quiz = QuizRun(questions: b.quiz(scope: .learned, count: 6), level: nil)
    }

    private func startLevel() {
        guard !state.store.items.isEmpty else { return }
        quiz = QuizRun(questions: [], level: LevelTest(items: state.store.items))
    }

    // Карточка: тап — перевод
    private func card(_ item: Item) -> some View {
        let flip = state.flipped
        return VStack(alignment: .leading, spacing: 10) {
            Text(flip ? item.ru : item.en)
                .font(state.lang == .zh && !flip ? .system(size: 34, weight: .bold) : Gel.manrope(28, heavy: !flip))
                .fixedSize(horizontal: false, vertical: true)
            if let tr = item.tr, !flip { Text(tr).font(Gel.manrope(17, heavy: false)).foregroundStyle(Gel.blue) }
            if !item.example.isEmpty, !flip {
                Text(item.example).font(state.lang == .zh ? .system(size: 18) : Gel.hand(21)).foregroundStyle(Gel.blue)
            }
            HStack(spacing: 10) {
                Button { Voice.shared.say(item.en) } label: { Image(systemName: "speaker.wave.2.fill") }
                    .buttonStyle(GelButtonStyle(primary: true))
                Button { Voice.shared.say(item.en, slow: true) } label: { Image(systemName: "tortoise.fill") }
                    .buttonStyle(GelButtonStyle())
                if !item.example.isEmpty {
                    Button { Voice.shared.say(item.example) } label: { Image(systemName: "text.quote") }
                        .buttonStyle(GelButtonStyle())
                }
            }
        }
        .padding(20)
        .padding(.top, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Gel.cream))
        .overlay(alignment: .top) {
            Awning().frame(height: 12).clipShape(UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26))
        }
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(Gel.navy, lineWidth: 3))
        .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Gel.navy).offset(y: 8))
        .onTapGesture { withAnimation(.easeInOut(duration: 0.3)) { state.flipped.toggle() } }
    }
}

struct QuizRun: Identifiable {
    let id = UUID()
    var questions: [Question]
    var level: LevelTest?
}
