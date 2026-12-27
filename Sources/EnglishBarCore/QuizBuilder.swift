import Foundation

public enum QuestionKind: String, Codable, Sendable {
    case meaning   // англ → выбрать перевод
    case reverse   // рус → выбрать английский
    case listening // услышать → выбрать перевод
    case build     // собрать фразу из слов
    case cloze     // вставить слово во фразу из материалов
    case speaking  // ответить голосом в ситуации
    case grammar   // упражнение на правило
    case typing    // рус → написать английский
    case echo      // повторить за диктором
}

public struct Question: Identifiable, Sendable {
    public let id = UUID()
    public var kind: QuestionKind
    public var item: Item
    public var prompt: String
    public var options: [String]
    public var answer: String
    // Задание тренировки «Порядок слов»: без лишних плиток, сверка по словам
    public var wordOrder = false
}

extension Question {
    // Пропуск без вариантов: слово нужно вписать
    public var isTypedCloze: Bool { kind == .cloze && options.isEmpty }
    // Навык для журнала: вписанный пропуск — отдельный навык уровня ввода
    public var skill: String { isTypedCloze ? "cloze-typed" : kind.rawValue }
    // Сколько плиток нужно собрать в «Собери фразу»: столько же, сколько слов-плиток во фразе
    public var buildLength: Int { QuizBuilder.buildWords(item.en).count }
    // Верно ли собрана фраза; в «Порядке слов» we're и were — разные слова
    public func buildIsCorrect(_ attempt: String) -> Bool {
        wordOrder ? QuizBuilder.wordOrderKeys(attempt) == QuizBuilder.wordOrderKeys(answer)
            : QuizBuilder.buildMatches(attempt, answer: answer)
    }
}

// Ступень элемента: узнать → вспомнить → воспроизвести самому
public enum Stage: Int, Sendable, Comparable {
    case recognize, recall, produce
    public static func < (a: Stage, b: Stage) -> Bool { a.rawValue < b.rawValue }
}

public enum QuizScope: Sendable, Equatable {
    case learned
    case topic(String)
}

public struct QuizBuilder {
    public let store: Store
    public var speakingEnabled = true
    // Телефон и Полиглот: голос с оценкой произношения, ~2 из 6
    public var phoneVoice = false
    // EnglishBar на iPhone: упор на говорение — голосом половина цикла
    public var voiceFocus = false
    public var listeningEnabled = true

    public init(store: Store) { self.store = store }

    public func isQuizEligible(_ id: String, now: Date) -> Bool {
        guard let memory = store.memory[id] else { return true }
        return memory.reps < 3 || memory.due <= now
    }

    public func stage(of itemId: String) -> Stage {
        guard let m = store.memory[itemId], m.reps > 0 || m.lapses > 0 else { return .recognize }
        if m.verify == true || m.reps >= 2 || m.interval >= 6 { return .produce }
        return .recall
    }

    // Собранная фраза верна, если слова совпали по порядку без учёта регистра и пунктуации
    public static func buildMatches(_ attempt: String, answer: String) -> Bool {
        AnswerCheck.normalize(attempt) == AnswerCheck.normalize(answer)
    }

    // «Собери вопрос»: только фраза из загруженного набора ученика; без подходящей фразы упражнения нет
    public func buildQuestion(now: Date = Date()) -> Question? {
        let candidates = store.items.filter { item in
            store.profile.customSets[item.topic] != nil && isQuizEligible(item.id, now: now)
        }
        guard let item = candidates.shuffled().first(where: {
            buildQuestion(for: $0) != nil
        }) else { return nil }
        return buildQuestion(for: item)
    }

    // Своя фраза от трёх слов, с переводом и без пропуска
    private func canBuild(_ item: Item) -> Bool {
        item.kind == .phrase
            && store.profile.customSets[item.topic] != nil
            && !item.en.contains("___")
            && !item.ru.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && Self.buildWords(item.en).count >= 3
    }

    func buildQuestion(for item: Item) -> Question? {
        guard canBuild(item) else { return nil }
        let tiles = buildTiles(for: item)
        var shuffled = tiles.shuffled()
        if shuffled == tiles && tiles.count > 1 { shuffled.reverse() }
        return Question(kind: .build, item: item, prompt: item.ru, options: shuffled, answer: item.en)
    }

