# Говорение, ввод перевода, ловушки, Dynamic Island — план

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans. Шаги — чекбоксы.

**Goal:** голосовые упражнения с оценкой произношения на iPhone и в Полиглоте, упражнение «Напиши перевод», похожие варианты ответа, остров без кнопок и с автоснятием, блок «Говорение» в ночном разборе.

**Architecture:** чистая логика (сверка ввода, оценка произношения, ловушки, журнал) — в `EnglishBarCore` с тестами; распознавание `SFSpeechRecognizer` — в ядре под `#if os(iOS)`, его используют оба iPhone-приложения; UI — в приложениях.

**Tech Stack:** Swift 6, SwiftUI, Speech, AVFoundation, ActivityKit, Swift Testing.

**Spec:** `docs/superpowers/specs/2026-11-21-speaking-pronunciation-design.md`

## Global Constraints
- Комментарии в коде — по-русски. Без `any`-подобных обходов типов.
- Новые поля `Snapshot` — в `init(from:)` через `decodeIfPresent` и в `mergeVolatile`.
- Засчитано: произношение ≥ 70; ввод — точное совпадение после нормализации или ≤ 1 опечатки на слово.
- Языки речи: en-US, zh-CN, es-ES, de-DE, fr-FR; `requiresOnDeviceRecognition = true`.
- Мак: доля голоса не растёт. Телефон и Полиглот: ~2 голосовых из 6.
- Остров: после ответа сразу следующий вопрос + перевод прошлого; ≥1 ответ и 2 минуты без ответов — снять.
- После всего — `docs/PROJECT.md` (модули, данные, решения, журнал), `./Scripts/test.sh` зелёный.

## Review Focus
- Пустая распознанная строка / тишина → оценка 0, текст «Не расслышал», без падения. (Task 3 тест)
- Китайский без пробелов → сверка по иероглифам. (Task 3 тест)
- Фраза с апострофами `I’m` vs `I'm`, точкой и запятыми при вводе → засчитано. (Task 1 тест)
- Ловушки совпадают с правильным ответом или повторяются → отфильтровать, добрать ближайшими. (Task 2 тест)
- Старый `store.json` без новых полей читается. (Task 3 тест)

---

### Task 1: «Напиши перевод» — ядро
**Files:** Modify `Sources/EnglishBarCore/QuizBuilder.swift`; Create `Sources/EnglishBarCore/AnswerCheck.swift`; Test `Tests/EnglishBarCoreTests/AnswerCheckTests.swift`
**Produces:**
- `QuestionKind.typing`, `QuestionKind.echo` (повтори за диктором — используется в Task 3).
- `enum AnswerCheck { static func normalize(_ s: String) -> [String]; static func typed(_ input: String, expected: String) -> TypedResult }`
- `struct TypedResult: Sendable { ok: Bool; typo: Bool; words: [(String, Bool)] }` — слова эталона и совпало ли.
- `question(.typing, for:)` → prompt = `item.ru`, options = [], answer = `item.en`.
- [ ] Тесты: `typed("im running late", expected: "I’m running late.")` ok; `typed("I'm runing late", …)` ok && typo; `typed("I am late", …)` !ok, words[1].1 == false; пустой ввод → !ok.
- [ ] Реализация: нормализация — lowercased, `’`→`'`, убрать `.,!?;:"«»`, `'` удалить, сжать пробелы; опечатка — расстояние Левенштейна ≤ 1 при длине слова ≥ 4.
- [ ] Цикл мака: `[.listening, .meaning, .build, .speaking, .reverse, .typing]` (голос не растёт). Слова (`item.kind == .word`) для `.typing` — разрешены.
- [ ] `./Scripts/test.sh` зелёный, коммит.

