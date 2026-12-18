// 影·筛 / PhotoCull — 全铺大图查看区 + 原生 Liquid Glass 空态引导卡 / 悬浮缩放胶囊 HUD / 解码胶囊
// 缩放百分比统一以原图全分辨率为基准；预览图 → 原图切换时显示尺寸不变。
import AppKit
import ImageIO

/// 独立纯 CoreGraphics 绘制层，绝不混入 NSGlassEffectView 子视图，保证画布 100% 稳定绘制与折射采样
private final class PhotoCanvasDrawView: NSView {
    var drawHandler: ((CGContext, CGRect) -> Void)?

    override var isOpaque: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        drawHandler?(context, bounds)
    }
}

final class ImageCanvasView: NSView {
    private enum ZoomMode {
        case fit
        case actual
        case manual
    }

    var onZoomChanged: ((CGFloat) -> Void)?
    var onZoomReachedFull: (() -> Void)?
    var contextMenuProvider: (() -> NSMenu?)?

    /// 悬浮液态玻璃岛占据的边缘安全区（适应窗口时居中于可视安全区；放大平移时照片可自由滑入玻璃下方折射）
    var viewportInsets = NSEdgeInsets(top: 62, left: 12, bottom: 204, right: 324) {
        didSet {
            if zoomMode == .fit {
                pan = .zero
            } else {
                pan = clampedPan(pan, zoom: currentZoom)
            }
            layoutOverlays()
            updateZoomHUD()
            drawSurface.needsDisplay = true
        }
    }

    private let drawSurface = PhotoCanvasDrawView()

    private(set) var image: CGImage?
    private(set) var imageIdentity: String = ""
    private var nativeSize: CGSize = .zero
    private var zoomMode: ZoomMode = .fit
    /// 以原图像素为基准的缩放：1.0 = 100%（1 原图像素 = 1 point）
    private var zoom: CGFloat = 1
    private var pan: CGPoint = .zero
    private var placeholderText: String?
    private var fullRequested = false

    private var mouseDownPoint: NSPoint?
    private var lastDragPoint: NSPoint?
    private var isPanning = false
    private var trackingArea: NSTrackingArea?

    private let minZoom: CGFloat = 0.02
    private let maxZoom: CGFloat = 12.0

    // 空状态原生液态玻璃引导卡片
    private let emptyCard = LiquidGlassSurface(radius: 22, variant: .regular, tint: StudioTheme.glassTintDark)

    // 解码中 / 错误提示液态玻璃胶囊
    private let loadingPill = LiquidGlassSurface(radius: 17, variant: .regular, tint: StudioTheme.glassTintDark)
    private let loadingLabel = NSTextField(labelWithString: "")