    // Тренировка «Порядок слов»: только сборка своих предложений, без повторов; пусто — нечего собирать
    public func wordOrderQuiz(count: Int = 10, now: Date = Date()) -> [Question] {
        wordOrderItems().filter { isQuizEligible($0.id, now: now) }.shuffled().prefix(max(0, count)).map { item in
            let tiles = Self.ownTiles(item.en)
            return Question(kind: .build, item: item, prompt: item.ru, options: Self.wordOrderShuffle(tiles),
                            answer: item.en, wordOrder: true)
        }
    }

    // Текст вместо пустой серии: предложений нет или все отдыхают до срока повторения
    public func wordOrderEmptyText() -> String {
        wordOrderItems().isEmpty
            ? "Пока нечего собирать. Добавьте в материалы предложения от трёх слов с переводом — они появятся здесь."
            : "Все предложения уже повторены и вернутся по сроку. Чтобы продолжить сейчас, добавьте в материалы новые предложения от трёх слов."
    }

    // Предложения из загрузок ученика (наборы тренера — не его материалы); одинаковый текст берём один раз
    private func wordOrderItems() -> [Item] {
        var seen = Set<[String]>()
        return store.items.compactMap { source in
            var item = source
            // Перенос строки внутри предложения не должен склеить две плитки
            item.en = source.en.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            guard canBuild(item), !StoryTask.coachSets.contains(store.profile.customSets[item.topic] ?? ""),
                  seen.insert(Self.wordOrderKeys(item.en)).inserted else { return nil }
            return item
        }
    }

    static func wordOrderKeys(_ text: String) -> [String] { buildWords(text).map(clozeKey) }

    // Порядок на старте отличается от верного, если в предложении есть хотя бы два разных слова
    static func wordOrderShuffle(_ tiles: [String]) -> [String] {
        var out = tiles.shuffled()
        if out.map(clozeKey) == tiles.map(clozeKey),
           let other = out.firstIndex(where: { clozeKey($0) != clozeKey(out[0]) }) { out.swapAt(0, other) }
        return out
    }

    // Повтор после ошибки — вводом; правило и повтор за диктором не повторяем, в «Порядке слов» только сборка
    public func retryQuestion(for q: Question) -> Question? {
        if q.kind == .grammar || q.kind == .echo || q.wordOrder { return nil }
        return question(.typing, for: q.item)
    }

    public func upcoming(count: Int, now: Date = Date()) -> [Item] {
        let tutor = Tutor(store: store)
        var items = tutor.due(now: now).filter { store.profile.enabledSets.contains($0.topic) }
        items += tutor.learned(now: now).shuffled()
        items += tutor.fresh()
        var seen = Set<String>()
        return Array(items.filter { isQuizEligible($0.id, now: now) && seen.insert($0.id).inserted }.prefix(count))
    }

    // Точность последних ответов в тестах (без карточек и повторов); nil — данных мало
    public func recentAccuracy(window: Int = 30) -> Double? {
        let quizSkills = store.log.filter { !["card", "retry", "echo"].contains($0.skill) }.suffix(window)
        guard quizSkills.count >= 8 else { return nil }
        return Double(quizSkills.filter(\.ok).count) / Double(quizSkills.count)
    }

    // План теста по успехам: хорошо идёт — тест длиннее и больше нового, много ошибок — короче и больше повтора
    public func plan(base: Int) -> (count: Int, newShare: Double) {
        guard let acc = recentAccuracy() else { return (base, 0.35) }
        switch acc {
        case 0.85...: return (base + 4, 0.5)
        case 0.7..<0.85: return (base + 2, 0.4)
        case 0.5..<0.7: return (base, 0.25)
        default: return (max(5, base - 2), 0.15)
        }
    }

    // Верно отвеченное недавно отдыхает до срока: не долбим одно и то же каждый день
    public static let restHours = 20.0

    func resting(now: Date) -> Set<String> {
        let from = now.addingTimeInterval(-Self.restHours * 3600)
        var out = Set<String>()
        for a in store.log.reversed() {
            if a.t < from { break }
            if a.ok, !["card", "echo", "retry"].contains(a.skill) { out.insert(a.id) }
        }
        return out.filter { id in (store.memory[id]?.due ?? now) > now }
    }

