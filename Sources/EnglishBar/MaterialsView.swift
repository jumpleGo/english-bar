import SwiftUI
import EnglishBarCore

@MainActor
final class LibraryModel: ObservableObject {
    let store: Store
    var onChange: () -> Void = {}
    var onQuiz: (String) -> Void = { _ in }
    var onPlay: (VideoSource) -> Void = { _ in }

    @Published var title = ""
    @Published var text = ""
    @Published var busy = false
    @Published var status: String?
    @Published var url = ""
    @Published var addingVideo = false
    @Published var videoStatus: String?
    @Published var tick = 0

    init(store: Store) { self.store = store }

    var sets: [(key: String, title: String, count: Int, mastered: Int)] {
        store.profile.customSets.map { k, t in
            let items = store.items.filter { $0.topic == k }
            return (k, t, items.count, items.filter { store.memory[$0.id]?.isMastered ?? false }.count)
        }
        .sorted { $0.title < $1.title }
    }

    func build() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !busy else { return }
        guard Claude.isAvailable else { status = "Не найден claude — без него разобрать материал нельзя."; return }
        busy = true
        status = "Claude разбирает материал и подбирает фразы… (до пары минут)"
        let name = title.trimmingCharacters(in: .whitespaces).isEmpty ? "Мои слова" : title
        let level = store.profile.level ?? .b1
        Task {
            let items = await Materials.build(text: t, level: level, setKey: "tmp")
            busy = false
            guard !items.isEmpty else { status = "Не получилось разобрать — попробуйте ещё раз или короче."; return }
            store.addSet(title: name, items: items)
            store.save()
            NeuralVoice.enqueue(items.map(\.en) + items.map(\.example))
            status = "Готово: \(items.count) элементов в наборе «\(name)». Он уже в статус-баре и тестах."
            text = ""; title = ""
            tick += 1
            onChange()
        }
    }

    func remove(_ key: String) {
        store.removeSet(key)
        store.save()
        tick += 1
        onChange()
    }

    func addVideo() {
        let u = url.trimmingCharacters(in: .whitespaces)
        guard !u.isEmpty, !addingVideo else { return }
        addingVideo = true
        videoStatus = "Ищу ролики…"
        Task {
            let r = await YouTube.resolve(u)
            addingVideo = false
            guard let r else { videoStatus = "Не нашёл ролики по ссылке. Нужна ссылка на канал, плейлист или видео YouTube."; return }
            store.profile.sources.removeAll { $0.url == u }
            store.profile.sources.append(VideoSource(url: u, title: r.title, videos: r.videos))
            store.save()
            url = ""
            videoStatus = "Добавлено: «\(r.title)», роликов: \(r.videos.count)."
            tick += 1
            onChange()
        }
    }

    func toggle(_ src: VideoSource) {
        guard let i = store.profile.sources.firstIndex(of: src) else { return }
        store.profile.sources[i].enabled.toggle()
        store.save(); tick += 1; onChange()
    }

    func removeSource(_ src: VideoSource) {
        store.profile.sources.removeAll { $0 == src }
        store.save(); tick += 1; onChange()
    }
}

struct LibraryView: View {
    @ObservedObject var model: LibraryModel
    @State private var tab: Int

    init(model: LibraryModel, initialTab: Int) {
        self.model = model
        _tab = State(initialValue: initialTab)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("", selection: $tab) {
                Text("Мои слова и материалы").tag(0)
                Text("Каналы и видео").tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if tab == 0 { materials } else { videos }
        }
        .padding(22)
        .frame(width: 560, height: 560)
        .id(model.tick)
    }

    private var materials: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Вставьте слова, фразы или любой текст — урок, статью, переписку. Claude вытащит полезное и добавит живые фразы с этими словами.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextField("Название набора, например «Урок 3» или «Слова с созвона»", text: $model.title)
                .textFieldStyle(.roundedBorder)
            TextEditor(text: $model.text)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                .frame(minHeight: 150)
            HStack {
                if model.busy { ProgressView().controlSize(.small) }
                if let s = model.status { Text(s).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
                Spacer()
                Button("Разобрать", action: model.build)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(model.busy || model.text.isEmpty)
                    .controlSize(.large)
            }
            if !model.sets.isEmpty {
                Divider()
                Text("Мои наборы").font(.headline)
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(model.sets, id: \.key) { s in
                            HStack {
                                Text(s.title).fontWeight(.medium)
                                Text("выучено \(s.mastered) из \(s.count)").foregroundStyle(.secondary).monospacedDigit()
                                ProgressView(value: Double(s.mastered), total: Double(max(s.count, 1)))
                                    .frame(width: 60).controlSize(.small)
                                Spacer()
                                Button("Тест") { model.onQuiz(s.key) }
                                Button { model.remove(s.key) } label: { Image(systemName: "trash") }
                                    .buttonStyle(.borderless).help("Удалить набор")
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
        }
    }

    private var videos: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Закрепите каналы, плейлисты или отдельные видео на английском. Новые ролики каналов подтягиваются сами. Слушайте фоном или смотрите в мини-плеере.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("Ссылка YouTube: канал (@name), плейлист или видео", text: $model.url)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(model.addVideo)
                Button("Добавить", action: model.addVideo).disabled(model.addingVideo)
            }
            if let s = model.videoStatus { Text(s).font(.callout).foregroundStyle(.secondary) }
            Divider()
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(model.store.profile.sources, id: \.url) { src in
                        HStack {
                            Toggle("", isOn: Binding(get: { src.enabled }, set: { _ in model.toggle(src) }))
                                .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                            VStack(alignment: .leading) {
                                Text(src.title).fontWeight(.medium).lineLimit(1)
                                Text("роликов: \(src.videos.count)").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button { model.onPlay(src) } label: { Image(systemName: "play.fill") }
                                .buttonStyle(.borderless).help("Включить")
                            Button { model.removeSource(src) } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless).help("Убрать")
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
        }
    }
}
