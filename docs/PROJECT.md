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
| `Tests/EnglishBarCoreTests/` | тесты ядра (Swift Testing), сейчас 44 |
| `ios/` | iPhone: `App/` (HomeView, PhoneQuizView, SyncClient, Notifier), `Widget/` (виджеты, IslandWidget), `Shared/` (стиль, IslandQuiz, WidgetState, шрифты), `Shots/` (цель для рендера виджетов в PNG), `project.yml` (xcodegen) |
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
- `Grammar.swift` — правила и упражнения из скринов домашки.
- `Claude.swift` — вызов локального `claude -p`.

## ИИ, голос, речь — откуда берутся
- **Claude**: локальный CLI `claude -p` по подписке (`~/.local/bin/claude`, `/opt/homebrew/bin/claude`). Запуск с чистым окружением и `USER`, иначе не видит логин. API-ключей нет. На iPhone claude нет — всё через мак.
- **Голос**: Kokoro (onnx) через `uv run` и `Resources/kokoro_tts.py`, модель в `~/Library/Application Support/EnglishBar/kokoro/`, кеш — `voice-cache/`. Системного робот-голоса нет (убран специально). iPhone скачивает озвучку с мака (`/voice`), недостающее догружает по запросу.
- **Распознавание**: `whisper-cli` + `ggml-base.en.bin` там же.
- **Куки YouTube**: `Resources/chrome_cookies.py` (лог `chrome-import.log`).

## Данные
- Mac: `~/Library/Application Support/EnglishBar/` — `store.json`, `inbox/` (скрины домашки), `kokoro/`, `piper/`, `voice-cache/`, whisper-модель.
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
- Live Activity без alertConfiguration — иначе приходят уведомления. Раскрывается удержанием, тап открывает `englishbar://quiz`. Стартует на `scenePhase .inactive`, тумблер в настройках.
- Меню мака узкое: `limitWidth(menu, 46)` обрезает, полный текст в подсказке; текст разбора — только в подменю «Тренер».
- Смена цели — только с подтверждением; старые цели не удаляются.
- Окно теста на маке 540×600 (меньше — обрезается разбор).
- В тестах «Собери фразу» есть стирание и снятие слова тапом.

## Открытые задачи
- Полиглот: курс «с нуля» по урокам — предложен, ждёт решения.

## Доступы
- Claude — подписка в локальном CLI. Apple — бесплатная команда разработчика в Xcode (вход пользователя). Других ключей и сервисов нет.
- Блог (gelato.education): репо `ai-platform-learn-gelato-blog`, пост в `src/lib/blog.ts`, картинки `public/blog/english-bar/`. Пуш в main → сборка Docker в GitHub → деплой на VM `pipo-prod` (`sudo -u emil /home/emil/deploy.sh`, аккаунт gcloud emiltmob4).

## Журнал изменений
- 2026-11-20 — v1 за день: Mac, ядро, iPhone, виджеты, Полиглот.
- 2026-11-21 — тренер и цели, ночной разбор, статистика, Dynamic Island, переводы в тестах, оборот карточки, статья в блоге, эта дока.