    // adaptive — размер теста и доля нового по успехам ученика
    public func quiz(scope: QuizScope, count: Int, now: Date = Date(), adaptive: Bool = false) -> [Question] {
        let tutor = Tutor(store: store)
        let coach = Coach(store: store)
        let planned = adaptive && scope == .learned ? plan(base: count) : (count, 0.0)
        let count = planned.0
        let goal = scope == .learned ? coach.activeGoal(now: now) : nil
        var seen = Set<String>()
        func pick(_ item: Item) -> Bool {
            isQuizEligible(item.id, now: now) && seen.insert(item.id).inserted
        }
        var items: [Item]
        var goalDrills: [Question] = []
        // Заявленное «знаю» проверяем вводом в первую очередь
        let verifyItems = store.items.filter { store.memory[$0.id]?.verify == true }
        switch scope {
        case .learned:
            // Освоенные темы почти не спрашиваем, слабые — первыми
            let strong = coach.strongTopics(), weak = Set(coach.weakTopics())
            let learned = tutor.learned(now: now)
            let weakItems = learned.filter { weak.contains($0.topic) }.shuffled()
            let rest = learned.filter { !strong.contains($0.topic) }.shuffled()
            items = tutor.due(now: now) + weakItems + tutor.weakest(limit: count) + rest
            if let g = goal {
                // Доля цели: её фразы и упражнения на её правила
                let n = Int((Double(count) * g.share).rounded())
                let hasDrills = coach.goalDrills(g).contains { isQuizEligible($0.id, now: now) }
                let gi = coach.goalItems(g).filter { isQuizEligible($0.id, now: now) }
                let nd = hasDrills ? (gi.isEmpty ? n : n / 2) : 0
                if nd > 0 { goalDrills = grammarQuiz(ruleId: nil, count: nd, now: now, only: Set(g.rules)) }
                let mem = store.memory
                let goalPick = gi.sorted { a, b in
                    let ka = mem[a.id].map { $0.isMastered ? 2 : ($0.due <= now ? 0 : 1) } ?? 0
                    let kb = mem[b.id].map { $0.isMastered ? 2 : ($0.due <= now ? 0 : 1) } ?? 0
                    return ka < kb
                }.prefix(n - goalDrills.count)
                items = Array(goalPick) + items.filter { !coach.inGoal($0, g) }
            }
            // Отдыхающие и уже разобранные цели не дублируем
            if adaptive {
                let rest = resting(now: now)
                items = items.filter { !rest.contains($0.id) }
                // Доля нового: свежие элементы встают в начало, после заявленных «знаю»
                let nNew = Int((Double(count) * planned.1).rounded())
                let fresh = tutor.fresh().filter { item in
                    if let goal, coach.inGoal(item, goal) { return false }
                    return true
                }.prefix(nNew)
                let goalHead = goal == nil ? [] : Array(items.prefix { coach.inGoal($0, goal!) })
                items = goalHead + Array(fresh) + items.dropFirst(goalHead.count)
            }
            items = (verifyItems + items).filter(pick)
            if items.count < count {
                items += (tutor.fresh() + learned.shuffled()).filter { item in
                    if let goal, coach.inGoal(item, goal) { return false }
                    return pick(item)
                }
            }
        case .topic(let t):
            let all = store.items.filter { $0.topic == t }
            items = (all.filter { store.memory[$0.id] != nil }.shuffled() + all.shuffled()).filter(pick)
        }
        let picked = Array(items.prefix(count))
        // Чередуем виды вопросов, упор на слух и речь; слабые навыки — чаще
        var cycle: [QuestionKind] = phoneVoice && voiceFocus
            ? [.speaking, .echo, .meaning, .speaking, .typing, .listening]
            : phoneVoice
            ? [.listening, .echo, .meaning, .typing, .speaking, .reverse]
            : speakingEnabled
            ? [.listening, .meaning, .build, .speaking, .reverse, .typing]
            : [.listening, .meaning, .build, .reverse, .typing]
        if scope == .learned {
            for k in coach.weakSkills().prefix(2) where k != .grammar && ((k != .speaking && k != .echo) || speakingEnabled || phoneVoice) && (k != .echo || phoneVoice) {
                cycle.insert(k, at: 1); cycle.append(k)
            }
        }
        let extraGrammar = scope == .learned && goalDrills.isEmpty
            ? grammarQuiz(ruleId: nil, count: coach.weakSkills().contains(.grammar) ? 3 : 2, now: now) : []
        let grammar = goalDrills + extraGrammar
        let chosen = Array(picked.prefix(max(0, count - grammar.count)))
        var kinds = chosen.enumerated().map { i, item in
            var kind = cycle[i % cycle.count]
            if kind == .build && item.en.split(separator: " ").count < 3 { kind = .meaning }
            if kind == .speaking && item.kind == .word { kind = phoneVoice && voiceFocus ? .echo : .reverse }
            if kind == .listening && !listeningEnabled { kind = .meaning }
            return kind
        }
        let protected = Set(scope == .learned ? coach.weakSkills().prefix(2) : [])
        // Лестница: на ступени «воспроизвести» выбор из вариантов заменяем вводом; голос не трогаем
        kinds = zip(kinds, chosen).map { kind, item in
            if store.memory[item.id]?.verify == true { return kind == .speaking ? .speaking : .typing }
            if stage(of: item.id) == .produce, [.meaning, .reverse, .build].contains(kind), !protected.contains(kind) {
                return .typing
            }
            return kind
        }
        kinds = ensureTyping(kinds, protect: protected)
        // Последний навык по каждому элементу: один проход по журналу с конца
        var lastSkill: [String: String] = [:]
        for a in store.log.reversed() where lastSkill[a.id] == nil { lastSkill[a.id] = a.skill }
        // Тот же вид вопроса подряд не задаём
        var typedCloze: [Int: Question] = [:]
        for (i, item) in chosen.enumerated() where kinds[i].rawValue == lastSkill[item.id] && !protected.contains(kinds[i]) {
            switch kinds[i] {
            case .meaning: kinds[i] = listeningEnabled ? .listening : .reverse
            case .listening, .reverse: kinds[i] = .meaning
            case .typing: if let q = clozeQuestion(for: item, typed: true) { typedCloze[i] = q }
            default: break
            }
        }
        // Пропуск с вариантами занимает место выбора ответа, не сдвигая голос и слабые навыки
        let clozeLimit = max(1, Int((Double(kinds.count) * Self.clozeShare).rounded()))
        var clozeCount = kinds.filter { $0 == .cloze }.count + typedCloze.count
        let qs = zip(kinds, chosen).enumerated().map { i, pair in
            let (kind, item) = pair
            if let q = typedCloze[i] { return q }
            if clozeCount < clozeLimit, [.meaning, .reverse].contains(kind), !protected.contains(kind),
               let cloze = clozeQuestion(for: item) {
                clozeCount += 1
                return cloze
            }
            if kind == .build {
                return buildQuestion(for: item) ?? question(.meaning, for: item)
            }
            return question(kind, for: item)
        } + grammar
        return goal == nil ? qs : qs.shuffled()
    }

