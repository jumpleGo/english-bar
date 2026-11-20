# EnglishBar v1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Нативное macOS-приложение в статус-баре: фразы/слова, тест в один клик, память + SRS, слух (TTS), говорение (Whisper + claude), тест уровня, режим тишины.

**Architecture:** SwiftPM: библиотека `EnglishBarCore` (модели, SRS, хранилище, подбор, генерация тестов, тест уровня, клиент claude — без UI, покрыта тестами) и исполняемый `EnglishBar` (AppKit статус-бар + SwiftUI окна, TTS, запись, whisper). Скрипт `Scripts/package.sh` собирает `.app` с LSUIElement.

**Tech Stack:** Swift 6.3, SwiftPM, AppKit, SwiftUI, AVFoundation, XCTest/Swift Testing, `claude -p`, `whisper-cli` + ggml-base.en.

**Spec:** `docs/superpowers/specs/2026-11-20-english-bar-design.md`

## Global Constraints

- macOS 14+, сборка без Xcode (`swift build`).
- Без платных API. LLM — `claude -p` через `/usr/bin/env -i HOME=$HOME PATH=…`.
- Данные: `~/Library/Application Support/EnglishBar/` (store.json, cache).
- Комментарии в коде — на русском. Без `any`-подобных обходов типов.
- Тишина: при занятом микрофоне (созвон) и ручной «тишине» — ни ротации-всплытий, ни звука.
- Принудительный тест, видео, импорт материалов — НЕ в v1.

## Review Focus

- Нет `claude` / упал / вернул не-JSON → тест строится локально из базы, приложение не падает.
- Нет модели whisper / нет доступа к микрофону → понятное сообщение в окне, тест продолжается без речевого вопроса.
- Пустая база выученного (первый запуск) → тест «по пройденному» берёт новые элементы текущего уровня.
- Повреждённый store.json → бэкап и старт с чистого состояния, не краш.
- Ротация во время созвона → заголовок не меняется, звука нет.

---

### Task 1: Пакет, модели, стартовый контент
**Files:** `Package.swift`, `Sources/EnglishBarCore/Models.swift`, `Sources/EnglishBarCore/Resources/starter.json`, `Sources/EnglishBarCore/Content.swift`, `Tests/EnglishBarCoreTests/ContentTests.swift`
**Produces:** `enum Level: String, Codable, CaseIterable, Comparable {a2,b1,b2,c1}`, `enum ItemKind {word, phrase}`, `struct Item: Codable, Identifiable { id, kind, en, ru, example, topic, level }`, `Content.starter() -> [Item]` (≥120 элементов, ≥60 фраз для созвонов).
- [ ] Тест: starter не пуст, id уникальны, на каждый уровень ≥15 элементов, фраз ≥60.
- [ ] Реализация, `swift test` зелёный, commit.

### Task 2: SRS и хранилище
**Files:** `SRS.swift`, `Store.swift`, тесты `SRSTests.swift`, `StoreTests.swift`
**Produces:** `struct Memory: Codable { ease, interval(дни), reps, due: Date, lapses, seen }`, `SRS.review(_:quality:now:) -> Memory` (SM-2, quality 0…5), `struct Profile: Codable { level: Level?, enabledSets: Set<String>, rotationMinutes=10, silenceUntil: Date? }`, `final class Store { init(url:); items; memory[id]; profile; save() }` — битый файл → `.bak` и чистый старт.
- [ ] Тесты: правильный ответ увеличивает интервал (1 → 6 → ease*), ошибка сбрасывает reps и ставит due=now+10мин; битый JSON → store.json.bak существует, items == starter.
- [ ] Реализация, тесты, commit.

### Task 3: Подбор и генерация тестов (локально)
**Files:** `Tutor.swift`, `QuizBuilder.swift`, тесты
**Produces:** `Tutor.nextForBar(now:) -> Item` (приоритет: просроченные → новые своего уровня из включённых наборов), `enum QuestionKind {meaning, reverse, listening, build, speaking}`, `struct Question { id, kind, item, prompt, options:[String], answer:String }`, `QuizBuilder.quiz(scope: .learned|.topic(String), count:Int) -> [Question]`, `Tutor.record(itemId:, correct:)`.
- [ ] Тесты: пустая память → quiz(.learned) не пуст; варианты содержат ответ и уникальны; build — перемешанные слова фразы.
- [ ] Реализация, commit.

### Task 4: Тест уровня
**Files:** `LevelTest.swift`, тест
**Produces:** `struct LevelTest { mutating func next() -> Question?; mutating func answer(correct:Bool); var result: Level }` — адаптивно: старт b1, 2 верных подряд → вверх, ошибка → вниз, 12 вопросов, итог — максимальный уровень с ≥60% верных.
- [ ] Тесты: все верно → c1; всё неверно → a2.
- [ ] Реализация, commit.

### Task 5: Клиент claude + проверка речи
**Files:** `Claude.swift`, `SpeechJudge.swift`, тест на парсер
**Produces:** `Claude.ask(prompt:) async throws -> String`, `Claude.extractJSON(_:) -> Data?`, `SpeechJudge.judge(situation:, transcript:) async -> Judgement {score 0…5, better:String, note:String}` — при ошибке: локальная оценка по совпадению ключевых слов.
- [ ] Тест: extractJSON вытаскивает объект из текста с ```json-обёрткой и мусором.
- [ ] Реализация, commit.

### Task 6: Приложение — статус-бар, тишина, TTS
**Files:** `Sources/EnglishBar/App.swift`, `StatusController.swift`, `Silence.swift`, `Speaker.swift`
- Статус-бар: текст элемента (≤40 символов), меню: перевод+пример, «Произнести», «Пройти тест», «Тест по теме ▸», «Наборы ▸» (чекбоксы тем), «Тишина ▸ 1 час / до завтра / выкл», «Тест уровня», «Выход». Ротация по таймеру, пропуск при тишине/занятом микрофоне (CoreAudio `kAudioDevicePropertyDeviceIsRunningSomewhere`).
- [ ] `swift build` проходит, commit.

### Task 7: Окно теста, запись и whisper
**Files:** `QuizWindow.swift`, `Recorder.swift`, `Whisper.swift`, `Scripts/package.sh`, `Scripts/get-model.sh`
- SwiftUI-окно по вопросам каждого вида; listening — кнопка «прослушать»; speaking — запись → whisper-cli (ggml-base.en в Application Support) → SpeechJudge. Итог: X/Y + слабые места.
- [ ] `./Scripts/package.sh` собирает EnglishBar.app, приложение стартует, commit.
