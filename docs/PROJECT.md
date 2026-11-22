# EnglishBar — карта проекта

Документ для продолжения разработки из нового окна. Обновляется после каждого изменения (правило — в `CLAUDE.md`).

## Что это
Личный тренажёр английского (цель — созвоны и видео без субтитров). Стиль — Gelato (кремовый, navy, Manrope).
- **Mac** — приложение в строке меню (`LSUIElement`), карточка с фразой, тесты, правила из домашки, плеер YouTube, сервер синхронизации.
- **iPhone** — приложение, виджеты, мини-тест на экране блокировки и в Dynamic Island (Live Activity).
- **Полиглот** — отдельное iPhone-приложение для zh/es/de/fr с заранее озвученными фразами.
- Статья: https://gelato.education/blog/svoe-prilozhenie-dlya-angliyskogo-s-claude

## Где что лежит
| Путь | Что |
|---|---|
| `Sources/EnglishBarCore/` | общее ядро (Mac и iPhone): модели, SRS, Store, тесты, тренер, Claude |
| `Sources/EnglishBar/` | Mac-приложение: `App.swift` (меню, таймеры, разбор), `QuizView`, `BarCard`, `RulesView`, `MaterialsView`, `GrammarInbox`, `Player`, `Services` (Kokoro, Whisper), `SyncServer` |
| `Tests/EnglishBarCoreTests/` | тесты ядра (Swift Testing), сейчас 64 |
| `ios/` | iPhone: `App/` (HomeView, PhoneQuizView, `VoiceDrill.swift` — голос и ввод, общий с Полиглотом, SyncClient, Notifier, IslandSweeper в App.swift), `Widget/` (виджеты, IslandWidget), `Shared/` (стиль, IslandQuiz, WidgetState, шрифты), `Shots/` (цель для рендера виджетов в PNG), `project.yml` (xcodegen) |
| `polyglot/` | `Content/*.json` (≈190 фраз на язык, с lit/exRu), `Audio/<lang>/`, `ios/`, `tools/` (генерация контента и аудио) |
| `design/` | фоны, иконка Gelato |
| `docs/superpowers/` | исходные спека и план v1 (20.11.2026) |
| `Scripts/` | `package.sh` (сборка .app), `test.sh` |

## Ключевые модули ядра
- `Models.swift` — `Item` (en, ru, example, exRu, lit, topic…).
- `SRS.swift` — интервальное повторение.
- `Store.swift` — `store.json`: items, память, log ответов (до 20 000), goals, plan, stats.
  `save()` сначала сливает с диском (лог объединением, цели по `updated`, статистика по максимуму) — пишут несколько процессов, без этого терялись цели и прогресс. Новые поля добавлять в `Snapshot` и в `mergeVolatile`.
  `Store.device` = `mac` / `phone`, статистика по ключу `device|день` хранится навсегда.
- `Tutor.swift` — выбор следующей фразы (доля цели, слабые темы раньше, сильные позже), `record(...)` пишет ответ в журнал.
- `QuizBuilder.swift` — сборка теста: доля цели, вставка слабых навыков, грамматика (перевод + «как построено»).
- `Coach.swift` — тренер: статистика тем/навыков, цели (до 3, общая доля 60%, id `title|start`, старые хранятся в истории), прогресс цели = 0.5·охват + 0.5·точность.
  Разбор Claude: после 20 ответов (не карточек), окно 3:00–6:00, запасной — если разбора не было 30 ч. Счётчик идёт и сверх 20. `Coach.apply` создаёт набор «Фокус от тренера». `Explainer` дописывает ru/how к упражнениям и lit/exRu к фразам.
