// 影·筛 / PhotoCull — 设置窗口（macOS 原生 Liquid Glass 分组卡风格）
import AppKit

final class SettingsWindowController: NSWindowController {
    private unowned let session: ViewerSession
    private let modeSwitch = StudioModeSwitch(copyTitle: "复制（推荐）", moveTitle: "移动")
    private let concurrencyPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let cachePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let rememberCheckbox = NSButton(checkboxWithTitle: "记住上次打开的文件夹与排序", target: nil, action: nil)
    private let restoreCheckbox = NSButton(checkboxWithTitle: "启动时自动恢复上次会话", target: nil, action: nil)
    private let updateCheckbox = NSButton(checkboxWithTitle: "启动时检查 GitHub 更新", target: nil, action: nil)
    private let usageLabel = NSTextField(labelWithString: "")
    private let versionLabel = NSTextField(labelWithString: "")

    private let concurrencyValues = [0, 2, 4, 6, 8]
    private let cacheValues = [1.0, 2.0, 5.0, 10.0, 20.0]

    init(session: ViewerSession) {
        self.session = session
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 636),
                              styleMask: [.titled, .closable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "设置"
        window.isReleasedWhenClosed = false
        StudioTheme.styleWindow(window)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.center()
        super.init(window: window)
        buildUI()
        syncFromSettings()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        syncFromSettings()
        refreshUsage()
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }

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