### Task 2: Ловушки
**Files:** `Models.swift`, `QuizBuilder.swift`, `Coach.swift` (Explainer); Test `Tests/EnglishBarCoreTests/TrapsTests.swift`
**Produces:** `Item.traps: [String]?` (английские), `Item.trapsRu: [String]?` (русские); `QuizBuilder.options(correct:traps:from:) -> [String]` (internal для тестов); `Explainer.trapsPrompt(_:) / applyTraps(_:to:)`.
- [ ] Тесты: с `traps` = 3 разных → варианты = правильный + эти 3; ловушка == правильному или дубль — отброшена и добрана ближайшей; без ловушек ближайшие по общим словам (фраза «I'm running late» из пула выбирает «I'm running out» раньше «See you tomorrow»).
- [ ] Ближайшие: сортировка по числу общих нормализованных слов, затем по разнице длины; из топ-6 случайные 3.
- [ ] Explainer.step: после lit/exRu — до 40 встреченных фраз без `traps`; промпт: «3 wrong options that differ in one detail (tense, preposition, article, word order, close word), same length; plus their Russian versions likewise close to ru». JSON `[{"id","traps":[..],"trapsRu":[..]}]`.
- [ ] `.meaning/.listening` берут `trapsRu`, `.reverse` — `traps`. Остров (Task 5) тоже.
- [ ] Тесты, коммит.

### Task 3: Произношение — ядро и журнал
**Files:** Create `Sources/EnglishBarCore/Pronunciation.swift`, `Sources/EnglishBarCore/SpeechListener.swift` (`#if os(iOS)`); Modify `Store.swift`, `QuizBuilder.swift`; Test `Tests/EnglishBarCoreTests/PronunciationTests.swift`
**Produces:**
- `struct HeardWord: Sendable { text: String; confidence: Float }`
- `struct SpokenWord: Codable, Hashable, Sendable { word: String; heard: String?; grade: Grade }`, `enum Grade: String, Codable { good, unsure, bad }` (уверенность ≥ 0.7 good, иначе unsure; не совпало — bad).
- `enum Pronunciation { static func score(expected: String, heard: [HeardWord], lang: String) -> (score: Int, words: [SpokenWord]) }` — выравнивание LCS по нормализованным словам (`AnswerCheck.normalize`); для `zh` — по символам. score = round(100 · Σ(good 1, unsure 0.6) / count эталона).
- `struct SpeechAttempt: Codable, Hashable, Sendable { t: Date; id: String; lang: String; score: Int; heard: String; weak: [String] }`; `Store.speech: [SpeechAttempt]` (лимит 5 000, слияние по `t|id`).
- `QuizBuilder.voice: VoiceMode` — `.mac` (как сейчас), `.phone` (цикл `[.listening, .echo, .meaning, .typing, .speaking, .reverse]`), `.off`. Старое `speakingEnabled = false` ⇒ `.off`. `question(.echo, …)`: prompt «Повторите за диктором», answer `item.en`.
- `SpeechListener` (iOS, `@MainActor final class`, ObservableObject): `start(locale:)`, `stop() async -> [HeardWord]`, `static func available(locale:) -> Bool`, `static func requestAccess() async -> Bool` (микрофон + распознавание).
- [ ] Тесты: всё сказано уверенно → 100; одно слово пропущено из 4 → 75, его grade bad; тишина → 0; zh «我很好» vs heard «我好» → 67; старый JSON без `speech` декодируется; merge двух сторов объединяет попытки без дублей.
- [ ] Реализация, тесты, коммит.

