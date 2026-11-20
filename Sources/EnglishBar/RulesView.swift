import SwiftUI
import AppKit
import UniformTypeIdentifiers
import EnglishBarCore

// Вкладка «Правила»: упражнения с занятий текстом или скриншотами → тесты на правила
struct RulesView: View {
    @ObservedObject var inbox: GrammarInbox
    let store: Store
    var onQuiz: (String?) -> Void
    @State private var text = ""
    @State private var images: [URL] = []
    @State private var dropHover = false
    @State private var tick = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Скиньте упражнения с занятий — текстом или скриншотами. Claude найдёт правила и сделает тесты, которые их закрепят.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            dropZone
            TextEditor(text: $text)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                .frame(height: 70)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty { Text("…или вставьте текст упражнений").foregroundStyle(.tertiary).padding(14).allowsHitTesting(false) }
                }
            HStack {
                if inbox.busy { ProgressView().controlSize(.small) }
                if let s = inbox.status { Text(s).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
                Spacer()
                Button("Сделать тесты") {
                    inbox.add(text: text, images: images)
                    text = ""; images = []
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(text.isEmpty && images.isEmpty)
                .controlSize(.large)
            }
            if !store.rules.isEmpty {
                Divider()
                HStack {
                    Text("Мои правила").font(.headline)
                    Spacer()
                    Button("Тест по всем") { onQuiz(nil) }
                }
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(store.rules, id: \.id) { rule in ruleRow(rule) }
                    }
                }
            }
        }
        .id(tick)
        .onReceive(inbox.$status) { _ in tick += 1 }
        .onPasteCommand(of: [.image, .fileURL]) { providers in load(providers) }
    }

    private var dropZone: some View {
        VStack(spacing: 8) {
            if images.isEmpty {
                Image(systemName: "photo.on.rectangle.angled").font(.title2).foregroundStyle(.secondary)
                Text("Перетащите скриншоты сюда или нажмите ⌘V").font(.callout).foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(images, id: \.self) { url in
                            if let img = NSImage(contentsOf: url) {
                                Image(nsImage: img).resizable().scaledToFill().frame(width: 80, height: 60).clipShape(RoundedRectangle(cornerRadius: 6))
                            }
                        }
                    }
                }
            }
            HStack {
                Button("Выбрать файлы…", action: choose)
                Button("Вставить из буфера", action: pasteFromClipboard)
                if !images.isEmpty { Button("Очистить") { images = [] } }
            }
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity, minHeight: 110)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6]))
            .foregroundStyle(dropHover ? Color.accentColor : Color.primary.opacity(0.25)))
        .onDrop(of: [.image, .fileURL], isTargeted: $dropHover) { providers in load(providers); return true }
    }

    private func ruleRow(_ rule: GrammarRule) -> some View {
        let drills = store.drills.filter { $0.ruleId == rule.id }
        let learned = drills.filter { store.memory[$0.id]?.isMastered ?? false }.count
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(rule.title).fontWeight(.semibold)
                Text("закреплено \(learned) из \(drills.count)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Тест") { onQuiz(rule.id) }
                Button("Ещё") { inbox.more(rule) }.disabled(inbox.busy).help("Новые упражнения на это правило")
                Button { store.removeRule(rule.id); store.save(); tick += 1 } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
            }
            Text(rule.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .padding(.vertical, 4)
    }

    private func choose() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.allowedContentTypes = [.image]
        if p.runModal() == .OK { images += p.urls.compactMap(copyToInbox) }
    }

    private func pasteFromClipboard() {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingContentsConformToTypes: [UTType.image.identifier]]) as? [URL], !urls.isEmpty {
            images += urls.compactMap(copyToInbox)
        } else if let img = NSImage(pasteboard: pb), let png = pngData(img) {
            images.append(GrammarInbox.save(png))
        }
    }

    private func load(_ providers: [NSItemProvider]) {
        for p in providers {
            if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, let copy = copyToInbox(url) else { return }
                    DispatchQueue.main.async { images.append(copy) }
                }
            } else if p.canLoadObject(ofClass: NSImage.self) {
                _ = p.loadObject(ofClass: NSImage.self) { obj, _ in
                    guard let img = obj as? NSImage, let png = pngData(img) else { return }
                    DispatchQueue.main.async { images.append(GrammarInbox.save(png)) }
                }
            }
        }
    }

    private func copyToInbox(_ url: URL) -> URL? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return GrammarInbox.save(data, ext: url.pathExtension.isEmpty ? "png" : url.pathExtension.lowercased())
    }

    private func pngData(_ img: NSImage) -> Data? {
        guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}