        let stack = NSStackView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 44, left: 20, bottom: 18, right: 20)
        backdrop.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
            stack.topAnchor.constraint(equalTo: backdrop.topAnchor),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: backdrop.bottomAnchor)
        ])

        // 卡片 1：标记方式
        modeSwitch.onModeChanged = { [weak self] mode in
            self?.modeChanged(mode)
        }
        let modeHelp = helpLabel("标记会把照片复制（或移动）到当前文件夹下的「筛选」子文件夹。\n取消勾选会把「筛选」里的副本移入废纸篓，原目录文件绝不会被删除。")
        let modeCard = makeCard(title: "标记方式", views: [modeSwitch, modeHelp])
        stack.addArrangedSubview(modeCard)
        modeCard.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true

        // 卡片 2：性能与缓存
        concurrencyPopup.addItems(withTitles: ["自动（推荐）", "2 线程", "4 线程", "6 线程", "8 线程"])
        concurrencyPopup.target = self
        concurrencyPopup.action = #selector(concurrencyChanged)
        let concControl = wrapPopup(concurrencyPopup)

        cachePopup.addItems(withTitles: ["1 GB", "2 GB", "5 GB", "10 GB", "20 GB"])
        cachePopup.target = self
        cachePopup.action = #selector(cacheLimitChanged)
        let cacheControl = wrapPopup(cachePopup)

        usageLabel.font = StudioTheme.monoDigit(11.5, weight: .regular)
        usageLabel.textColor = StudioTheme.textSecondary
        let clearBtn = StudioButton(title: "清空缓存", style: .secondary, target: self, action: #selector(clearCache))
        clearBtn.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        clearBtn.cornerRadius = 13
        let openBtn = StudioButton(title: "打开数据目录", style: .secondary, target: self, action: #selector(openDataDir))
        openBtn.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        openBtn.cornerRadius = 13
        let usageSpacer = NSView()
        usageSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let usageRow = NSStackView(views: [usageLabel, usageSpacer, clearBtn, openBtn])
        usageRow.orientation = .horizontal
        usageRow.alignment = .centerY
        usageRow.spacing = 8

        let perfCard = makeCard(title: "性能与缓存", views: [
            row(title: "解码并发", control: concControl,
                detail: "自动模式在 Apple Silicon 上使用 4 线程；复制任务进行时自动降到 1。"),
            row(title: "缩略图缓存上限", control: cacheControl,
                detail: "磁盘缓存按 LRU 清理，可随时手动清空。"),
            usageRow
        ])
        stack.addArrangedSubview(perfCard)
        perfCard.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true
        usageRow.widthAnchor.constraint(equalTo: perfCard.widthAnchor, constant: -32).isActive = true

        // 卡片 3：会话与更新
        for cb in [rememberCheckbox, restoreCheckbox, updateCheckbox] {
            cb.font = NSFont.systemFont(ofSize: 12)
            cb.attributedTitle = NSAttributedString(string: cb.title, attributes: [
                .font: NSFont.systemFont(ofSize: 12),
                .foregroundColor: StudioTheme.textPrimary
            ])
        }
        rememberCheckbox.target = self
        rememberCheckbox.action = #selector(rememberChanged)
        restoreCheckbox.target = self
        restoreCheckbox.action = #selector(restoreChanged)
        updateCheckbox.target = self
        updateCheckbox.action = #selector(updateCheckChanged)

        let sessionCard = makeCard(title: "会话与更新", views: [rememberCheckbox, restoreCheckbox, updateCheckbox])
        stack.addArrangedSubview(sessionCard)
        sessionCard.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true

        // 底部署名与快捷键摘要
        let shortcutHint = helpLabel("快捷键：空格 / X 标记，Z 适应窗口，Enter 100%，↑/↓ 缩放，S 保护，1–5 星级，←/→ 切图。\n⌘Z 撤销，⌘O 打开文件夹，F11 全屏；点击左上角红色按钮直接退出。")
        versionLabel.font = StudioTheme.monoDigit(10.5, weight: .regular)
        versionLabel.textColor = StudioTheme.textLabel
        versionLabel.stringValue = "\(AppInfo.name) v\(AppInfo.version) · 制作：\(AppInfo.author) · 软件图标：Ho Wing Own · \(AppInfo.testCredit) · \(AppInfo.aiCredit)"
        versionLabel.maximumNumberOfLines = 2
        versionLabel.lineBreakMode = .byWordWrapping
        versionLabel.preferredMaxLayoutWidth = 488

        let footerCard = StudioCardView(radius: 14)
        footerCard.translatesAutoresizingMaskIntoConstraints = false
        let fStack = NSStackView(views: [shortcutHint, versionLabel])
        fStack.orientation = .vertical
        fStack.alignment = .leading
        fStack.spacing = 6
        fStack.translatesAutoresizingMaskIntoConstraints = false
        footerCard.addSubview(fStack)
        NSLayoutConstraint.activate([
            fStack.leadingAnchor.constraint(equalTo: footerCard.leadingAnchor, constant: 16),
            fStack.trailingAnchor.constraint(equalTo: footerCard.trailingAnchor, constant: -16),
            fStack.topAnchor.constraint(equalTo: footerCard.topAnchor, constant: 12),
            fStack.bottomAnchor.constraint(equalTo: footerCard.bottomAnchor, constant: -12)
        ])
        stack.addArrangedSubview(footerCard)
        footerCard.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true
    }

    private func makeCard(title: String, views: [NSView]) -> NSView {
        let card = StudioCardView(radius: 14)
        card.translatesAutoresizingMaskIntoConstraints = false

        let header = NSTextField(labelWithString: title)
        header.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        header.textColor = StudioTheme.textPrimary

        let inner = NSStackView(views: [header] + views)
        inner.orientation = .vertical
        inner.alignment = .leading
        inner.spacing = 10
        inner.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(inner)

        NSLayoutConstraint.activate([
            inner.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            inner.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            inner.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            inner.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14)
        ])
        return card
    }

    private func wrapPopup(_ popup: NSPopUpButton) -> NSView {
        let box = StudioCardView(background: StudioTheme.glassControlBg, border: StudioTheme.glassRimSubtle, radius: 13)
        box.translatesAutoresizingMaskIntoConstraints = false
        popup.isBordered = false
        popup.appearance = StudioTheme.darkAppearance
        popup.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        popup.contentTintColor = StudioTheme.textPrimary
        popup.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(popup)
        NSLayoutConstraint.activate([
            box.heightAnchor.constraint(equalToConstant: 26),
            popup.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 8),
            popup.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -5),
            popup.centerYAnchor.constraint(equalTo: box.centerYAnchor)
        ])
        return box
    }

    private func row(title: String, control: NSView, detail: String) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        label.textColor = StudioTheme.textPrimary
        label.alignment = .left
        label.widthAnchor.constraint(equalToConstant: 108).isActive = true

        let top = NSStackView(views: [label, control])
        top.orientation = .horizontal
        top.alignment = .centerY
        top.spacing = 10

        let detailLabel = helpLabel(detail)
        let container = NSStackView(views: [top, detailLabel])
        container.orientation = .vertical
        container.alignment = .leading
        container.spacing = 4
        return container
    }

    private func helpLabel(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = NSFont.systemFont(ofSize: 11)
        label.textColor = StudioTheme.textSecondary
        label.preferredMaxLayoutWidth = 480
        return label
    }

    private func syncFromSettings() {
        let settings = AppSettings.shared
        modeSwitch.setMode(settings.operationMode)
        concurrencyPopup.selectItem(at: concurrencyValues.firstIndex(of: settings.decodeConcurrency) ?? 0)
        let nearest = cacheValues.enumerated().min(by: { abs($0.element - settings.cacheLimitGB) < abs($1.element - settings.cacheLimitGB) })?.offset ?? 2
        cachePopup.selectItem(at: nearest)
        rememberCheckbox.state = settings.rememberLastFolder ? .on : .off
        restoreCheckbox.state = settings.restoreLastSession ? .on : .off
        updateCheckbox.state = settings.checkForUpdates ? .on : .off
        refreshUsage()
    }

    private func refreshUsage() {
        let size = session.diskCache.currentSize()
        usageLabel.stringValue = "当前缓存占用：\(Fmt.bytes(size))"
    }

    private func modeChanged(_ mode: OperationMode) {
        AppSettings.shared.operationMode = mode
        NotificationCenter.default.post(name: .photoCullSettingsChanged, object: nil)
    }

    @objc private func concurrencyChanged() {
        let index = concurrencyPopup.indexOfSelectedItem
        if index >= 0, index < concurrencyValues.count {
            AppSettings.shared.decodeConcurrency = concurrencyValues[index]
            session.applySettings()
        }
    }

    @objc private func cacheLimitChanged() {
        let index = cachePopup.indexOfSelectedItem
        if index >= 0, index < cacheValues.count {
            AppSettings.shared.cacheLimitGB = cacheValues[index]
            session.applySettings()
            refreshUsage()
        }
    }

    @objc private func rememberChanged() {
        AppSettings.shared.rememberLastFolder = rememberCheckbox.state == .on
    }

    @objc private func restoreChanged() {
        AppSettings.shared.restoreLastSession = restoreCheckbox.state == .on
    }

    @objc private func updateCheckChanged() {
        AppSettings.shared.checkForUpdates = updateCheckbox.state == .on
    }

    @objc private func clearCache() {
        session.clearThumbnailCache()
        refreshUsage()
    }

    @objc private func openDataDir() {
        AppInfo.ensureDirectories()
        NSWorkspace.shared.open(AppInfo.dataDirectory)
    }
}