- `AnswerCheck.swift` — проверка введённого перевода (регистр, пунктуация, апострофы, 1 опечатка на слово ≥ 4 букв) и выравнивание слов.
- `Pronunciation.swift` — оценка произношения 0–100 по распознаванию (good 1 / unsure 0.6 / bad 0, zh — по иероглифам), засчитано ≥ 70; `SpeechAttempt` — журнал.
- `SpeechListener.swift` (только iOS) — микрофон + `SFSpeechRecognizer`, строго на устройстве.
- Ловушки: `Item.traps/trapsRu` — почти правильные варианты, Claude дописывает их в `Explainer.step`; без них `QuizBuilder.options` берёт ближайшие по словам.
- Виды вопросов: + `typing` (написать перевод), `echo` (повторить за диктором). Мак: цикл с одним `speaking` и `typing`; телефон/Полиглот (`phoneVoice`): ~2 голосовых из 6. `QuizBuilder.ensureTyping` гарантирует `typing` ≥25% (минимум 1) вопросов теста, заменяя `reverse`/`meaning`/`listening`/`build`, но не голосовые и не слабые навыки (Полиглот потом меняет `typing` на `reverse`). `AnswerCheck.typed` прощает регистр, пунктуацию, одну опечатку в слове от 4 букв, артикли a/an/the и сокращения (`don't` = `do not`).
- `Grammar.swift` — правила и упражнения из скринов домашки.
- `Claude.swift` — вызов локального `claude -p`.

## ИИ, голос, речь — откуда берутся
- **Claude**: локальный CLI `claude -p` по подписке (`~/.local/bin/claude`, `/opt/homebrew/bin/claude`). Запуск с чистым окружением и `USER`, иначе не видит логин. API-ключей нет. На iPhone claude нет — всё через мак.
- **Голос**: Kokoro (onnx) через `uv run` и `Resources/kokoro_tts.py`, модель в `~/Library/Application Support/EnglishBar/kokoro/`, кеш — `voice-cache/`. Системного робот-голоса нет (убран специально). iPhone скачивает озвучку с мака (`/voice`), недостающее догружает по запросу.
- **Распознавание**: мак — `whisper-cli` + `ggml-base.en.bin` там же; iPhone и Полиглот — распознавание Apple офлайн (язык надо скачать в настройках диктовки), без ключей.
- **Ночной разбор** включает блок «Говорение» (если ≥ 5 попыток за 14 дней): `plan.speaking` и набор «Произношение от тренера».
- **Куки YouTube**: `Resources/chrome_cookies.py` (лог `chrome-import.log`).

## Данные
- Mac: `~/Library/Application Support/EnglishBar/` — `store.json`, `inbox/` (скрины домашки), `kokoro/`, `piper/`, `voice-cache/`, whisper-модель.
- `Store.speech` — попытки произношения (до 5 000, слияние по `t|id` в `mergeVolatile`); `CoachPlan.speaking`; `Item.traps/trapsRu` (при merge дозаполняются).
- iPhone: app group `group.dev.emil.englishbar.shared` (приложение + виджеты). Полиглот — `group.dev.emil.polyglot.shared`.

## Синхронизация Mac ↔ iPhone
- Mac поднимает Bonjour-сервис `_englishbar._tcp` (`SyncServer.swift`), доступ по заголовку `x-eb-code` (код показан в меню мака).
- Эндпоинты: `/sync` (телефон шлёт базу, получает объединённую), `/grammar-image` (POST скрина упражнения), `/voice` (POST, аудио фразы).
- iPhone синхронизируется при каждом открытии и после теста (`SyncClient.swift`, `lastEndpoint`).

## Сборка и запуск
```sh
./Scripts/test.sh                      # тесты ядра
./Scripts/package.sh                   # EnglishBar.app в корне репо (без Xcode)
open EnglishBar.app
cd ios && ./install.sh                 # iPhone по кабелю/Wi‑Fi; xcodegen + новый номер сборки
cd polyglot/ios && ./install.sh        # Полиглот
```
- Подпись: команда `AM52W8UUM7`, бесплатная — живёт 7 дней, переустанавливать раз в неделю.
- Bundle id: `dev.emil.englishbar` (mac), `dev.emil.englishbar.phone` (+ `.widget`), `dev.emil.englishbar.shots`, `dev.emil.polyglot.app` (+ `.widget`).
- Ошибки сборки iOS — `ios/build.log`. Если висит фоновый `xcodebuild` — убить.

