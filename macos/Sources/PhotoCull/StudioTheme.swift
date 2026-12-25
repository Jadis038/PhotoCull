// 影·筛 / PhotoCull — macOS 1.1.0 原生 Liquid Glass（液态玻璃）视觉系统
// 在 macOS 26+ 启用系统原生 NSGlassEffectView / NSGlassEffectContainerView；
// 在 macOS 12–15 自动回退 NSVisualEffectView；缩略图单元零实时模糊保证千张 RAW 120fps 流畅。
import AppKit

enum StudioTheme {
    // 强制深色审片外观，保持暗房色彩中立同时展现通透液态玻璃高光
    static let darkAppearance = NSAppearance(named: .darkAqua)

    static func color(_ hex: UInt32, alpha: CGFloat = 1.0) -> NSColor {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
    }

    // MARK: - 画布与玻璃层色板
    static let canvasBg        = color(0x0A0A0D) // 全铺暗房审片底色
    static let thumbFrameBg    = color(0x09090C) // 缩略图画框底色
    static let windowBackdrop  = color(0x111116) // 弹窗深色底
    static let glassTintDark   = color(0x16161C, alpha: 0.42) // 液态玻璃深色微染（防壁纸偏色）
    static let glassTintPanel  = color(0x18181F, alpha: 0.50) // 侧栏与缩略图坞玻璃染
    static let glassRim        = color(0xFFFFFF, alpha: 0.14) // 液态玻璃高光描边
    static let glassRimSubtle  = color(0xFFFFFF, alpha: 0.09) // 次级卡片描边
    static let glassSubCardBg  = color(0xFFFFFF, alpha: 0.055) // 玻璃内嵌分组卡
    static let glassControlBg  = color(0xFFFFFF, alpha: 0.08)  // 控件常态玻璃底
    static let glassControlHov = color(0xFFFFFF, alpha: 0.14)  // 控件悬停
    static let glassControlPrs = color(0xFFFFFF, alpha: 0.04)  // 控件按下
    static let glassDivider    = color(0xFFFFFF, alpha: 0.09)  // 玻璃细分割线
    static let keycapBg        = color(0xFFFFFF, alpha: 0.09)
    static let keycapBorder    = color(0xFFFFFF, alpha: 0.18)

    // 文字
    static let textPrimary     = color(0xF4F4F8) // 主文字
    static let textSecondary   = color(0xB0B0BE) // 次文字
    static let textLabel       = color(0x7E7E8E) // 标签文字

    // 语义强调色
    static let accentBlue      = color(0x409CFF) // macOS 系统蓝强调
    static let primaryBlue     = color(0x0A84FF) // 液态玻璃主蓝
    static let primaryBlueHov  = color(0x2B95FF)
    static let primaryBluePrs  = color(0x0066CC)
    static let selectedFill    = color(0x3B9BFF, alpha: 0.20)
    static let markedGreen     = color(0x30D158) // macOS 翠绿
    static let markedGreenBg   = color(0x30D158, alpha: 0.16)
    static let markedGreenBdr  = color(0x30D158, alpha: 0.42)
    static let amberGold       = color(0xFFD04B) // 帧针与星级琥珀金
    static let amberGoldBg     = color(0xFFD04B, alpha: 0.18)
    static let amberGoldBdr    = color(0xFFD04B, alpha: 0.48)
    static let amberOrange     = color(0xFF9F0A) // 移动模式与保护警示橙
    static let amberOrangeBg   = color(0xFF9F0A, alpha: 0.20)
    static let amberOrangeBdr  = color(0xFF9F0A, alpha: 0.52)

    // 静态复用 CGColor（缩略图条千张级零分配绘制）
    static let canvasBgCG        = canvasBg.cgColor
    static let thumbFrameBgCG    = thumbFrameBg.cgColor
    static let windowBackdropCG  = windowBackdrop.cgColor
    static let glassRimCG        = glassRim.cgColor
    static let glassRimSubtleCG  = glassRimSubtle.cgColor
    static let glassSubCardBgCG  = glassSubCardBg.cgColor
    static let glassControlBgCG  = glassControlBg.cgColor
    static let glassControlHovCG = glassControlHov.cgColor
    static let glassControlPrsCG = glassControlPrs.cgColor
    static let glassDividerCG    = glassDivider.cgColor
    static let thumbCardBgCG     = color(0xFFFFFF, alpha: 0.045).cgColor
    static let thumbBorderCG     = color(0xFFFFFF, alpha: 0.09).cgColor
    static let thumbHoverBgCG    = color(0xFFFFFF, alpha: 0.09).cgColor
    static let thumbHoverBdrCG   = color(0xFFFFFF, alpha: 0.18).cgColor
    static let selectedFillCG    = selectedFill.cgColor
    static let accentBlueCG      = accentBlue.cgColor
    static let markedGreenCG     = markedGreen.cgColor
    static let markedOverlayCG   = color(0x0A0A0D, alpha: 0.30).cgColor
    static let queueOverlayCG    = color(0x0A0A0D, alpha: 0.22).cgColor
    static let badgePillBgCG     = color(0x0A0A0D, alpha: 0.76).cgColor
    static let badgePillBdrCG    = color(0xFFFFFF, alpha: 0.16).cgColor
    static let keycapBgCG        = keycapBg.cgColor
    static let keycapBorderCG    = keycapBorder.cgColor

