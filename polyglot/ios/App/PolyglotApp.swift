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
        objectWillChange.send()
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
    @State private var pendingGoal: Goal?

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    langPicker
                    if state.store.items.isEmpty {
                        Text("Фразы для этого языка ещё готовятся — загляните чуть позже.").font(Gel.manrope(16, heavy: false))
                    }
                    coachCard
                    if let item = state.current { card(item) }
                    HStack(spacing: 8) {
                        Button { state.know() } label: { iconLabel("Знаю", "checkmark") }
                            .buttonStyle(GelButtonStyle(primary: true, fill: true, compact: true))
                        Button { state.hard() } label: { iconLabel("Сложно", "tortoise") }
                            .buttonStyle(GelButtonStyle(fill: true, compact: true))
                        Button { state.next() } label: { iconLabel("Дальше", "arrow.right") }
                            .buttonStyle(GelButtonStyle(fill: true, compact: true))
                    }
                    Button { startQuiz() } label: { Label("Микротест", systemImage: "play.fill") }
                        .buttonStyle(GelButtonStyle(primary: true, big: true))
                    HStack(spacing: 8) {
                        Button { startLevel() } label: {
                            Text(state.store.profile.level.map { "Уровень \(levelName($0))" } ?? "Определить уровень")
                        }
                        .buttonStyle(GelButtonStyle(fill: true, compact: true))
                        if state.store.profile.level != .a2 {
                            Button("С нуля") {
                                state.store.profile.level = .a2
                                state.save()
                                state.next()
                            }
                            .buttonStyle(GelButtonStyle(fill: true, compact: true))
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 34)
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
        .confirmationDialog("Уже есть цель", isPresented: Binding(get: { pendingGoal != nil }, set: { if !$0 { pendingGoal = nil } }), titleVisibility: .visible, presenting: pendingGoal) { g in
            if Coach(store: state.store).activeGoals().count < Store.maxGoals {
                Button("Добавить ещё одной целью") { state.store.addGoal(g, replace: false); state.save(); state.next() }
            }
            Button("Заменить текущие", role: .destructive) { state.store.addGoal(g, replace: true); state.save(); state.next() }
            Button("Отмена", role: .cancel) {}
        } message: { _ in
            Text("Сейчас: " + Coach(store: state.store).activeGoals().map(\.title).joined(separator: ", ") + ". Прогресс сохранится. Разные темы делят 60% тестов и качаются медленнее — лучше брать похожие.")
        }
        .fullScreenCover(item: $quiz) { run in
            PGQuizView(run: run) { quiz = nil; state.reload() }.environmentObject(state)
        }
    }

    // Четыре языка — равные кнопки во всю ширину, без скролла
    private var langPicker: some View {
        HStack(spacing: 8) {
            ForEach(Lang.allCases) { l in
                Button {
                    state.switchTo(l)
                    if state.needsLevel { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { startLevel() } }
                } label: { Text(l.native) }
                .buttonStyle(GelButtonStyle(selected: state.lang == l, fill: true, compact: true))
            }
        }
    }

    // Цель недели и подсказка тренера
    private var coachCard: some View {
        let coach = Coach(store: state.store)
        let topics = Array(Set(state.store.items.map(\.topic))).sorted()
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                if let g = coach.activeGoal() {
                    Text("Цель: \(g.title)").font(Gel.manrope(16)).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 8)
                    Text("\(Int(coach.goalProgress(g) * 100))%").font(Gel.manrope(16)).monospacedDigit()
                } else {
                    Text("Цель не выбрана").font(Gel.manrope(15))
                    Spacer(minLength: 8)
                }
                Menu {
                    ForEach(topics, id: \.self) { t in
                        Button(coach.title(ofTopic: t)) {
                            let g = Goal(title: coach.title(ofTopic: t), topics: [t], rules: [])
                            if coach.activeGoals().isEmpty { state.store.addGoal(g, replace: false); state.save(); state.next() } else { pendingGoal = g }
                        }
                    }
                    ForEach(coach.activeGoals(), id: \.id) { g in
                        Button("Завершить: \(g.title)", role: .destructive) { state.store.endGoal(g.id); state.save() }
                    }
                } label: { Text(coach.activeGoal() == nil ? "Выбрать" : "Сменить") }
                .buttonStyle(GelButtonStyle(compact: true))
            }
            if let g = coach.activeGoal() {
                ProgressView(value: coach.goalProgress(g)).tint(Gel.navy)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Gel.navy.opacity(0.35), lineWidth: 1.5))
    }

    private func iconLabel(_ t: String, _ icon: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 15, weight: .bold))
            Text(t)
        }
    }

    private func levelName(_ l: Level) -> String {
        switch l { case .a2: "A1–A2"; case .b1: "B1"; case .b2: "B2"; case .c1: "B2+" }
    }

    private func startQuiz() {
        var b = QuizBuilder(store: state.store)
        b.speakingEnabled = false
        b.phoneVoice = VoicePrefs.on(locale: state.lang.locale)
        // Ввод с клавиатуры в Полиглоте не даём (другие раскладки) — вместо него «как сказать»
        let qs = b.quiz(scope: .learned, count: 6, adaptive: true).map { $0.kind == .typing || $0.isTypedCloze ? b.question(.reverse, for: $0.item) : $0 }
        quiz = QuizRun(questions: qs, level: nil)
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
                .font(state.lang == .zh && !flip ? .system(size: 34, weight: .bold) : Gel.manrope(28))
                .fixedSize(horizontal: false, vertical: true)
            if let tr = item.tr, !flip { Text(tr).font(Gel.manrope(17, heavy: false)).foregroundStyle(Gel.blue) }
            if !item.example.isEmpty, !flip {
                Text(item.example).font(state.lang == .zh ? .system(size: 18, weight: .bold) : Gel.manrope(18)).foregroundStyle(Gel.blue)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Оборот: перевод, перевод примера и как построено
            if flip, let ex = item.exRu, !ex.isEmpty {
                Text(ex).font(Gel.manrope(18)).foregroundStyle(Gel.blue).fixedSize(horizontal: false, vertical: true)
            }
            if let lit = item.lit, flip { Text(lit).font(Gel.manrope(14, heavy: false)).opacity(0.7).fixedSize(horizontal: false, vertical: true) }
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
