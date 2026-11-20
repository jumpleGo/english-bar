import AppKit
import QuartzCore

// Карточка в статус-баре: английская сторона, переворот, перевод, обратно
final class BarCardView: NSView {
    private let card = CALayer()
    private let bg = CALayer()
    private let shadowPlate = CALayer()
    private let text = CATextLayer()
    private var en = ""
    private var ru = ""
    private var showingRu = false
    private var flipTimer: Timer?

    var flipping = true { didSet { if !flipping { showFront(animated: showingRu) } else { schedule() } } }
    var dimmed = false { didSet { applyStyle() } }

    static let height: CGFloat = 22
    static let pad: CGFloat = 16
    // Шрифт Gelato — Manrope (регистрируется при запуске), запасной — системный
    // Высота строки меню (на маках с вырезом больше 22) — от неё размер плашки и шрифта
    static var barHeight: CGFloat = 22
    static var plateHeight: CGFloat { min(30, max(17, barHeight - 5)) }
    static var fontSize: CGFloat { (plateHeight * 0.74).rounded() }
    static var enFont: NSFont { NSFont(name: "Manrope-ExtraBold", size: fontSize) ?? NSFont.systemFont(ofSize: fontSize, weight: .heavy) }
    static var ruFont: NSFont { NSFont(name: "Manrope-Medium", size: fontSize) ?? NSFont.systemFont(ofSize: fontSize, weight: .medium) }
    static let cream = NSColor(srgbRed: 0.992, green: 0.988, blue: 0.933, alpha: 1)
    static let navy = NSColor(srgbRed: 0.063, green: 0.149, blue: 0.278, alpha: 1)
    static let enSeconds: TimeInterval = 7
    static let ruSeconds: TimeInterval = 3.5

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        var persp = CATransform3DIdentity
        persp.m34 = -1 / 180
        layer?.sublayerTransform = persp
        // Стиль Gelato: непрозрачная кремовая плашка, тёмно-синяя обводка и «тень-подставка» — читается на любых обоях
        bg.cornerRadius = 7
        bg.cornerCurve = .continuous
        bg.backgroundColor = BarCardView.cream.cgColor
        bg.borderWidth = 1.5
        bg.borderColor = BarCardView.navy.cgColor
        shadowPlate.cornerRadius = 7
        shadowPlate.cornerCurve = .continuous
        shadowPlate.backgroundColor = BarCardView.navy.cgColor
        card.addSublayer(shadowPlate)
        text.alignmentMode = .center
        text.truncationMode = .end
        text.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        card.addSublayer(bg)
        card.addSublayer(text)
        layer?.addSublayer(card)
    }

    required init?(coder: NSCoder) { fatalError("не используется") }

    // Клики проходят к кнопке статус-бара (меню)
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    static func width(en: String, ru: String) -> CGFloat {
        let w = max(clip(en).size(withAttributes: [.font: enFont]).width,
                    clip(ru).size(withAttributes: [.font: ruFont]).width)
        return ceil(w) + pad * 2
    }

    static func clip(_ s: String) -> String { s.count > 80 ? String(s.prefix(79)) + "…" : s }

    func show(en: String, ru: String) {
        self.en = BarCardView.clip(en)
        self.ru = BarCardView.clip(ru)
        showingRu = false
        layoutCard()
        setText()
        schedule()
    }

    private func layoutCard() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let h = BarCardView.plateHeight
        card.bounds = CGRect(x: 0, y: 0, width: bounds.width, height: h)
        card.position = CGPoint(x: bounds.midX, y: bounds.midY + 1)
        bg.frame = card.bounds
        // Подставка — на 2 pt ниже плашки
        shadowPlate.frame = card.bounds.offsetBy(dx: 0, dy: -2)
        let lineH = ceil(BarCardView.enFont.ascender - BarCardView.enFont.descender)
        text.frame = CGRect(x: 6, y: (h - lineH) / 2 - 0.5, width: bounds.width - 12, height: lineH)
        CATransaction.commit()
    }

    private func setText() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let font = showingRu ? BarCardView.ruFont : BarCardView.enFont
        text.string = NSAttributedString(string: showingRu ? ru : en, attributes: [
            .font: font, .foregroundColor: textColor(),
        ])
        CATransaction.commit()
    }

    private func textColor() -> NSColor {
        let a: CGFloat = dimmed ? 0.55 : (showingRu ? 0.85 : 1)
        return BarCardView.navy.withAlphaComponent(a)
    }

    private func applyStyle() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bg.opacity = dimmed ? 0.7 : 1
        shadowPlate.opacity = dimmed ? 0.4 : 1
        CATransaction.commit()
        setText()
    }

    override func viewDidChangeBackingProperties() {
        text.contentsScale = window?.backingScaleFactor ?? 2
    }

    override func layout() {
        super.layout()
        layoutCard()
    }

    private func schedule() {
        flipTimer?.invalidate()
        guard flipping else { return }
        let wait = showingRu ? BarCardView.ruSeconds : BarCardView.enSeconds
        flipTimer = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { [weak self] _ in
            self?.flip()
        }
    }

    private func showFront(animated: Bool) {
        flipTimer?.invalidate()
        guard showingRu else { return }
        if animated { flip() } else { showingRu = false; setText() }
    }

    // Переворот вокруг горизонтальной оси: первая половина — уход, смена текста, вторая — приход
    private func flip() {
        let half: CFTimeInterval = 0.2
        let out = CABasicAnimation(keyPath: "transform.rotation.x")
        out.fromValue = 0
        out.toValue = CGFloat.pi / 2
        out.duration = half
        out.timingFunction = CAMediaTimingFunction(name: .easeIn)
        out.fillMode = .forwards
        out.isRemovedOnCompletion = false
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self else { return }
            self.showingRu.toggle()
            self.setText()
            let back = CABasicAnimation(keyPath: "transform.rotation.x")
            back.fromValue = -CGFloat.pi / 2
            back.toValue = 0
            back.duration = half
            back.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.card.removeAllAnimations()
            self.card.add(back, forKey: "flipIn")
            self.schedule()
        }
        card.add(out, forKey: "flipOut")
        CATransaction.commit()
    }

    // Для отладочного снимка
    func renderPNG(ru: Bool) -> Data? {
        showingRu = ru
        setText()
        let scale: CGFloat = 2
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * scale), pixelsHigh: Int(bounds.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        ctx.cgContext.scaleBy(x: scale, y: scale)
        // Подложка «обоев», чтобы видеть контраст
        ctx.cgContext.setFillColor(NSColor(calibratedRed: 0.35, green: 0.45, blue: 0.3, alpha: 1).cgColor)
        ctx.cgContext.fill(bounds)
        ctx.cgContext.translateBy(x: card.frame.minX, y: card.frame.minY)
        card.render(in: ctx.cgContext)
        return rep.representation(using: .png, properties: [:])
    }
}