    static func monoDigit(_ size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
    }

    static func styleWindow(_ window: NSWindow, hideTitle: Bool = false) {
        window.appearance = darkAppearance
        window.backgroundColor = canvasBg
        window.titlebarAppearsTransparent = true
        window.titleVisibility = hideTitle ? .hidden : .visible
    }

    static func makeDivider() -> NSView {
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = glassDividerCG
        return v
    }
}

// MARK: - 原生 Liquid Glass 表面封装（macOS 26+ NSGlassEffectView / 旧版 NSVisualEffectView 回退）

final class LiquidGlassSurface: NSView {
    enum Variant {
        case regular
        case clear
    }

    let contentContainer = FlippedContainerView()
    private let flippedLayout: Bool
    private var glassCornerRadius: CGFloat
    private var glassTint: NSColor?
    private let rimLayer = CALayer()
    private var backingView: NSView!

    override var isFlipped: Bool { flippedLayout }

    init(radius: CGFloat = 18,
         variant: Variant = .regular,
         tint: NSColor? = StudioTheme.glassTintDark,
         rimColor: NSColor = StudioTheme.glassRim,
         flipped: Bool = false) {
        self.glassCornerRadius = radius
        self.glassTint = tint
        self.flippedLayout = flipped
        super.init(frame: .zero)
        setup(variant: variant, rimColor: rimColor)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup(variant: Variant, rimColor: NSColor) {
        wantsLayer = true
        contentContainer.flippedLayout = flippedLayout
        contentContainer.translatesAutoresizingMaskIntoConstraints = false

        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.translatesAutoresizingMaskIntoConstraints = false
            glass.cornerRadius = glassCornerRadius
            glass.style = (variant == .clear) ? .clear : .regular
            glass.tintColor = glassTint
            glass.contentView = contentContainer
            addSubview(glass)
            NSLayoutConstraint.activate([
                glass.leadingAnchor.constraint(equalTo: leadingAnchor),
                glass.trailingAnchor.constraint(equalTo: trailingAnchor),
                glass.topAnchor.constraint(equalTo: topAnchor),
                glass.bottomAnchor.constraint(equalTo: bottomAnchor)
            ])
            backingView = glass
        } else {
            let vev = NSVisualEffectView()
            vev.translatesAutoresizingMaskIntoConstraints = false
            vev.material = (variant == .clear) ? .popover : .hudWindow
            vev.blendingMode = .withinWindow
            vev.state = .active
            vev.wantsLayer = true
            vev.layer?.cornerRadius = glassCornerRadius
            vev.layer?.masksToBounds = true
            if let tint = glassTint {
                vev.layer?.backgroundColor = tint.cgColor
            }
            addSubview(vev)
            vev.addSubview(contentContainer)
            NSLayoutConstraint.activate([
                vev.leadingAnchor.constraint(equalTo: leadingAnchor),
                vev.trailingAnchor.constraint(equalTo: trailingAnchor),
                vev.topAnchor.constraint(equalTo: topAnchor),
                vev.bottomAnchor.constraint(equalTo: bottomAnchor),
                contentContainer.leadingAnchor.constraint(equalTo: vev.leadingAnchor),
                contentContainer.trailingAnchor.constraint(equalTo: vev.trailingAnchor),
                contentContainer.topAnchor.constraint(equalTo: vev.topAnchor),
                contentContainer.bottomAnchor.constraint(equalTo: vev.bottomAnchor)
            ])
            backingView = vev
        }

        // 精细高光玻璃边缘线（零阴影开销）
        rimLayer.borderWidth = 0.75
        rimLayer.borderColor = rimColor.cgColor
        rimLayer.cornerRadius = glassCornerRadius
        rimLayer.backgroundColor = nil
        layer?.addSublayer(rimLayer)
    }

