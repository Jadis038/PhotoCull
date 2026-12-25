// 影·筛 / PhotoCull — 快捷键说明窗口（macOS 原生 Liquid Glass 键帽卡片版）
import AppKit

private final class FlippedClipDocumentView: NSView {
    override var isFlipped: Bool { true }
}

final class ShortcutsWindowController: NSWindowController {
    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 670),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "快捷键说明"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 520, height: 420)
        StudioTheme.styleWindow(window)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.center()
        super.init(window: window)
        buildUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        // 原生通透深色液态玻璃窗口底板
        let backdrop = NSVisualEffectView()
        backdrop.material = .hudWindow
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active
        backdrop.wantsLayer = true
        backdrop.layer?.backgroundColor = StudioTheme.color(0x111116, alpha: 0.62).cgColor
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(backdrop)
        NSLayoutConstraint.activate([
            backdrop.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            backdrop.topAnchor.constraint(equalTo: content.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.scrollerStyle = .overlay
        backdrop.addSubview(scroll)

        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: backdrop.topAnchor, constant: 34),
            scroll.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor)
        ])

        let docView = FlippedClipDocumentView()
        docView.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = docView

        let mainStack = NSStackView()
        mainStack.orientation = .vertical
        mainStack.alignment = .leading
        mainStack.spacing = 14
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(mainStack)

        NSLayoutConstraint.activate([
            docView.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            mainStack.leadingAnchor.constraint(equalTo: docView.leadingAnchor, constant: 20),
            mainStack.trailingAnchor.constraint(equalTo: docView.trailingAnchor, constant: -20),
            mainStack.topAnchor.constraint(equalTo: docView.topAnchor, constant: 10),
            mainStack.bottomAnchor.constraint(equalTo: docView.bottomAnchor, constant: -20)
        ])

        let sections: [(String, [(keys: [String], action: String)])] = [
            ("标记与筛选", [
                (["空格", "X", "双击缩略图"], "标记 / 取消标记（画面停留当前图）"),
                (["S"], "保护锁定 / 解锁（锁定后禁止取消）"),
                (["1 ~ 5", "小键盘"], "标 1~5 星；同键再按清除"),
                (["0", "小键盘 0"], "清除当前图星标")
            ]),
            ("视图与缩放", [
                (["Z"], "回到适应窗口"),
                (["Enter"], "放大到 100%（像素 1:1）"),
                (["↑", "↓"], "以画面中心为锚点放大 / 缩小约 10%"),
                (["双击大图", "双指双击"], "100% ↔ 适应窗口"),
                (["F11"], "全屏 / 还原"),
                (["鼠标滚轮"], "上下平移"),
                (["Option + 滚轮"], "以指针为锚点缩放"),
                (["Command + 滚轮"], "左右平移"),
                (["Ctrl + ← / → / ↑ / ↓"], "像拖动一样平移图片"),
                (["双指滑动", "捏合"], "触控板平移 / 缩放")
            ]),
            ("浏览与文件", [
                (["←", "→"], "上一张 / 下一张"),
                (["Home", "End"], "第一张 / 最后一张"),
                (["⌘O", "Ctrl+O"], "打开文件夹"),
                (["⌘R", "F5"], "刷新文件夹"),
                (["⌘Z", "Ctrl+Z"], "撤销上一步"),
                (["帧针模式"], "滚动缩略图条，中线对准的图片即当前图")
            ]),
            ("窗口", [
                (["红色关闭按钮"], "直接退出应用（不需要 ⌘Q）")
            ])
        ]

        for (title, rows) in sections {
            let card = buildSectionCard(title: title, rows: rows)
            mainStack.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: mainStack.widthAnchor).isActive = true
        }
    }

    private func buildSectionCard(title: String, rows: [(keys: [String], action: String)]) -> NSView {
        let card = StudioCardView(radius: 14)
        card.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -10)
        ])

        let header = NSTextField(labelWithString: title)
        header.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        header.textColor = StudioTheme.textPrimary
        stack.addArrangedSubview(header)
        stack.setCustomSpacing(8, after: header)

        for (idx, item) in rows.enumerated() {
            if idx > 0 {
                let div = StudioTheme.makeDivider()
                div.translatesAutoresizingMaskIntoConstraints = false
                stack.addArrangedSubview(div)
                NSLayoutConstraint.activate([
                    div.widthAnchor.constraint(equalTo: stack.widthAnchor),
                    div.heightAnchor.constraint(equalToConstant: 1)
                ])
            }
            let row = buildRow(keys: item.keys, action: item.action)
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        return card
    }

    private func buildRow(keys: [String], action: String) -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let keyStack = NSStackView()
        keyStack.orientation = .horizontal
        keyStack.alignment = .centerY
        keyStack.spacing = 5
        keyStack.translatesAutoresizingMaskIntoConstraints = false

        for (idx, key) in keys.enumerated() {
            if idx > 0 {
                let slash = NSTextField(labelWithString: "/")
                slash.font = NSFont.systemFont(ofSize: 11)
                slash.textColor = StudioTheme.textLabel
                keyStack.addArrangedSubview(slash)
            }
            keyStack.addArrangedSubview(StudioKeycapView(text: key, fontSize: 11))
        }

        let actionLabel = NSTextField(labelWithString: action)
        actionLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        actionLabel.textColor = StudioTheme.textSecondary
        actionLabel.lineBreakMode = .byTruncatingTail
        actionLabel.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(keyStack)
        container.addSubview(actionLabel)

        NSLayoutConstraint.activate([
            container.heightAnchor.constraint(equalToConstant: 36),
            keyStack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            keyStack.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            actionLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 248),
            actionLabel.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor),
            actionLabel.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])

        return container
    }
}
