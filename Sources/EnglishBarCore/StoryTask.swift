import Foundation

// «Расскажи историю»: несколько ещё не изученных слов из своих материалов,
// рассказ голосом и разбор: как использованы слова и какие ошибки в речи
public enum StoryTask {
    public static let wordCount = 5
    public static let minWords = 3
    public static let skill = "story"
    // Наборы тренера сделаны из ошибок, а не из материалов ученика
    static let coachSets: Set<String> = ["Фокус от тренера", "Произношение от тренера"]

    // Слова из своих материалов: сначала начатые, но не закреплённые, затем совсем новые
    public static func pickWords(store: Store, count: Int = wordCount, now: Date = Date()) -> [Item] {
        let own = Set(store.profile.customSets.filter { !coachSets.contains($0.value) }.keys)
        var seen = Set<String>()
        let pool = store.items.filter {
            own.contains($0.topic) && !$0.en.isEmpty && !$0.ru.isEmpty
                && $0.en.split(separator: " ").count <= 4
                && seen.insert($0.en.lowercased()).inserted
        }
        let fresh = pool.filter { (store.memory[$0.id]?.reps ?? 0) == 0 }.shuffled()
        let weak = pool.filter {
            guard let m = store.memory[$0.id] else { return false }
            return m.reps > 0 && !m.isConsolidated
        }.shuffled()
        let words = Array((weak + fresh).prefix(count))
        return words.count >= minWords ? words : []
    }

    public static func prompt(words: [Item], transcript: String) -> String {
        let list = words.map { "\"\($0.en)\" (\($0.ru))" }.joined(separator: ", ")
        return """
        You are an English speaking coach for a Russian speaker. The learner was asked to tell a short story out loud
        using these target words: \(list).
        Their speech, recognized by speech-to-text (ignore punctuation and capitalization, recognition may mishear words):
        "\(transcript)"
        Check each target word: was it used, and used correctly (meaning, grammar, collocation, form)?
        Strict rules for "used" and "ok": listing words, mentioning a word as a word ("the word X") or repeating the question does not count — set used=false.
        Set ok=true only if the word is used in a full grammatical sentence where its meaning is clear from the context.
        If the story has fewer than 3 full sentences, set ok=false for all words and say why in the summary.
        Then find every other real mistake in the speech: grammar, tenses, articles, prepositions, word choice, word order, unnatural phrasing.
        Do not report recognition artifacts or punctuation. Notes in Russian, short.
        Reply ONLY with JSON:
        {"score": 0-10,
         "words": [{"en": "target word as given", "used": true/false, "ok": true/false, "said": "fragment where it was used or empty", "better": "correct example sentence with this word", "note": "short note in Russian"}],
         "mistakes": [{"said": "learner's fragment", "better": "corrected fragment", "note": "why, in Russian"}],
         "story": "the whole story rewritten in natural correct English, close to what the learner meant",
         "summary": "2 sentences in Russian: what went well and what to work on"}
        """
    }

    // Режим «Вопросы»: на каждое слово — вопрос, в ответе слово нужно использовать
    public struct Question: Codable, Sendable, Equatable {
        public var en: String
        public var q: String
        public init(en: String, q: String) { self.en = en; self.q = q }
    }

    public static func questionsPrompt(words: [Item]) -> String {
        let list = words.map { "\"\($0.en)\" (\($0.ru))" }.joined(separator: ", ")
        return """
        You are an English speaking coach for a Russian speaker. For each target word write one short, natural conversational question
        (everyday life or work) that invites an answer where this word fits naturally. Do not put the word itself into the question.
        Target words: \(list).
        Reply ONLY with a JSON array: [{"en": "target word as given", "q": "question"}]
        """
    }

    public static func parseQuestions(_ raw: String, words: [Item]) -> [Question] {
        guard let data = Claude.extractJSON(raw),
              let got = try? JSONDecoder().decode([Question].self, from: data) else { return localQuestions(words) }
        // Вопрос на каждое слово по порядку; пропущенные модели — запасные
        return words.map { w in got.first { $0.en.lowercased() == w.en.lowercased() && !$0.q.isEmpty } ?? localQuestions([w])[0] }
    }

    public static func localQuestions(_ words: [Item]) -> [Question] {
        let templates = ["When did you last need \"%@\"? Tell me about it.",
                         "How would you use \"%@\" when talking about your work?",
                         "Describe a situation from your week where \"%@\" fits.",
                         "What would you tell a friend using \"%@\"?"]
        return words.enumerated().map { i, w in Question(en: w.en, q: String(format: templates[i % templates.count], w.en)) }
    }