    // Доля пропусков в тесте
    public static let clozeShare = 0.25

    // Доля письменного перевода (рус → англ): в коротком тесте цикл до него не доходил
    public static let typingShare = 0.25

    // Гарантируем ~25% вопросов «напишите по-английски», равномерно по тесту; слабые навыки не вытесняем
    func ensureTyping(_ kinds: [QuestionKind], protect: Set<QuestionKind>) -> [QuestionKind] {
        guard !kinds.isEmpty else { return kinds }
        let need = max(1, Int((Double(kinds.count) * Self.typingShare).rounded()))
        var out = kinds
        var have = out.filter { $0 == .typing }.count
        guard have < need else { return out }
        // Сначала заменяем выбор английского (ближайший родственник); голосовые вопросы не трогаем
        let order: [QuestionKind] = [.reverse, .meaning, .listening, .build]
        let step = Double(out.count) / Double(need)
        for slot in 0..<need where have < need {
            let target = Int(Double(slot) * step + step / 2)
            if out[target] == .typing { continue }
            // Ищем ближайший к целевой позиции заменяемый вопрос
            let candidates = out.indices.filter { order.contains(out[$0]) && !protect.contains(out[$0]) }
                .sorted { a, b in
                    let da = abs(a - target), db = abs(b - target)
                    if da != db { return da < db }
                    return (order.firstIndex(of: out[a]) ?? 0) < (order.firstIndex(of: out[b]) ?? 0)
                }
            guard let i = candidates.first else { break }
            out[i] = .typing
            have += 1
        }
        return out
    }