### Task 4: Говорение в ночном разборе
**Files:** `Coach.swift`; Test `CoachTests.swift`
- [ ] `Coach.speechStats() -> (avg: Int, weakWords: [(String, Int)], strong: [String])` — за 14 дней: средняя, слова с ≥2 провалами (топ-20), слова ≥3 раза good.
- [ ] `reviewPrompt` дописывает блок `Speaking (on-device recognition, 0-100): avg …; often misheard: …; solid: …` и в JSON-ответ `"speaking":{"summary":"2 предложения по-русски: что звучит плохо, какой звук вероятно виноват, как тренировать","items":[...]}` — 6–10 фраз с похожими звуками/словами из тем ученика.
- [ ] `apply`: `speaking.summary` → `CoachPlan.speaking: String?` (новое поле, decodeIfPresent); `speaking.items` → набор «Произношение от тренера».
- [ ] Блок появляется только если попыток ≥ 5. Тест: промпт содержит «often misheard» при 5 попытках; apply создаёт набор. Коммит.

### Task 5: iPhone — тест и остров
**Files:** `ios/App/PhoneQuizView.swift`, `ios/App/Info.plist` (`NSMicrophoneUsageDescription`, `NSSpeechRecognitionUsageDescription`), место сборки теста (`QuizBuilder` с `.voice = .phone`, `.off` если нет доступа/беззвучный), `ios/App/HomeView.swift` (строка «Произношение: средняя N» + `plan.speaking`), `ios/Shared/IslandQuiz.swift`, `ios/Widget/IslandWidget.swift`, `ios/App/App.swift`.
- [ ] `.typing`: TextField (англ. клавиатура, без автокоррекции) + «Проверить»; результат — слова эталона зелёным/красным, пометка «опечатка».
- [ ] `.echo/.speaking`: кнопка микрофона (держать или тап-старт/стоп), после — эталон со словами по цвету, оценка, кнопка «Ещё раз» (новая попытка тоже пишется), озвучка эталона. `Tutor.record(skill: kind.rawValue, correct: score ≥ 70)`, `store.speech.append`.
- [ ] Остров: `ContentState` + `prev: String?` (строка «✓ / ✗ en — ru»), `lastAnswer: Date?`. `IslandAnswerIntent` записывает ответ и сразу ставит новый вопрос; убрать `IslandNextIntent`, кнопки «Дальше/Хватит» и `IslandStopIntent` из UI. Варианты через ловушки (3 шт.).
- [ ] Автоснятие: в `IslandAnswerIntent` после update — `a.end(content, dismissalPolicy: .after(now + 120))` нельзя (конец обновлений), поэтому: `staleDate = now + 120`; при `scenePhase` приложения и в каждом intent — если `total ≥ 1` и `lastAnswer + 120 < now` → `end(.immediate)`; плюс `BGAppRefreshTask` `dev.emil.englishbar.island` на +2 мин, который делает ту же проверку. При `total == 0` не трогаем.
- [ ] Сборка `cd ios && ./install.sh`, ручная проверка на устройстве. Коммит.

### Task 6: Полиглот
**Files:** `polyglot/ios/App/PGQuizView.swift`, где строится микротест (`.voice = .phone`), `polyglot/ios/App/Info.plist`, `PolyglotApp.swift` (средняя оценка на главном).
- [ ] Те же экраны `.echo/.speaking` с `SpeechListener(locale:)` по языку; `.typing` не используем (раскладки) → заменяем `.reverse`.
- [ ] Язык без on-device модели → `.off`, подсказка «Скачайте язык в Настройках → Основные → Клавиатура/Диктовка».
- [ ] `cd polyglot/ios && ./install.sh`. Коммит.

### Task 7: Мак
**Files:** `Sources/EnglishBar/QuizView.swift`
- [ ] Экран `.typing` (TextField + результат как в Task 5). `.echo` на маке не выдаётся. Варианты — с ловушками (из ядра). `./Scripts/package.sh`, проверить окно теста. Коммит.

### Task 8: Документация
- [ ] `docs/PROJECT.md`: модули (`AnswerCheck`, `Pronunciation`, `SpeechListener`), данные (`Item.traps/trapsRu`, `Store.speech`, `CoachPlan.speaking`), решения (Azure отклонён; остров без кнопок, снятие через 2 мин; мак без доп. голоса), журнал 2026-11-21. Коммит.