    public static func answersPrompt(words: [Item], answers: [(question: Question, transcript: String)]) -> String {
        let pairs = answers.enumerated().map { i, a in
            "\(i + 1). Target word \"\(a.question.en)\". Question: \"\(a.question.q)\". Answer: \"\(a.transcript)\""
        }.joined(separator: "\n")
        return """
        You are an English speaking coach for a Russian speaker. The learner answered questions out loud and had to use the target word in each answer
        (target words: \(words.map { "\"\($0.en)\" (\($0.ru))" }.joined(separator: ", "))).
        Answers were recognized by speech-to-text (ignore punctuation and capitalization, recognition may mishear words):
        \(pairs)
        For each target word: was it used in its answer, and used correctly (meaning, grammar, collocation, form)? Does the answer fit the question?
        Strict rules for "used" and "ok": listing words, mentioning a word as a word ("the word X") or repeating the question does not count — set used=false.
        Set ok=true only if the word is used in a full grammatical sentence where its meaning is clear from the context.
        Then find every other real mistake: grammar, tenses, articles, prepositions, word choice, word order, unnatural phrasing.
        Do not report recognition artifacts or punctuation. Notes in Russian, short.
        Reply ONLY with JSON:
        {"score": 0-10,
         "words": [{"en": "target word as given", "used": true/false, "ok": true/false, "said": "fragment where it was used or empty", "better": "natural answer to the question using this word", "note": "short note in Russian"}],
         "mistakes": [{"said": "learner's fragment", "better": "corrected fragment", "note": "why, in Russian"}],
         "story": "",
         "summary": "2 sentences in Russian: what went well and what to work on"}
        """
    }

    public static func parse(_ raw: String) -> StoryReview? {
        guard let data = Claude.extractJSON(raw) else { return nil }
        return try? JSONDecoder().decode(StoryReview.self, from: data)
    }

    // Без ИИ: проверяем только, прозвучали ли слова (с учётом окончаний)
    public static func local(words: [Item], transcript: String) -> StoryReview {
        let heard = tokens(transcript)
        let checks = words.map { w -> StoryReview.Word in
            let used = tokens(w.en).allSatisfy { t in heard.contains { $0 == t || ($0.hasPrefix(t) && $0.count - t.count <= 3) } }
            return StoryReview.Word(en: w.en, used: used, ok: used, said: "", better: w.example,
                                    note: used ? "Слово прозвучало; правильность без Claude не проверить." : "Слово не прозвучало.")
        }
        let n = checks.filter(\.used).count
        return StoryReview(score: words.isEmpty ? 0 : n * 10 / words.count, words: checks, mistakes: [], story: "",
                           summary: "Использовано \(n) из \(words.count) слов. Ошибки в речи проверяет Claude — добавьте ключ в настройках.",
                           verified: false)
    }

    static func tokens(_ s: String) -> [String] {
        s.lowercased().components(separatedBy: CharacterSet.letters.union(CharacterSet(charactersIn: "'")).inverted).filter { !$0.isEmpty }
    }

    // Итог в память: верно использованное слово — верный ответ, остальные — ошибка;
    // без проверки ИИ прозвучавшее слово не засчитываем и не штрафуем
    // исправленные фрагменты речи уходят в «Фокус от тренера» на повторение
    public static func apply(_ review: StoryReview, words: [Item], store: Store, now: Date = Date()) {
        let tutor = Tutor(store: store)
        for w in words {
            let check = review.words.first { $0.en.lowercased() == w.en.lowercased() }
            if !review.verified && check?.used == true { continue }
            tutor.record(itemId: w.id, correct: check.map { $0.used && $0.ok } ?? false, skill: skill, now: now)
        }
        let focus = review.mistakes.compactMap { m -> Item? in
            let en = m.better.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !en.isEmpty, en.lowercased() != m.said.lowercased() else { return nil }
            return Item(id: "story:" + en.lowercased(), kind: .phrase, en: en, ru: m.note, example: m.said, topic: "", level: store.profile.level ?? .b1)
        }
        if !focus.isEmpty { store.addSet(title: "Фокус от тренера", items: focus) }
    }
}

public struct StoryReview: Codable, Sendable, Equatable {
    public struct Word: Codable, Sendable, Equatable {
        public var en: String
        public var used: Bool
        public var ok: Bool
        public var said: String
        public var better: String
        public var note: String
    }
    public struct Mistake: Codable, Sendable, Equatable {
        public var said: String
        public var better: String
        public var note: String
    }
    public var score: Int
    public var words: [Word]
    public var mistakes: [Mistake]
    public var story: String
    public var summary: String
    // Разбор от ИИ; локальная проверка слышит слова, но не правильность
    public var verified: Bool

    enum CodingKeys: String, CodingKey { case score, words, mistakes, story, summary }

    public init(score: Int, words: [Word], mistakes: [Mistake], story: String, summary: String, verified: Bool = true) {
        self.verified = verified
        self.score = score; self.words = words; self.mistakes = mistakes; self.story = story; self.summary = summary
    }

    // Модель иногда опускает поля — недостающие считаем пустыми
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        score = min(10, max(0, try c.decodeIfPresent(Int.self, forKey: .score) ?? 0))
        words = try c.decodeIfPresent([Word].self, forKey: .words) ?? []
        mistakes = try c.decodeIfPresent([Mistake].self, forKey: .mistakes) ?? []
        story = try c.decodeIfPresent(String.self, forKey: .story) ?? ""
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        verified = true
    }
}

extension StoryReview.Word {
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Keys.self)
        en = try c.decode(String.self, forKey: .en)
        used = try c.decodeIfPresent(Bool.self, forKey: .used) ?? false
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? false
        said = try c.decodeIfPresent(String.self, forKey: .said) ?? ""
        better = try c.decodeIfPresent(String.self, forKey: .better) ?? ""
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
    }
    enum Keys: String, CodingKey { case en, used, ok, said, better, note }
}