    // Тест по правилам: просроченные и с ошибками — первыми, потом новые
    public func grammarQuiz(ruleId: String?, count: Int, now: Date = Date(), only: Set<String>? = nil) -> [Question] {
        let pool = store.drills.filter {
            (ruleId == nil || $0.ruleId == ruleId) && (only?.contains($0.ruleId) ?? true) && isQuizEligible($0.id, now: now)
        }
        let mem = store.memory
        let due = pool.filter { (mem[$0.id]?.due ?? .distantFuture) <= now }.shuffled()
        let fresh = pool.filter { mem[$0.id] == nil }.shuffled()
        let rest = pool.filter { mem[$0.id] != nil }.sorted { (mem[$0.id]?.lapses ?? 0) > (mem[$1.id]?.lapses ?? 0) }
        var seen = Set<String>()
        let picked = (due + fresh + rest).filter { seen.insert($0.id).inserted }.prefix(count)
        return picked.map { grammarQuestion($0) }
    }

    public func grammarQuestion(_ d: Drill) -> Question {
        // Упражнение как элемент: en — полное предложение, ru — перевод, example — почему так, lit — как построено
        let item = Item(id: d.id, kind: .phrase, en: d.full, ru: d.ru ?? "", example: d.explain, topic: "grammar", level: .b1, lit: d.how)
        return Question(kind: .grammar, item: item, prompt: d.prompt, options: d.options.shuffled(), answer: d.answer)
    }

    // «Найди ошибку»: верный вариант — ошибочный кусок, писать «Правильно: so did» нельзя
    public static func isFindMistake(_ q: Question) -> Bool {
        guard q.kind == .grammar else { return false }
        let p = q.prompt.lowercased()
        return p.contains("ошибк") || p.contains("mistake") || p.contains("error")
    }

    // Подпись после неверного ответа
    public static func reveal(_ q: Question) -> String {
        if isFindMistake(q) {
            let full = q.item.en
            return full.isEmpty || full == q.answer ? "Ошибка: \(q.answer)" : "Ошибка в «\(q.answer)». Верно: \(full)"
        }
        return "Правильно: \(q.answer)"
    }

    public func question(_ kind: QuestionKind, for item: Item) -> Question {
        switch kind {
        case .meaning, .listening:
            // Другая карточка с тем же английским — тоже верный ответ, в варианты её не берём
            let p = pool(for: item).filter { AnswerCheck.normalize($0.en) != AnswerCheck.normalize(item.en) }
            let opts = options(correct: item.ru, traps: item.trapsRu, from: p.map(\.ru), sameTopic: Set(p.filter { $0.topic == item.topic }.map(\.ru)))
            let prompt = kind == .meaning ? item.en : "Прослушайте и выберите перевод"
            return Question(kind: kind, item: item, prompt: prompt, options: opts, answer: item.ru)
        case .reverse:
            let p = pool(for: item).filter { AnswerCheck.normalize($0.ru) != AnswerCheck.normalize(item.ru) }
            let opts = options(correct: item.en, traps: item.traps, from: p.map(\.en), sameTopic: Set(p.filter { $0.topic == item.topic }.map(\.en)))
            return Question(kind: kind, item: item, prompt: item.ru, options: opts, answer: item.en)
        case .build:
            let tiles = buildTiles(for: item)
            var shuffled = tiles.shuffled()
            if shuffled == tiles && tiles.count > 1 { shuffled.reverse() }
            return Question(kind: kind, item: item, prompt: item.ru, options: shuffled, answer: item.en)
        case .cloze:
            return clozeQuestion(for: item) ?? question(.meaning, for: item)
        case .grammar:
            if let d = store.drills.first(where: { $0.id == item.id }) { return grammarQuestion(d) }
            return question(.meaning, for: item)
        case .typing:
            return Question(kind: kind, item: item, prompt: item.ru, options: [], answer: item.en)
        case .echo:
            return Question(kind: kind, item: item, prompt: "Повторите за диктором", options: [], answer: item.en)
        case .speaking:
            let prompt = "Скажите по-английски: «\(item.ru)»"
            return Question(kind: kind, item: item, prompt: prompt, options: [], answer: item.en)
        }
    }