    func updateTint(_ tint: NSColor?, rimColor: NSColor? = nil) {
        glassTint = tint
        if #available(macOS 26.0, *), let glass = backingView as? NSGlassEffectView {
            glass.tintColor = tint
        } else {
            backingView.layer?.backgroundColor = tint?.cgColor
        }
        if let rimColor {
            rimLayer.borderColor = rimColor.cgColor
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rimLayer.frame = bounds
        CATransaction.commit()
    }
}

final class FlippedContainerView: NSView {
    var flippedLayout: Bool = false
    override var isFlipped: Bool { flippedLayout }
}

/// 在 macOS 26+ 上批处理相邻玻璃胶囊，单 pass 渲染且支持平滑近邻融合
final class LiquidGlassGroup: NSView {
    let contentContainer = NSView()

    init(spacing: CGFloat = 8) {
        super.init(frame: .zero)
        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        if #available(macOS 26.0, *) {
            let container = NSGlassEffectContainerView()
            container.translatesAutoresizingMaskIntoConstraints = false
            container.spacing = spacing
            container.contentView = contentContainer
            addSubview(container)
            NSLayoutConstraint.activate([
                container.leadingAnchor.constraint(equalTo: leadingAnchor),
                container.trailingAnchor.constraint(equalTo: trailingAnchor),
                container.topAnchor.constraint(equalTo: topAnchor),
                container.bottomAnchor.constraint(equalTo: bottomAnchor)
            ])
        } else {
            addSubview(contentContainer)
            NSLayoutConstraint.activate([
                contentContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
                contentContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
                contentContainer.topAnchor.constraint(equalTo: topAnchor),
                contentContainer.bottomAnchor.constraint(equalTo: bottomAnchor)
            ])
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

// MARK: - 玻璃内嵌子卡片（用于信息栏与弹窗内部，轻量 CALayer 无嵌套模糊开销）

final class StudioCardView: NSView {
    private let flippedLayout: Bool

    override var isFlipped: Bool { flippedLayout }

    init(background: NSColor = StudioTheme.glassSubCardBg,
         border: NSColor = StudioTheme.glassRimSubtle,
         radius: CGFloat = 12,
         flipped: Bool = false) {
        self.flippedLayout = flipped
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = background.cgColor
        layer?.borderColor = border.cgColor
        layer?.borderWidth = 0.75
        layer?.cornerRadius = radius
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

// MARK: - 液态玻璃胶囊按钮

final class StudioButton: NSControl {
    enum Style {
        case primaryBlue
        case secondary
        case ghost
        case amberGoldToggle
    }

    var style: Style { didSet { updateAppearance() } }
    var titleText: String = "" { didSet { updateContent() } }
    var symbolName: String? { didSet { updateContent() } }
    var isToggledOn: Bool = false { didSet { updateAppearance() } }
    var activeAccentColor: NSColor? { didSet { updateAppearance() } }
    var cornerRadius: CGFloat = 14 { didSet { layer?.cornerRadius = cornerRadius } }
    var contentInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10) { didSet { needsLayout = true } }

    private var buttonFont: NSFont = NSFont.systemFont(ofSize: 12, weight: .medium)
    override var font: NSFont? {
        get { buttonFont }
        set {
            if let newValue {
                buttonFont = newValue
                updateContent()
            }
        }
    }

    override var isEnabled: Bool {
        didSet { updateAppearance() }
    }

    private let stack = NSStackView()
    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var isHovered = false
    private var isPressed = false
    private var trackingArea: NSTrackingArea?

    init(title: String = "", symbol: String? = nil, style: Style = .secondary, target: AnyObject? = nil, action: Selector? = nil) {
        self.style = style
        self.titleText = title
        self.symbolName = symbol
        super.init(frame: .zero)
        self.target = target
        self.action = action
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.borderWidth = 0.75

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false

        iconView.imageScaling = .scaleProportionallyDown
        iconView.setContentHuggingPriority(.required, for: .horizontal)

        label.lineBreakMode = .byTruncatingTail
        label.setContentHuggingPriority(.required, for: .horizontal)

        stack.addArrangedSubview(iconView)
        stack.addArrangedSubview(label)
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6)
        ])

        updateContent()
        updateAppearance()
    }

    override var intrinsicContentSize: NSSize {
        let stackSize = stack.fittingSize
        let w = stackSize.width + contentInsets.left + contentInsets.right
        return NSSize(width: max(28, ceil(w)), height: 28)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        updateAppearance()
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isPressed = true
        updateAppearance()
    }