## Скриншоты для статей
- Mac: snapshot-режим в `App.swift` рендерит `grammar.png` / `grammar-done.png` из реального store.
- iPhone-приложение: аргументы запуска `-shotTab`, `-shotFlip`, `-shotInfo`, `-shotQuiz` (в этом режиме нет запроса уведомлений).
- Виджеты: цель `EnglishBarShots` (условие `SHOTS`) пишет PNG в Documents симулятора.
- Рамки «как на айфоне»: `emils-smt/content/2026-11-21-english-bar/compose_phone.py`.

## Важные решения (не откатывать)
- `SpeechListener`: колбэки аудиотапа и распознавателя не создавать прямо в методах `@MainActor` — только через `nonisolated static`-фабрики, иначе краш в Swift 6 на аудиопотоке.
- Live Activity без alertConfiguration — иначе приходят уведомления. Раскрывается удержанием, тап открывает `englishbar://quiz`. Стартует на `scenePhase .inactive`, тумблер в настройках.
- Меню мака узкое: `limitWidth(menu, 46)` обрезает, полный текст в подсказке; текст разбора — только в подменю «Тренер».
- Смена цели — только с подтверждением; старые цели не удаляются.
- Окно теста на маке 540×600 (меньше — обрезается разбор).
- В тестах «Собери фразу» есть стирание и снятие слова тапом.
- Оценка произношения — распознавание Apple на устройстве. Azure Pronunciation Assessment пробовали — не принял карту; можно добавить поверх того же журнала.
- Мак — без лишнего голоса (в основном текстовые упражнения); голос с оценкой — на телефоне и в Полиглоте, ~2 из 6.
- Dynamic Island: после ответа сразу следующий вопрос и перевод прошлого, кнопок «Дальше/Хватит» нет. Без ответов остров живёт; после ≥1 ответа снимается через 2 мин тишины (BGAppRefresh `dev.emil.englishbar.island` + проверка при уходе из приложения) — iOS не сообщает о блокировке экрана.
- Полиглот: без упражнения на ввод (раскладки), вместо него «как сказать».
- Тишина при записи не считается попыткой произношения; «Не знаю» останавливает запись; пунктуация CJK и испанская (¿¡) не мешает проверке ввода.

## Открытые задачи
- Полиглот: средняя оценка произношения на главном экране (журнал уже пишется).
- Полиглот: курс «с нуля» по урокам — предложен, ждёт решения.

## Доступы
- Claude — подписка в локальном CLI. Apple — бесплатная команда разработчика в Xcode (вход пользователя). Других ключей и сервисов нет.
- Блог (gelato.education): репо `ai-platform-learn-gelato-blog`, пост в `src/lib/blog.ts`, картинки `public/blog/english-bar/`. Пуш в main → сборка Docker в GitHub → деплой на VM `pipo-prod` (`sudo -u emil /home/emil/deploy.sh`, аккаунт gcloud emiltmob4).

## Журнал изменений
- 2026-11-22 — краш при начале речи в голосовых упражнениях: ядро собирается в Swift 6, и замыкания `installTap`/`recognitionTask` внутри `@MainActor SpeechListener` наследовали изоляцию main — рантайм ронял приложение на первом аудиобуфере. Замыкания теперь строятся в `nonisolated static`-функциях; плюс проверка нулевого формата входа перед `installTap`.
- 2026-11-22 — «Напишите по-английски» реально попадает в тесты: раньше `typing` стоял в конце цикла видов, а тест на 8 вопросов минус 2–3 правила до него не доходил (особенно когда слабые навыки сдвигали цикл). Теперь ≥25% письменного перевода; проверка прощает артикли и сокращения.
- 2026-11-20 — v1 за день: Mac, ядро, iPhone, виджеты, Полиглот.
- 2026-11-21 — говорение с оценкой произношения (iPhone, Полиглот), «Напиши перевод», ловушки в вариантах, остров без кнопок, блок «Говорение» в разборе.
- 2026-11-21 — тренер и цели, ночной разбор, статистика, Dynamic Island, переводы в тестах, оборот карточки, статья в блоге, эта дока.