    // Слова фразы без краевой пунктуации; отдельные тире и знаки плитками не считаются
    static func buildWords(_ en: String) -> [String] {
        en.split(separator: " ")
            .map { $0.trimmingCharacters(in: CharacterSet.alphanumerics.inverted) }
            .filter { !$0.isEmpty }
    }

    // Плитки самой фразы: без краевой пунктуации и подсказки заглавной буквой
    static func ownTiles(_ en: String) -> [String] {
        var words = buildWords(en)
        if let first = words.first, first != "I", !first.hasPrefix("I'"), !first.hasPrefix("I’"),
           first.count == 1 || first != first.uppercased() {
            words[0] = first.prefix(1).lowercased() + first.dropFirst()
        }
        return words
    }

    // Плитки «Собери фразу»: слова фразы плюс до двух лишних
    func buildTiles(for item: Item) -> [String] {
        let words = Self.ownTiles(item.en)
        guard words.count >= 3 else { return words }
        let own = Set(words.map { AnswerCheck.normalize($0).joined() })
        var taken = own
        // Источник 1: слова ловушек, сначала похожие на слова фразы
        let trapWords = (item.traps ?? []).flatMap { AnswerCheck.normalize($0) }.filter { !own.contains($0) }
        let close = trapWords.filter { t in own.contains { AnswerCheck.distance($0, t) <= 3 } }
        var extra: [String] = []
        for w in close + trapWords where extra.count < 2 && taken.insert(w).inserted { extra.append(w) }
        // Источник 2: смысловые слова других материалов с тем же окончанием
        if extra.count < 2 {
            let tails = Set(own.filter { $0.count >= 2 }.map { String($0.suffix(2)) })
            let others = pool(for: item).flatMap { Self.clozeWords(in: $0.en).map(\.word) }
                .filter { Self.clozeContentWord($0) }
                .map { Self.clozeKey($0) }
                .filter { $0.count >= 2 && tails.contains(String($0.suffix(2))) }
                .shuffled()
            for w in others where extra.count < 2 && taken.insert(AnswerCheck.normalize(w).joined()).inserted { extra.append(w) }
        }
        return words + extra
    }