    override func mouseUp(with event: NSEvent) {
        let wasPressed = isPressed
        isPressed = false
        updateAppearance()
        guard isEnabled, wasPressed else { return }
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt), let action {
            sendAction(action, to: target)
        }
    }

    private func updateContent() {
        if let symbolName {
            let cfg = NSImage.SymbolConfiguration(pointSize: titleText.isEmpty ? 13 : 12, weight: .medium)
            iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: titleText)?.withSymbolConfiguration(cfg)
            iconView.isHidden = false
        } else {
            iconView.image = nil
            iconView.isHidden = true
        }
        label.stringValue = titleText
        label.font = buttonFont
        label.isHidden = titleText.isEmpty
        invalidateIntrinsicContentSize()
    }

    func updateAppearance() {
        let fgColor: NSColor
        let bgColor: NSColor
        let bdrColor: NSColor

        switch style {
        case .primaryBlue:
            fgColor = NSColor.white
            if isPressed {
                bgColor = StudioTheme.primaryBluePrs
                bdrColor = StudioTheme.color(0xFFFFFF, alpha: 0.20)
            } else if isHovered {
                bgColor = StudioTheme.primaryBlueHov
                bdrColor = StudioTheme.color(0xFFFFFF, alpha: 0.28)
            } else {
                bgColor = StudioTheme.primaryBlue
                bdrColor = StudioTheme.color(0xFFFFFF, alpha: 0.22)
            }

        case .amberGoldToggle:
            if isToggledOn {
                fgColor = StudioTheme.amberGold
                bgColor = isPressed ? StudioTheme.color(0xFFD04B, alpha: 0.26)
                    : (isHovered ? StudioTheme.color(0xFFD04B, alpha: 0.24) : StudioTheme.amberGoldBg)
                bdrColor = StudioTheme.amberGoldBdr
            } else {
                fgColor = StudioTheme.textSecondary
                bgColor = isPressed ? StudioTheme.glassControlPrs : (isHovered ? StudioTheme.glassControlHov : StudioTheme.glassControlBg)
                bdrColor = StudioTheme.glassRimSubtle
            }

        case .secondary:
            if let accent = activeAccentColor, isToggledOn {
                fgColor = accent
                bgColor = isPressed ? StudioTheme.glassControlPrs : (isHovered ? accent.withAlphaComponent(0.24) : accent.withAlphaComponent(0.16))
                bdrColor = accent.withAlphaComponent(0.42)
            } else {
                fgColor = isToggledOn ? StudioTheme.textPrimary : StudioTheme.textSecondary
                bgColor = isPressed ? StudioTheme.glassControlPrs : (isHovered ? StudioTheme.glassControlHov : StudioTheme.glassControlBg)
                bdrColor = StudioTheme.glassRimSubtle
            }

        case .ghost:
            if isToggledOn {
                fgColor = activeAccentColor ?? StudioTheme.accentBlue
                bgColor = isPressed ? StudioTheme.glassControlPrs : (activeAccentColor ?? StudioTheme.accentBlue).withAlphaComponent(0.20)
                bdrColor = (activeAccentColor ?? StudioTheme.accentBlue).withAlphaComponent(0.38)
            } else {
                fgColor = isHovered ? StudioTheme.textPrimary : StudioTheme.textSecondary
                bgColor = isPressed ? StudioTheme.glassControlPrs : (isHovered ? StudioTheme.glassControlBg : .clear)
                bdrColor = isHovered ? StudioTheme.glassRimSubtle : .clear
            }
        }

        layer?.backgroundColor = bgColor.cgColor
        layer?.borderColor = bdrColor.cgColor
        label.textColor = fgColor
        iconView.contentTintColor = fgColor
        alphaValue = isEnabled ? (alphaValueOverride ?? 1.0) : 0.38
    }

    var alphaValueOverride: CGFloat? {
        didSet { updateAppearance() }
    }
}

// MARK: - 液态玻璃双态胶囊（复制 / 移动，移动态琥珀橙警示）

final class StudioModeSwitch: NSView {
    var onModeChanged: ((OperationMode) -> Void)?
    private(set) var mode: OperationMode = .copy

    private let copyButton = NSButton(title: "", target: nil, action: nil)
    private let moveButton = NSButton(title: "", target: nil, action: nil)
    private let copyTitle: String
    private let moveTitle: String