    // 悬浮液态玻璃缩放胶囊 HUD（适应 | 100% | 等宽缩放百分比）
    private let zoomHUD = LiquidGlassSurface(radius: 17, variant: .regular, tint: StudioTheme.glassTintDark)
    private let fitHUDButton = StudioButton(title: "适应", style: .ghost)
    private let actualHUDButton = StudioButton(title: "100%", style: .ghost)
    private let zoomPercentLabel = NSTextField(labelWithString: "100%")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupOverlays()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupOverlays()
    }

    private func setupOverlays() {
        wantsLayer = true
        layer?.backgroundColor = StudioTheme.canvasBgCG

        drawSurface.translatesAutoresizingMaskIntoConstraints = false
        drawSurface.drawHandler = { [weak self] ctx, rect in
            self?.renderCanvas(in: ctx, rect: rect)
        }
        addSubview(drawSurface)
        NSLayoutConstraint.activate([
            drawSurface.leadingAnchor.constraint(equalTo: leadingAnchor),
            drawSurface.trailingAnchor.constraint(equalTo: trailingAnchor),
            drawSurface.topAnchor.constraint(equalTo: topAnchor),
            drawSurface.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        buildEmptyCard()
        buildLoadingPill()
        buildZoomHUD()
        updateOverlayVisibility()
    }

    private func buildEmptyCard() {
        addSubview(emptyCard)

        let iconBox = StudioCardView(background: StudioTheme.color(0x0A84FF, alpha: 0.16),
                                     border: StudioTheme.color(0x409CFF, alpha: 0.35),
                                     radius: 16)
        iconBox.translatesAutoresizingMaskIntoConstraints = false
        let iconView = NSImageView()
        let cfg = NSImage.SymbolConfiguration(pointSize: 26, weight: .regular)
        iconView.image = NSImage(systemSymbolName: "photo.on.rectangle.angled", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        iconView.contentTintColor = StudioTheme.accentBlue
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconBox.addSubview(iconView)

        let titleLabel = NSTextField(labelWithString: "影·筛 · Liquid Glass")
        titleLabel.font = NSFont.systemFont(ofSize: 17, weight: .semibold)
        titleLabel.textColor = StudioTheme.textPrimary
        titleLabel.alignment = .center

        let subtitleLabel = NSTextField(labelWithString: "拖入照片文件夹到此处，或点击左上角「打开文件夹」开始筛选")
        subtitleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
        subtitleLabel.textColor = StudioTheme.textSecondary
        subtitleLabel.alignment = .center

        let badgeRow = NSStackView(views: [
            makeShortcutBadge(key: "空格", text: "标记"),
            makeShortcutBadge(key: "S", text: "保护"),
            makeShortcutBadge(key: "1-5", text: "星级"),
            makeShortcutBadge(key: "Enter", text: "100%")
        ])
        badgeRow.orientation = .horizontal
        badgeRow.alignment = .centerY
        badgeRow.spacing = 12

        let vStack = NSStackView(views: [iconBox, titleLabel, subtitleLabel, badgeRow])
        vStack.orientation = .vertical
        vStack.alignment = .centerX
        vStack.spacing = 10
        vStack.setCustomSpacing(14, after: iconBox)
        vStack.setCustomSpacing(18, after: subtitleLabel)
        vStack.translatesAutoresizingMaskIntoConstraints = false
        emptyCard.contentContainer.addSubview(vStack)

        NSLayoutConstraint.activate([
            iconBox.widthAnchor.constraint(equalToConstant: 56),
            iconBox.heightAnchor.constraint(equalToConstant: 56),
            iconView.centerXAnchor.constraint(equalTo: iconBox.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconBox.centerYAnchor),

            vStack.leadingAnchor.constraint(equalTo: emptyCard.contentContainer.leadingAnchor, constant: 28),
            vStack.trailingAnchor.constraint(equalTo: emptyCard.contentContainer.trailingAnchor, constant: -28),
            vStack.topAnchor.constraint(equalTo: emptyCard.contentContainer.topAnchor, constant: 28),
            vStack.bottomAnchor.constraint(equalTo: emptyCard.contentContainer.bottomAnchor, constant: -26)
        ])
    }

    private func makeShortcutBadge(key: String, text: String) -> NSView {
        let keycap = StudioKeycapView(text: key, fontSize: 10.5)
        let desc = NSTextField(labelWithString: text)
        desc.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        desc.textColor = StudioTheme.textSecondary
        let row = NSStackView(views: [keycap, desc])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 5
        return row
    }

    private func buildLoadingPill() {
        addSubview(loadingPill)

        loadingLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        loadingLabel.textColor = StudioTheme.textPrimary
        loadingLabel.alignment = .center
        loadingLabel.lineBreakMode = .byTruncatingMiddle
        loadingLabel.translatesAutoresizingMaskIntoConstraints = false
        loadingPill.contentContainer.addSubview(loadingLabel)

        NSLayoutConstraint.activate([
            loadingLabel.leadingAnchor.constraint(equalTo: loadingPill.contentContainer.leadingAnchor, constant: 18),
            loadingLabel.trailingAnchor.constraint(equalTo: loadingPill.contentContainer.trailingAnchor, constant: -18),
            loadingLabel.centerYAnchor.constraint(equalTo: loadingPill.contentContainer.centerYAnchor)
        ])
    }

    private func buildZoomHUD() {
        addSubview(zoomHUD)

        fitHUDButton.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        fitHUDButton.cornerRadius = 11
        fitHUDButton.contentInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
        fitHUDButton.activeAccentColor = StudioTheme.accentBlue
        fitHUDButton.target = self
        fitHUDButton.action = #selector(hudFitClicked)

        actualHUDButton.font = StudioTheme.monoDigit(11.5, weight: .medium)
        actualHUDButton.cornerRadius = 11
        actualHUDButton.contentInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
        actualHUDButton.activeAccentColor = StudioTheme.accentBlue
        actualHUDButton.target = self
        actualHUDButton.action = #selector(hudActualClicked)

        let div1 = StudioTheme.makeDivider()
        let div2 = StudioTheme.makeDivider()
        div1.translatesAutoresizingMaskIntoConstraints = false
        div2.translatesAutoresizingMaskIntoConstraints = false

        zoomPercentLabel.font = StudioTheme.monoDigit(11.5, weight: .semibold)
        zoomPercentLabel.textColor = StudioTheme.textPrimary
        zoomPercentLabel.alignment = .center
        zoomPercentLabel.translatesAutoresizingMaskIntoConstraints = false

        let row = NSStackView(views: [fitHUDButton, div1, actualHUDButton, div2, zoomPercentLabel])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 4
        row.translatesAutoresizingMaskIntoConstraints = false
        zoomHUD.contentContainer.addSubview(row)

        NSLayoutConstraint.activate([
            fitHUDButton.heightAnchor.constraint(equalToConstant: 24),
            actualHUDButton.heightAnchor.constraint(equalToConstant: 24),
            div1.widthAnchor.constraint(equalToConstant: 1),
            div1.heightAnchor.constraint(equalToConstant: 14),
            div2.widthAnchor.constraint(equalToConstant: 1),
            div2.heightAnchor.constraint(equalToConstant: 14),
            zoomPercentLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 46),

            row.leadingAnchor.constraint(equalTo: zoomHUD.contentContainer.leadingAnchor, constant: 6),
            row.trailingAnchor.constraint(equalTo: zoomHUD.contentContainer.trailingAnchor, constant: -10),
            row.centerYAnchor.constraint(equalTo: zoomHUD.contentContainer.centerYAnchor)
        ])
    }

    @objc private func hudFitClicked() {
        zoomToFit()
    }

    @objc private func hudActualClicked() {
        zoomToActual(anchor: nil)
    }

    /// 扣除四周悬浮玻璃岛后的无遮挡可视安全区（AppKit 未翻转坐标：y=0 在底部）
    private var safeViewportRect: CGRect {
        let x = viewportInsets.left
        let y = viewportInsets.bottom
        let w = max(120, bounds.width - viewportInsets.left - viewportInsets.right)
        let h = max(120, bounds.height - viewportInsets.top - viewportInsets.bottom)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    private func layoutOverlays() {
        let safe = safeViewportRect
        let emptyW: CGFloat = 456
        let emptyH: CGFloat = 226
        emptyCard.frame = CGRect(
            x: round(safe.midX - emptyW / 2),
            y: round(safe.midY - emptyH / 2),
            width: emptyW,
            height: emptyH
        )

        let hudW: CGFloat = 186
        let hudH: CGFloat = 34
        zoomHUD.frame = CGRect(
            x: round(safe.midX - hudW / 2),
            y: round(safe.minY + 12),
            width: hudW,
            height: hudH
        )

        loadingLabel.sizeToFit()
        let pillW = min(440, max(150, ceil(loadingLabel.frame.width) + 40))
        let pillH: CGFloat = 34
        loadingPill.frame = CGRect(
            x: round(safe.midX - pillW / 2),
            y: round(safe.midY - pillH / 2),
            width: pillW,
            height: pillH
        )
    }

    private func updateOverlayVisibility() {
        if image != nil {
            emptyCard.isHidden = true
            loadingPill.isHidden = true
            zoomHUD.isHidden = false
            updateZoomHUD()
        } else if imageIdentity.isEmpty {
            emptyCard.isHidden = false
            loadingPill.isHidden = true
            zoomHUD.isHidden = true
        } else {
            emptyCard.isHidden = true
            loadingPill.isHidden = false
            loadingLabel.stringValue = placeholderText ?? "正在解码…"
            zoomHUD.isHidden = true
        }
        layoutOverlays()
    }

    private func updateZoomHUD() {
        guard image != nil else { return }
        zoomPercentLabel.stringValue = "\(zoomPercentage)%"
        let isFit = (zoomMode == .fit)
        let isActual = (zoomMode == .actual) || (!isFit && abs(currentZoom - 1.0) < 0.01)
        fitHUDButton.isToggledOn = isFit
        actualHUDButton.isToggledOn = isActual
    }

    override var isFlipped: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        if isPanning || image == nil { return }
        NSCursor.openHand.set()
    }

    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
    }

    // MARK: - 外部接口

    func setImage(_ image: CGImage?, identity: String, nativeSize: CGSize = .zero,
                  resetZoom: Bool = true, placeholder: String? = nil) {
        self.image = image
        self.imageIdentity = identity
        if nativeSize.width > 1, nativeSize.height > 1 {
            self.nativeSize = nativeSize
        } else if let image {
            self.nativeSize = CGSize(width: image.width, height: image.height)
        }
        self.placeholderText = placeholder ?? (image == nil ? "正在解码…" : nil)
        fullRequested = false
        if resetZoom {
            zoomMode = .fit
            pan = .zero
        }
        updateOverlayVisibility()
        drawSurface.needsDisplay = true
        notifyZoom()
    }

    func setFullImage(_ image: CGImage, identity: String) {
        guard identity == imageIdentity else { return }
        self.image = image
        placeholderText = nil
        fullRequested = true
        updateOverlayVisibility()
        drawSurface.needsDisplay = true
    }

    func updateNativeSize(_ size: CGSize) {
        guard size.width > 1, size.height > 1, size != nativeSize else { return }
        nativeSize = size
        if zoomMode == .fit {
            pan = .zero
        } else {
            pan = clampedPan(pan, zoom: currentZoom)
        }
        updateZoomHUD()
        drawSurface.needsDisplay = true
        notifyZoom()
    }

    func setPlaceholder(_ text: String?) {
        placeholderText = image == nil ? text : nil
        updateOverlayVisibility()
        drawSurface.needsDisplay = true
    }

    func clear() {
        image = nil
        imageIdentity = ""
        nativeSize = .zero
        placeholderText = nil
        zoomMode = .fit
        pan = .zero
        updateOverlayVisibility()
        drawSurface.needsDisplay = true
    }

    var zoomPercentage: Int {
        Int((currentZoom * 100).rounded())
    }

    private var currentZoom: CGFloat {
        switch zoomMode {
        case .fit: return fitZoom()
        case .actual: return 1.0
        case .manual: return max(minZoom, min(zoom, maxZoom))
        }
    }

    private func fitZoom() -> CGFloat {
        guard nativeSize.width > 1, nativeSize.height > 1 else { return 1 }
        let safe = safeViewportRect
        let paddingH: CGFloat = 18
        let paddingTop: CGFloat = 14
        let paddingBottom: CGFloat = 54 // 为悬浮缩放 HUD 留出清爽间距
        let availableWidth = max(40, safe.width - paddingH * 2)
        let availableHeight = max(40, safe.height - paddingTop - paddingBottom)
        let value = min(availableWidth / nativeSize.width, availableHeight / nativeSize.height)
        return min(max(value, minZoom), 1.0)
    }

    private func displaySize(for zoom: CGFloat) -> CGSize {
        CGSize(width: nativeSize.width * zoom, height: nativeSize.height * zoom)
    }

    // MARK: - 缩放控制

    func zoomToFit() {
        zoomMode = .fit
        pan = .zero
        updateZoomHUD()
        drawSurface.needsDisplay = true
        notifyZoom()
    }

    func zoomToActual(anchor: NSPoint? = nil) {
        guard image != nil, nativeSize.width > 0 else { return }
        let safe = safeViewportRect
        let point = anchor ?? NSPoint(x: safe.midX, y: safe.midY)
        applyZoom(1.0, anchor: point, mode: .actual)
        maybeRequestFull()
    }

    func zoomIn() {
        let safe = safeViewportRect
        applyZoom(currentZoom * 1.25, anchor: NSPoint(x: safe.midX, y: safe.midY), mode: .manual)
    }

    func zoomOut() {
        let safe = safeViewportRect
        applyZoom(currentZoom / 1.25, anchor: NSPoint(x: safe.midX, y: safe.midY), mode: .manual)
    }

    func zoomInStep() {
        let safe = safeViewportRect
        applyZoom(currentZoom * 1.10, anchor: NSPoint(x: safe.midX, y: safe.midY), mode: .manual)
    }

    func zoomOutStep() {
        let safe = safeViewportRect
        applyZoom(currentZoom / 1.10, anchor: NSPoint(x: safe.midX, y: safe.midY), mode: .manual)
    }

    private func toggleZoomMode(anchor: NSPoint?) {
        guard image != nil else { return }
        let atActual = abs(currentZoom - 1.0) < 0.01
        if atActual {
            zoomToFit()
        } else {
            zoomToActual(anchor: anchor)
        }
    }

    private func applyZoom(_ target: CGFloat, anchor: NSPoint, mode: ZoomMode) {
        guard image != nil, nativeSize.width > 0, nativeSize.height > 0 else { return }
        let oldZoom = currentZoom
        let newZoom = max(minZoom, min(maxZoom, target))
        guard abs(newZoom - oldZoom) > 0.0001 || mode != zoomMode else { return }

        let oldOrigin = origin(for: oldZoom, pan: pan)
        let imagePoint = CGPoint(x: (anchor.x - oldOrigin.x) / oldZoom,
                                 y: (anchor.y - oldOrigin.y) / oldZoom)
        let newSize = displaySize(for: newZoom)
        let baseCenter = baseImageCenter(for: mode)
        let baseOrigin = CGPoint(x: baseCenter.x - newSize.width / 2,
                                 y: baseCenter.y - newSize.height / 2)
        var newPan = CGPoint(x: anchor.x - imagePoint.x * newZoom - baseOrigin.x,
                             y: anchor.y - imagePoint.y * newZoom - baseOrigin.y)
        newPan = clampedPan(newPan, zoom: newZoom)
        zoom = newZoom
        zoomMode = mode
        pan = newPan
        updateZoomHUD()
        drawSurface.needsDisplay = true
        notifyZoom()
        maybeRequestFull()
    }

    private func notifyZoom() {
        onZoomChanged?(currentZoom)
    }

    private func maybeRequestFull() {
        guard image != nil, nativeSize.width > 0, !fullRequested else { return }
        let imageWidth = max(1, CGFloat(image!.width))
        let previewScale = currentZoom * nativeSize.width / imageWidth
        if currentZoom >= 0.95 || previewScale >= 1.2 {
            fullRequested = true
            onZoomReachedFull?()
        }
    }

    // MARK: - 布局计算

    private func baseImageCenter(for mode: ZoomMode) -> CGPoint {
        let safe = safeViewportRect
        if mode == .fit {
            // 适应模式下避开底部 HUD 胶囊，视觉居中于无遮挡画面区
            return CGPoint(x: safe.midX, y: safe.minY + 46 + (safe.height - 56) / 2)
        }
        return CGPoint(x: safe.midX, y: safe.midY)
    }

    private func origin(for zoom: CGFloat, pan: CGPoint) -> CGPoint {
        let size = displaySize(for: zoom)
        let clamped = clampedPan(pan, zoom: zoom)
        let center = baseImageCenter(for: zoomMode)
        return CGPoint(x: center.x - size.width / 2 + clamped.x,
                       y: center.y - size.height / 2 + clamped.y)
    }

    private func clampedPan(_ pan: CGPoint, zoom: CGFloat) -> CGPoint {
        let size = displaySize(for: zoom)
        let safe = safeViewportRect
        var result = pan
        if size.width <= safe.width {
            result.x = 0
        } else {
            let limit = (size.width - safe.width) / 2 + 80
            result.x = max(-limit, min(limit, result.x))
        }
        if size.height <= safe.height {
            result.y = 0
        } else {
            let limit = (size.height - safe.height) / 2 + 80
            result.y = max(-limit, min(limit, result.y))
        }
        return result
    }

    // MARK: - 绘制

    private func renderCanvas(in context: CGContext, rect: CGRect) {
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: rect)
        context.setFillColor(StudioTheme.canvasBgCG)
        context.fill(rect)

        guard let image else { return }

        let z = currentZoom
        let size = displaySize(for: z)
        let point = origin(for: z, pan: pan)
        context.interpolationQuality = (z >= 1.0 || size.width > rect.width) ? .none : .high
        context.draw(image, in: CGRect(x: point.x, y: point.y, width: size.width, height: size.height))
    }

    override func layout() {
        super.layout()
        if zoomMode == .fit {
            pan = .zero
        } else {
            pan = clampedPan(pan, zoom: currentZoom)
        }
        layoutOverlays()
        updateZoomHUD()
        drawSurface.needsDisplay = true
    }

    // MARK: - 鼠标 / 滚轮

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !zoomHUD.isHidden && zoomHUD.frame.contains(point) { return }
        if event.clickCount >= 2, event.clickCount % 2 == 0 {
            toggleZoomMode(anchor: point)
            return
        }
        mouseDownPoint = point
        lastDragPoint = point
        isPanning = false
        window?.makeFirstResponder(self)
    }

    override func mouseDragged(with event: NSEvent) {
        guard image != nil, let start = mouseDownPoint else { return }
        let point = convert(event.locationInWindow, from: nil)
        if !isPanning {
            if hypot(point.x - start.x, point.y - start.y) < 3 { return }
            isPanning = true
            NSCursor.closedHand.push()
        }
        if let last = lastDragPoint {
            var newPan = pan
            newPan.x += point.x - last.x
            newPan.y += point.y - last.y
            pan = clampedPan(newPan, zoom: currentZoom)
        }
        lastDragPoint = point
        drawSurface.needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if isPanning { NSCursor.pop() }
        isPanning = false
        mouseDownPoint = nil
        lastDragPoint = nil
        if image != nil { NSCursor.openHand.set() }
    }

    func panByStep(dx: CGFloat, dy: CGFloat) {
        panBy(dx: dx, dy: dy)
    }

    private func panBy(dx: CGFloat, dy: CGFloat) {
        guard image != nil else { return }
        var next = pan
        next.x += dx
        next.y += dy
        next = clampedPan(next, zoom: currentZoom)
        guard next != pan else { return }
        pan = next
        drawSurface.needsDisplay = true
    }

    override func scrollWheel(with event: NSEvent) {
        guard image != nil else { return }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let precise = event.hasPreciseScrollingDeltas
        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY
        guard abs(dx) > 0.001 || abs(dy) > 0.001 else { return }
        let anchor = convert(event.locationInWindow, from: nil)

        if flags.contains(.option) {
            let delta = precise ? -dy : dy
            let factor = exp(delta * (precise ? 0.012 : 0.12))
            applyZoom(currentZoom * factor, anchor: anchor, mode: .manual)
            return
        }
        if flags.contains(.command) {
            let amount = precise ? dy : dy * 28
            panBy(dx: amount, dy: 0)
            return
        }
        if precise {
            panBy(dx: dx, dy: -dy)
        } else {
            panBy(dx: dx * 20, dy: dy * 20)
        }
    }

    override func magnify(with event: NSEvent) {
        guard image != nil else { return }
        applyZoom(currentZoom * (1 + event.magnification),
                  anchor: convert(event.locationInWindow, from: nil), mode: .manual)
    }

    override func smartMagnify(with event: NSEvent) {
        toggleZoomMode(anchor: convert(event.locationInWindow, from: nil))
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        return contextMenuProvider?()
    }
}