    // Английские слова с сокращениями и дефисами; диапазоны сохраняют пунктуацию и пробелы фразы.
    private static let clozeWordPattern = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}])[A-Za-z]+(?:['’\-][A-Za-z]+)*(?![\p{L}\p{N}])"#
    )

    // Артикли, предлоги и служебные слова не выбираем, если есть смысловое слово.
    private static let clozeFunctionWords = Set("""
        a an the about above across after against along among around as at before behind below
        beneath beside between beyond by despite down during except for from in inside into like
        near of off on onto out outside over past since through throughout till to toward towards
        under underneath until up upon via with within without i me my mine we us our ours you
        your yours he him his she her hers it its they them their theirs am is are was were be been
        being do does did have has had can could may might must shall should will would and or but
        if that this these those
        """.split(whereSeparator: { $0.isWhitespace }).map(String.init))

    private static func clozeWords(in text: String) -> [(word: String, range: Range<String.Index>)] {
        clozeWordPattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let range = Range(match.range, in: text) else { return nil }
            return (String(text[range]), range)
        }
    }

    private static func clozeKey(_ word: String) -> String {
        word.lowercased().replacingOccurrences(of: "’", with: "'")
    }

    private static func clozeContentWord(_ word: String) -> Bool {
        let key = clozeKey(word)
        // Сокращения местоимений и вспомогательных глаголов тоже служебные.
        if AnswerCheck.contractions[AnswerCheck.normalize(word).joined()] != nil { return false }
        let base = key.split(separator: "'").first.map(String.init) ?? key
        return !clozeFunctionWords.contains(base)
    }

    func clozeQuestion(for item: Item, typed: Bool = false) -> Question? {
        guard store.profile.customSets[item.topic] != nil,
              item.kind == .phrase, !item.en.contains("___") else { return nil }
        let words = Self.clozeWords(in: item.en)
        guard words.count >= 3 else { return nil }
        let content = words.filter { Self.clozeContentWord($0.word) }
        guard !content.isEmpty else { return nil }
        let counts = Dictionary(words.map { (Self.clozeKey($0.word), 1) }, uniquingKeysWith: +)
        let unique = content.filter { counts[Self.clozeKey($0.word)] == 1 }
        guard let omitted = (unique.isEmpty ? content : unique).randomElement() else { return nil }
        // Меняем один диапазон: повторяющееся слово не превращается в несколько пропусков.
        let prompt = item.en.replacingCharacters(in: omitted.range, with: "___")
        if typed { return Question(kind: .cloze, item: item, prompt: prompt, options: [], answer: omitted.word) }
        // Варианты только из других материалов, без ловушек или вызова ИИ.
        let phraseKeys = Set(words.map { Self.clozeKey($0.word) })
        let alternatives = store.items.filter { $0.id != item.id && store.profile.customSets[$0.topic] != nil }
            .flatMap { Self.clozeWords(in: $0.en).map(\.word) }
            .filter { Self.clozeContentWord($0) && !phraseKeys.contains(Self.clozeKey($0)) }
        let opts = options(correct: omitted.word, traps: nil, from: alternatives)
        guard opts.count >= 2 else { return nil }
        return Question(kind: .cloze, item: item, prompt: prompt, options: opts, answer: omitted.word)
    }

    // Кандидаты в варианты: того же вида (слово/фраза), кроме самой карточки
    func pool(for item: Item) -> [Item] {
        store.items.filter { $0.kind == item.kind && $0.id != item.id }
    }

    // Насколько вариант похож на правильный ответ: общие слова и корни, длина, число слов, тот же набор
    static func similarity(_ s: String, to correct: String, sameTopic: Bool) -> Double {
        let a = AnswerCheck.normalize(correct), b = AnswerCheck.normalize(s)
        guard !a.isEmpty, !b.isEmpty else { return -10 }
        // Корень — первые 4 буквы: «опаздываю»/«опоздал» не совпадут, но «running»/«run» и падежи — да
        let stem: (String) -> String = { String($0.prefix(4)) }
        let shared = Double(Set(a).intersection(b).count)
        let stems = Double(Set(a.map(stem)).intersection(b.map(stem)).count)
        let la = Double(correct.count), lb = Double(s.count)
        let lenGap = abs(la - lb) / max(la, lb)
        let wordGap = Double(abs(a.count - b.count))
        // Окончание последнего слова — грубая замена части речи и формы (-ing, -ed, -ться, -ние)
        let tail = a.last.map { String($0.suffix(2)) } == b.last.map { String($0.suffix(2)) } ? 1.0 : 0
        return shared * 3 + stems * 1.5 + (sameTopic ? 2 : 0) + tail - lenGap * 4 - wordGap
    }

    // Варианты: часть ловушек от Claude (каждый раз разные), остальное — похожие, но не похожие друг на друга
    func options(correct: String, traps: [String]?, from all: [String], sameTopic: Set<String> = []) -> [String] {
        let key = AnswerCheck.normalize(correct)
        var used: Set<[String]> = [key]
        var valid: [String] = []
        for t in traps ?? [] where used.insert(AnswerCheck.normalize(t)).inserted { valid.append(t) }
        valid.shuffle()
        let takeTraps = valid.count >= 4 ? 3 : min(2, valid.count)
        var picked = Array(valid.prefix(takeTraps))
        // Небольшой шум разводит равные по похожести; берём 30 лучших кандидатов
        var seen = used
        var ranked = Array(Set(all)).filter { seen.insert(AnswerCheck.normalize($0)).inserted }
            .map { ($0, Self.similarity($0, to: correct, sameTopic: sameTopic.contains($0)) + Double.random(in: 0..<0.3)) }
            .sorted { $0.1 > $1.1 }
            .prefix(30)
            .map { $0 }
        // Жадно: штраф за похожесть на уже выбранные, чтобы варианты не дублировали друг друга
        while picked.count < 3 && !ranked.isEmpty {
            let scored = ranked.indices.map { i -> (Int, Double) in
                // Непохожесть не поощряем: штраф только за сходство
                let penalty = max(0, picked.map { Self.similarity(ranked[i].0, to: $0, sameTopic: false) }.max() ?? 0)
                return (i, ranked[i].1 - 0.5 * penalty)
            }
            guard let best = scored.max(by: { $0.1 < $1.1 }) else { break }
            picked.append(ranked.remove(at: best.0).0)
        }
        // Пул пуст — добираем оставшимися ловушками
        for t in valid.dropFirst(takeTraps) where picked.count < 3 { picked.append(t) }
        return ([correct] + picked).shuffled()
    }
}