    init(copyTitle: String = "复制", moveTitle: String = "移动") {
        self.copyTitle = copyTitle
        self.moveTitle = moveTitle
        super.init(frame: .zero)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = StudioTheme.glassControlBgCG
        layer?.borderColor = StudioTheme.glassRimSubtleCG
        layer?.borderWidth = 0.75
        layer?.cornerRadius = 14

        for (btn, title, sel) in [(copyButton, copyTitle, #selector(copyClicked)),
                                  (moveButton, moveTitle, #selector(moveClicked))] {
            btn.isBordered = false
            btn.wantsLayer = true
            btn.layer?.cornerRadius = 11.5
            btn.title = title
            btn.font = NSFont.systemFont(ofSize: 12, weight: .medium)
            btn.target = self
            btn.action = sel
            btn.translatesAutoresizingMaskIntoConstraints = false
            addSubview(btn)
        }

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 28),
            copyButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            copyButton.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            copyButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            moveButton.leadingAnchor.constraint(equalTo: copyButton.trailingAnchor, constant: 2),
            moveButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            moveButton.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            moveButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            copyButton.widthAnchor.constraint(greaterThanOrEqualToConstant: copyTitle.count > 2 ? 104 : 46),
            moveButton.widthAnchor.constraint(greaterThanOrEqualToConstant: copyTitle.count > 2 ? 78 : 54)
        ])

        setMode(.copy)
    }

    func setMode(_ newMode: OperationMode) {
        mode = newMode
        if mode == .copy {
            layer?.borderColor = StudioTheme.glassRimSubtleCG
            copyButton.layer?.backgroundColor = StudioTheme.glassControlHovCG
            copyButton.layer?.borderColor = StudioTheme.glassRimCG
            copyButton.layer?.borderWidth = 0.5
            copyButton.attributedTitle = styledTitle(copyTitle, color: StudioTheme.textPrimary, weight: .semibold)

            moveButton.layer?.backgroundColor = NSColor.clear.cgColor
            moveButton.layer?.borderWidth = 0
            moveButton.attributedTitle = styledTitle(moveTitle, color: StudioTheme.textSecondary, weight: .regular)
        } else {
            layer?.borderColor = StudioTheme.amberOrangeBdr.cgColor
            copyButton.layer?.backgroundColor = NSColor.clear.cgColor
            copyButton.layer?.borderWidth = 0
            copyButton.attributedTitle = styledTitle(copyTitle, color: StudioTheme.textSecondary, weight: .regular)

            moveButton.layer?.backgroundColor = StudioTheme.amberOrangeBg.cgColor
            moveButton.layer?.borderColor = StudioTheme.amberOrangeBdr.cgColor
            moveButton.layer?.borderWidth = 0.75
            moveButton.attributedTitle = styledTitle("● \(moveTitle)", color: StudioTheme.amberOrange, weight: .semibold)
        }
    }

    private func styledTitle(_ text: String, color: NSColor, weight: NSFont.Weight) -> NSAttributedString {
        let p = NSMutableParagraphStyle()
        p.alignment = .center
        return NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: weight),
            .foregroundColor: color,
            .paragraphStyle: p
        ])
    }

    @objc private func copyClicked() {
        guard mode != .copy else { return }
        setMode(.copy)
        onModeChanged?(.copy)
    }

    @objc private func moveClicked() {
        guard mode != .move else { return }
        setMode(.move)
        onModeChanged?(.move)
    }
}

// MARK: - 玻璃细长进度条

final class StudioThinProgressBar: NSView {
    var progress: Double = 0 {
        didSet {
            progress = max(0, min(1, progress))
            needsLayout = true
        }
    }
    var fillColor: NSColor = StudioTheme.markedGreen {
        didSet { fillLayer.backgroundColor = fillColor.cgColor }
    }

    private let fillLayer = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = StudioTheme.glassControlBgCG
        fillLayer.backgroundColor = fillColor.cgColor
        layer?.addSublayer(fillLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        let radius = bounds.height / 2
        layer?.cornerRadius = radius
        fillLayer.cornerRadius = radius
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fillLayer.frame = CGRect(x: 0, y: 0, width: bounds.width * CGFloat(progress), height: bounds.height)
        CATransaction.commit()
    }
}

// MARK: - 玻璃键帽胶囊徽章

final class StudioKeycapView: NSView {
    private let label = NSTextField(labelWithString: "")

    init(text: String, fontSize: CGFloat = 11) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = StudioTheme.keycapBgCG
        layer?.borderColor = StudioTheme.keycapBorderCG
        layer?.borderWidth = 0.75
        layer?.cornerRadius = 6

        label.stringValue = text
        label.font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .medium)
        label.textColor = StudioTheme.textPrimary
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
