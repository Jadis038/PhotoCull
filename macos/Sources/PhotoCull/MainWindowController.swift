// 影·筛 / PhotoCull — macOS 1.1.0 主窗口（原生 Liquid Glass 悬浮玻璃岛布局）
import AppKit
import ImageIO

final class RootDropView: NSView {
    weak var controller: MainWindowController?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = StudioTheme.canvasBgCG
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        layer?.backgroundColor = StudioTheme.canvasBgCG
        registerForDraggedTypes([.fileURL])
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let urls = draggedURLs(sender), !urls.isEmpty else { return [] }
        return .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = draggedURLs(sender), let first = urls.first else { return false }
        controller?.handleDrop(first: first)
        return true
    }

    private func draggedURLs(_ sender: NSDraggingInfo) -> [URL]? {
        sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                             options: [.urlReadingFileURLsOnly: true]) as? [URL]
    }
}

/// 顶部透明悬浮工具栏容器：空白区域可拖拽窗口
private final class FloatingTopBarView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }
}

final class MainWindowController: NSWindowController, NSWindowDelegate {
    let session = ViewerSession()

    private let rootView = RootDropView()
    private let canvas = ImageCanvasView()
    private let topBar = FloatingTopBarView()
    private let topGlassGroup = LiquidGlassGroup(spacing: 8)
    private let strip = ThumbnailStripView()
    private let sidebar = InfoSidebarView()

    // 4 个悬浮液态玻璃胶囊岛
    private let folderIsland = LiquidGlassSurface(radius: 19, variant: .regular, tint: StudioTheme.glassTintDark)
    private let controlsIsland = LiquidGlassSurface(radius: 19, variant: .regular, tint: StudioTheme.glassTintDark)
    private let counterIsland = LiquidGlassSurface(radius: 19, variant: .regular, tint: StudioTheme.markedGreenBg, rimColor: StudioTheme.markedGreenBdr)
    private let utilityIsland = LiquidGlassSurface(radius: 19, variant: .regular, tint: StudioTheme.glassTintDark)

    private let openButton = StudioButton(title: "打开文件夹", symbol: "folder", style: .primaryBlue)
    private let folderLabel = NSTextField(labelWithString: "未打开文件夹")
    private let sortContainer = StudioCardView(background: StudioTheme.glassControlBg, border: StudioTheme.glassRimSubtle, radius: 13)
    private let sortPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let orderButton = StudioButton(title: "", symbol: "arrow.up", style: .secondary)
    private let modeSwitch = StudioModeSwitch(copyTitle: "复制", moveTitle: "移动")
    private let needleButton = StudioButton(title: "帧针", symbol: "scope", style: .amberGoldToggle)

    private let counterDot = NSView()
    private let counterLabel = NSTextField(labelWithString: "已筛 0 / 共 0")

    private let sidebarToggleButton = StudioButton(title: "", symbol: "sidebar.right", style: .ghost)
    private let stripToggleButton = StudioButton(title: "", symbol: "rectangle.split.3x1", style: .ghost)
    private let shortcutsButton = StudioButton(title: "", symbol: "keyboard", style: .ghost)
    private let undoButton = StudioButton(title: "", symbol: "arrow.uturn.backward", style: .ghost)
    private let settingsButton = StudioButton(title: "", symbol: "gearshape", style: .ghost)

    private let sidebarResizer = EdgeResizerView(axis: .vertical)
    private let stripResizer = EdgeResizerView(axis: .horizontal)
    private var topStackLeadingConstraint: NSLayoutConstraint!
    private var sidebarWidthConstraint: NSLayoutConstraint!
    private var stripHeightConstraint: NSLayoutConstraint!
    private var stripTrailingConstraint: NSLayoutConstraint!
    private var shortcutsWindowController: ShortcutsWindowController?

    var canvasImageForTesting: CGImage? { canvas.image }

    private var settingsWindowController: SettingsWindowController?
    private var keyMonitor: Any?
    private var notificationTokens: [NSObjectProtocol] = []
    private var displayedItem: PhotoItem?
    private var fullRequestedPath: String?
    private var thumbDone = 0
    private var thumbTotal = 0
    private var queueCount = 0
    private var lastAlertDate = Date.distantPast

    init() {
        NSApp.appearance = StudioTheme.darkAppearance

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1360, height: 900),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = AppInfo.name
        window.minSize = NSSize(width: 1020, height: 850)
        window.isReleasedWhenClosed = false
        StudioTheme.styleWindow(window, hideTitle: true)
        window.center()
        super.init(window: window)
        window.delegate = self
        window.tabbingMode = .disallowed

        setupContent()
        setupSession()
        setupShortcuts()
        syncSettingsUI()
        canvas.clear()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        notificationTokens.forEach { NotificationCenter.default.removeObserver($0) }
    }

    // MARK: - 界面搭建

    private func setupContent() {
        guard let window else { return }
        rootView.controller = self
        rootView.appearance = StudioTheme.darkAppearance
        window.contentView = rootView

        // 1. 全铺大图画布（底层，缩放到 100% 平移时照片可在液态玻璃岛下实时折射滑动）
        canvas.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(canvas)

        // 2. 悬浮底部缩略图液态玻璃坞
        strip.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(strip)

        // 3. 悬浮右侧液态玻璃信息栏
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(sidebar)
        sidebar.onCancelQueue = { [weak self] in self?.session.cancelAllOperations() }

        // 4. 悬浮液态玻璃分隔抓手
        sidebarResizer.translatesAutoresizingMaskIntoConstraints = false
        stripResizer.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(sidebarResizer)
        rootView.addSubview(stripResizer)

        // 5. 悬浮顶部液态玻璃工具栏（位于最顶层）
        topBar.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(topBar)
        buildFloatingToolbar()

        sidebarWidthConstraint = sidebar.widthAnchor.constraint(equalToConstant: 304)
        stripHeightConstraint = strip.heightAnchor.constraint(equalToConstant: 184)
        stripTrailingConstraint = strip.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -324)

        NSLayoutConstraint.activate([
            canvas.topAnchor.constraint(equalTo: rootView.topAnchor),
            canvas.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            canvas.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),

            topBar.topAnchor.constraint(equalTo: rootView.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            topBar.heightAnchor.constraint(equalToConstant: 56),

            sidebar.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 4),
            sidebar.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -10),
            sidebar.bottomAnchor.constraint(equalTo: rootView.bottomAnchor, constant: -10),
            sidebarWidthConstraint,

            strip.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 10),
            stripTrailingConstraint,
            strip.bottomAnchor.constraint(equalTo: rootView.bottomAnchor, constant: -10),
            stripHeightConstraint,

            sidebarResizer.trailingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: -1),
            sidebarResizer.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 12),
            sidebarResizer.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor, constant: -12),
            sidebarResizer.widthAnchor.constraint(equalToConstant: 8),

            stripResizer.leadingAnchor.constraint(equalTo: strip.leadingAnchor, constant: 14),
            stripResizer.trailingAnchor.constraint(equalTo: strip.trailingAnchor, constant: -14),
            stripResizer.bottomAnchor.constraint(equalTo: strip.topAnchor, constant: -1),
            stripResizer.heightAnchor.constraint(equalToConstant: 8)
        ])

        configurePaneResizing()

        canvas.onZoomReachedFull = { [weak self] in
            self?.requestFullIfNeeded()
        }
        canvas.contextMenuProvider = { [weak self] in
            self?.makeContextMenu(for: self?.displayedItem)
        }

        strip.onSelect = { [weak self] index in
            self?.session.select(index: index)
        }
        strip.onToggleMark = { [weak self] item in
            self?.session.toggleMark(item)
        }
        strip.onNeedleSelect = { [weak self] index in
            self?.session.select(index: index)
        }
        strip.setNeedleEnabled(AppSettings.shared.frameNeedleEnabled)
        strip.onRequestThumbnail = { [weak self] item in
            self?.session.requestThumbnail(for: item)
        }
        strip.cachedImage = { [weak self] item in
            self?.cachedThumbnail(for: item)
        }
        strip.contextMenuProvider = { [weak self] item in
            self?.makeContextMenu(for: item)
        }
    }

    private func buildFloatingToolbar() {
        topGlassGroup.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(topGlassGroup)

        topStackLeadingConstraint = topGlassGroup.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: 78)
        NSLayoutConstraint.activate([
            topStackLeadingConstraint,
            topGlassGroup.trailingAnchor.constraint(equalTo: topBar.trailingAnchor, constant: -12),
            topGlassGroup.centerYAnchor.constraint(equalTo: topBar.centerYAnchor, constant: 1),
            topGlassGroup.heightAnchor.constraint(equalToConstant: 38)
        ])

        // 岛 1：打开文件夹 + 文件夹名
        openButton.contentInsets = NSEdgeInsets(top: 0, left: 11, bottom: 0, right: 12)
        openButton.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        openButton.cornerRadius = 14
        openButton.target = self
        openButton.action = #selector(openFolderPressed)
        openButton.toolTip = "打开照片文件夹（⌘O）"

        folderLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        folderLabel.textColor = StudioTheme.textLabel
        folderLabel.lineBreakMode = .byTruncatingMiddle
        folderLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        folderLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let folderStack = NSStackView(views: [openButton, folderLabel])
        folderStack.orientation = .horizontal
        folderStack.alignment = .centerY
        folderStack.spacing = 10
        folderStack.translatesAutoresizingMaskIntoConstraints = false
        folderIsland.translatesAutoresizingMaskIntoConstraints = false
        folderIsland.contentContainer.addSubview(folderStack)
        NSLayoutConstraint.activate([
            folderIsland.heightAnchor.constraint(equalToConstant: 38),
            folderStack.leadingAnchor.constraint(equalTo: folderIsland.contentContainer.leadingAnchor, constant: 5),
            folderStack.trailingAnchor.constraint(equalTo: folderIsland.contentContainer.trailingAnchor, constant: -14),
            folderStack.centerYAnchor.constraint(equalTo: folderIsland.contentContainer.centerYAnchor),
            folderLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 70),
            folderLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 240)
        ])

        // 岛 2：排序 + 方向 + 复制/移动 + 帧针
        sortContainer.translatesAutoresizingMaskIntoConstraints = false
        sortPopup.isBordered = false
        sortPopup.appearance = StudioTheme.darkAppearance
        sortPopup.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        sortPopup.contentTintColor = StudioTheme.textPrimary
        sortPopup.addItems(withTitles: SortKey.allCases.map { $0.label })
        sortPopup.target = self
        sortPopup.action = #selector(sortChanged)
        sortPopup.toolTip = "排序方式"
        sortPopup.translatesAutoresizingMaskIntoConstraints = false
        sortContainer.addSubview(sortPopup)
        NSLayoutConstraint.activate([
            sortContainer.heightAnchor.constraint(equalToConstant: 28),
            sortPopup.leadingAnchor.constraint(equalTo: sortContainer.leadingAnchor, constant: 8),
            sortPopup.trailingAnchor.constraint(equalTo: sortContainer.trailingAnchor, constant: -5),
            sortPopup.centerYAnchor.constraint(equalTo: sortContainer.centerYAnchor)
        ])

        orderButton.contentInsets = NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 6)
        orderButton.cornerRadius = 14
        orderButton.target = self
        orderButton.action = #selector(orderToggled)
        orderButton.toolTip = "切换升序 / 降序"

        modeSwitch.toolTip = "标记方式：复制到「筛选」或移动到「筛选」（移动模式将移除原位文件）"
        modeSwitch.onModeChanged = { [weak self] mode in
            self?.modeSwitched(mode)
        }

        needleButton.contentInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 11)
        needleButton.cornerRadius = 14
        needleButton.isToggledOn = AppSettings.shared.frameNeedleEnabled
        needleButton.target = self
        needleButton.action = #selector(needleToggled)
        needleButton.toolTip = "帧针模式：滚动缩略图条，中心帧针对准的图片即当前图"

        let ctrlStack = NSStackView(views: [sortContainer, orderButton, modeSwitch, needleButton])
        ctrlStack.orientation = .horizontal
        ctrlStack.alignment = .centerY
        ctrlStack.spacing = 6
        ctrlStack.translatesAutoresizingMaskIntoConstraints = false
        controlsIsland.translatesAutoresizingMaskIntoConstraints = false
        controlsIsland.contentContainer.addSubview(ctrlStack)
        NSLayoutConstraint.activate([
            controlsIsland.heightAnchor.constraint(equalToConstant: 38),
            ctrlStack.leadingAnchor.constraint(equalTo: controlsIsland.contentContainer.leadingAnchor, constant: 6),
            ctrlStack.trailingAnchor.constraint(equalTo: controlsIsland.contentContainer.trailingAnchor, constant: -6),
            ctrlStack.centerYAnchor.constraint(equalTo: controlsIsland.contentContainer.centerYAnchor)
        ])

        // 岛 3：翠绿液态玻璃计数胶囊
        counterDot.translatesAutoresizingMaskIntoConstraints = false
        counterDot.wantsLayer = true
        counterDot.layer?.backgroundColor = StudioTheme.markedGreenCG
        counterDot.layer?.cornerRadius = 3.5

        counterLabel.translatesAutoresizingMaskIntoConstraints = false
        counterLabel.font = StudioTheme.monoDigit(12, weight: .semibold)
        counterLabel.textColor = StudioTheme.markedGreen
        counterLabel.setContentHuggingPriority(.required, for: .horizontal)

        counterIsland.translatesAutoresizingMaskIntoConstraints = false
        counterIsland.contentContainer.addSubview(counterDot)
        counterIsland.contentContainer.addSubview(counterLabel)
        NSLayoutConstraint.activate([
            counterIsland.heightAnchor.constraint(equalToConstant: 38),
            counterDot.leadingAnchor.constraint(equalTo: counterIsland.contentContainer.leadingAnchor, constant: 13),
            counterDot.centerYAnchor.constraint(equalTo: counterIsland.contentContainer.centerYAnchor),
            counterDot.widthAnchor.constraint(equalToConstant: 7),
            counterDot.heightAnchor.constraint(equalToConstant: 7),
            counterLabel.leadingAnchor.constraint(equalTo: counterDot.trailingAnchor, constant: 7),
            counterLabel.trailingAnchor.constraint(equalTo: counterIsland.contentContainer.trailingAnchor, constant: -14),
            counterLabel.centerYAnchor.constraint(equalTo: counterIsland.contentContainer.centerYAnchor)
        ])

        // 岛 4：工具图标胶囊
        for btn in [sidebarToggleButton, stripToggleButton, shortcutsButton, undoButton, settingsButton] {
            btn.contentInsets = NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 6)
            btn.cornerRadius = 14
        }
        sidebarToggleButton.activeAccentColor = StudioTheme.accentBlue
        sidebarToggleButton.toolTip = "显示 / 收起右侧信息栏"
        sidebarToggleButton.target = self
        sidebarToggleButton.action = #selector(sidebarTogglePressed)

        stripToggleButton.activeAccentColor = StudioTheme.accentBlue
        stripToggleButton.toolTip = "显示 / 收起下方缩略图条"
        stripToggleButton.target = self
        stripToggleButton.action = #selector(stripTogglePressed)

        shortcutsButton.toolTip = "快捷键说明"
        shortcutsButton.target = self
        shortcutsButton.action = #selector(shortcutsPressed)

        undoButton.isEnabled = false
        undoButton.toolTip = "撤销上一步（⌘Z）"
        undoButton.target = self
        undoButton.action = #selector(undoPressed)

        settingsButton.toolTip = "设置（⌘,）"
        settingsButton.target = self
        settingsButton.action = #selector(settingsPressed)

        let utilStack = NSStackView(views: [sidebarToggleButton, stripToggleButton, shortcutsButton, undoButton, settingsButton])
        utilStack.orientation = .horizontal
        utilStack.alignment = .centerY
        utilStack.spacing = 4
        utilStack.translatesAutoresizingMaskIntoConstraints = false
        utilityIsland.translatesAutoresizingMaskIntoConstraints = false
        utilityIsland.contentContainer.addSubview(utilStack)
        NSLayoutConstraint.activate([
            utilityIsland.heightAnchor.constraint(equalToConstant: 38),
            utilStack.leadingAnchor.constraint(equalTo: utilityIsland.contentContainer.leadingAnchor, constant: 6),
            utilStack.trailingAnchor.constraint(equalTo: utilityIsland.contentContainer.trailingAnchor, constant: -6),
            utilStack.centerYAnchor.constraint(equalTo: utilityIsland.contentContainer.centerYAnchor)
        ])

        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)

        let outerRow = NSStackView(views: [folderIsland, spacer, controlsIsland, counterIsland, utilityIsland])
        outerRow.orientation = .horizontal
        outerRow.alignment = .centerY
        outerRow.spacing = 8
        outerRow.translatesAutoresizingMaskIntoConstraints = false
        topGlassGroup.contentContainer.addSubview(outerRow)
        NSLayoutConstraint.activate([
            outerRow.leadingAnchor.constraint(equalTo: topGlassGroup.contentContainer.leadingAnchor),
            outerRow.trailingAnchor.constraint(equalTo: topGlassGroup.contentContainer.trailingAnchor),
            outerRow.topAnchor.constraint(equalTo: topGlassGroup.contentContainer.topAnchor),
            outerRow.bottomAnchor.constraint(equalTo: topGlassGroup.contentContainer.bottomAnchor)
        ])
    }

    private func updateCanvasSafeInsets() {
        let rightInset: CGFloat = sidebar.isHidden ? 12 : (sidebarWidthConstraint.constant + 20)
        let bottomInset: CGFloat = strip.isHidden ? 12 : (stripHeightConstraint.constant + 20)
        stripTrailingConstraint.constant = sidebar.isHidden ? -10 : -(sidebarWidthConstraint.constant + 20)
        canvas.viewportInsets = NSEdgeInsets(top: 62, left: 12, bottom: bottomInset, right: rightInset)
    }

    private func cachedThumbnail(for item: PhotoItem) -> CGImage? {
        let key = ThumbnailCache.cacheKey(url: item.decodeURL, size: item.size, mtime: item.mtime, kind: .thumb)
        return session.memoryCache.image(for: key)
    }

    // MARK: - 会话事件

    private func setupSession() {
        session.onFolderOpened = { [weak self] summary in
            guard let self else { return }
            self.folderLabel.stringValue = summary.folder.lastPathComponent
            self.folderLabel.textColor = StudioTheme.textPrimary
            self.folderLabel.toolTip = summary.folder.path
            self.window?.subtitle = summary.folder.lastPathComponent
            self.strip.setItems(self.session.items)
            self.updateCounter()
            self.updateCounts()
            self.sidebar.update(item: nil)
            if summary.total == 0 {
                self.showAlert(title: "没有可显示的照片",
                               message: "这个文件夹第一层没有支持的图片格式。\n支持 JPG / PNG / TIFF / WebP / HEIC / AVIF / JXL 以及 CR2 / CR3 / NEF / ARW / RAF / ORF / RW2 / PEF / DNG / SRW 等 RAW。")
            } else if summary.dataless > 0 {
                self.sidebar.setStatusText("\(summary.dataless) 个 iCloud 文件尚未下载")
            }
        }

        session.onScanFailed = { [weak self] message in
            self?.showAlert(title: "无法打开文件夹", message: message)
        }

        session.onSelectionChanged = { [weak self] item in
            self?.display(item)
        }

        session.onMetadataReady = { [weak self] item in
            guard let self, let displayed = self.displayedItem, displayed === item else { return }
            self.sidebar.update(item: item)
            if let size = item.nativeDisplaySize {
                self.canvas.updateNativeSize(size)
            }
        }

        session.onPreviewReady = { [weak self] path, image in
            guard let self, let displayed = self.displayedItem, displayed.url.path == path else { return }
            if let image {
                self.canvas.setImage(image, identity: path,
                                     nativeSize: displayed.nativeDisplaySize ?? .zero,
                                     resetZoom: true)
                self.sidebar.setStatusText(nil)
            } else {
                self.canvas.setPlaceholder("无法打开这个文件（\(displayed.ext.uppercased())）")
                self.sidebar.setStatusText("无法解码该格式")
            }
        }

        session.onFullReady = { [weak self] path, image in
            guard let self, let displayed = self.displayedItem, displayed.url.path == path else { return }
            if let image {
                self.canvas.setFullImage(image, identity: path)
                if displayed.nativeDisplaySize == nil {
                    self.canvas.updateNativeSize(CGSize(width: image.width, height: image.height))
                }
                self.sidebar.setStatusText("原图已加载")
            } else {
                self.sidebar.setStatusText("原图解码失败，已保留预览")
            }
        }

        session.onThumbnailReady = { [weak self] path, image in
            self?.strip.updateThumbnail(path: path, image: image)
        }

        session.onItemAuxChanged = { [weak self] item in
            guard let self else { return }
            self.strip.updateAuxState(for: item)
            if let displayed = self.displayedItem, displayed === item {
                self.sidebar.update(item: item)
            }
        }

        session.onItemMarkChanged = { [weak self] item in
            guard let self else { return }
            self.strip.updateMarkState(for: item)
            if let displayed = self.displayedItem, displayed === item {
                self.sidebar.update(item: item)
            }
            self.updateCounter()
        }

        session.onCountsChanged = { [weak self] _, _ in
            self?.updateCounts()
        }

        session.onThumbnailProgress = { [weak self] done, total in
            guard let self else { return }
            self.thumbDone = done
            self.thumbTotal = total
            self.sidebar.setThumbnailProgress(done: done, total: total)
        }

        session.onStatusText = { [weak self] text in
            self?.sidebar.setStatusText(text)
        }

        session.onError = { [weak self] message in
            self?.showAlert(title: "操作失败", message: message)
        }

        session.onUndoAvailabilityChanged = { [weak self] canUndo in
            self?.undoButton.isEnabled = canUndo
        }

        session.onQueueCountChanged = { [weak self] count in
            guard let self else { return }
            self.queueCount = count
            self.sidebar.setQueueCount(count)
            self.updateCounter()
        }

        session.onFoldersSwitched = { [weak self] in
            guard let self else { return }
            self.strip.setItems(self.session.items)
        }

        notificationTokens.append(NotificationCenter.default.addObserver(
            forName: .photoCullSettingsChanged, object: nil, queue: .main
        ) { [weak self] _ in
            self?.syncSettingsUI()
            self?.session.applySettings()
        })
    }

    private func display(_ item: PhotoItem) {
        displayedItem = item
        fullRequestedPath = nil
        sidebar.update(item: item)
        canvas.setImage(nil, identity: item.url.path,
                        nativeSize: item.nativeDisplaySize ?? .zero,
                        resetZoom: true, placeholder: "正在解码 \(item.name)…")
        if let index = session.items.firstIndex(where: { $0 === item }) {
            strip.setSelected(index: index, scroll: true)
        }
        sidebar.setStatusText(nil)
    }

    private func updateCounter() {
        let marked = session.markedCount
        let total = session.items.count
        var text = "已筛 \(marked) / 共 \(total)"
        if queueCount > 0 { text += " · 队列 \(queueCount)" }
        counterLabel.stringValue = text
    }

    private func updateCounts() {
        sidebar.setCounts(marked: session.markedCount, total: session.items.count)
        updateCounter()
    }

    private func requestFullIfNeeded() {
        guard let item = displayedItem else { return }
        guard fullRequestedPath != item.url.path else { return }
        fullRequestedPath = item.url.path
        sidebar.setStatusText("正在加载原图…")
        session.requestFull(for: item)
    }

    // MARK: - 操作

    @objc func openFolderPressed() {
        openFolderPanel()
    }

    func openFolderPanel() {
        let panel = NSOpenPanel()
        panel.appearance = StudioTheme.darkAppearance
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.prompt = "打开"
        panel.message = "选择包含照片的文件夹，或选择单张图片"
        if panel.runModal() == .OK, let url = panel.url {
            requestOpen(url)
        }
    }

    func openPath(_ url: URL) {
        requestOpen(url)
    }

    func handleDrop(first: URL) {
        requestOpen(first)
    }

    private func requestOpen(_ url: URL) {
        if (session.ensureEngine()?.queueCount ?? 0) > 0 {
            let alert = NSAlert()
            alert.messageText = "还有复制任务正在执行"
            alert.informativeText = "切换文件夹会取消正在排队的任务。已经复制完成的文件不会受影响。"
            alert.addButton(withTitle: "继续打开并取消任务")
            alert.addButton(withTitle: "取消")
            if alert.runModal() != .alertFirstButtonReturn { return }
            session.cancelAllOperations()
        }
        session.open(url: url)
    }

    @objc private func sortChanged() {
        let index = sortPopup.indexOfSelectedItem
        guard index >= 0, index < SortKey.allCases.count else { return }
        session.setSort(key: SortKey.allCases[index], order: AppSettings.shared.sortOrder)
    }

    @objc private func orderToggled() {
        let newOrder: SortOrder = AppSettings.shared.sortOrder == .ascending ? .descending : .ascending
        AppSettings.shared.sortOrder = newOrder
        session.setSort(key: AppSettings.shared.sortKey, order: newOrder)
        syncSettingsUI()
    }

    private func modeSwitched(_ mode: OperationMode) {
        AppSettings.shared.operationMode = mode
        NotificationCenter.default.post(name: .photoCullSettingsChanged, object: nil)
    }

    @objc private func undoPressed() {
        session.undo()
    }

    @objc func settingsPressed() {
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController(session: session)
        }
        settingsWindowController?.showWindow(nil)
        settingsWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func refreshAction() {
        session.refresh()
    }

    @objc func undoAction() {
        session.undo()
    }

    @objc func fitAction() {
        canvas.zoomToFit()
    }

    @objc func actualAction() {
        canvas.zoomToActual()
    }

    @objc func zoomInAction() {
        canvas.zoomIn()
    }

    @objc func zoomOutAction() {
        canvas.zoomOut()
    }

    @objc func cancelAllAction() {
        session.cancelAllOperations()
    }

    private func syncSettingsUI() {
        modeSwitch.setMode(AppSettings.shared.operationMode)
        let sortKeys = SortKey.allCases
        if let index = sortKeys.firstIndex(of: AppSettings.shared.sortKey) {
            sortPopup.selectItem(at: index)
        }
        orderButton.symbolName = AppSettings.shared.sortOrder == .ascending ? "arrow.up" : "arrow.down"
        orderButton.toolTip = "当前\(AppSettings.shared.sortOrder.label)，点击切换"
        needleButton.isToggledOn = AppSettings.shared.frameNeedleEnabled
    }

    // MARK: - 侧栏 / 缩略图条布局

    private var maxSidebarWidth: CGFloat {
        let width = window?.contentView?.bounds.width ?? 1360
        return max(320, min(640, width - 380))
    }

    private var maxStripHeight: CGFloat {
        let height = window?.contentView?.bounds.height ?? 900
        return max(160, height - 76 - 170)
    }

    private func clamp(_ value: CGFloat, _ lower: CGFloat, _ upper: CGFloat) -> CGFloat {
        min(upper, max(lower, value))
    }

    private func configurePaneResizing() {
        let settings = AppSettings.shared
        let width = clamp(CGFloat(settings.sidebarWidth), 252, maxSidebarWidth)
        let height = clamp(CGFloat(settings.stripHeight), 108, maxStripHeight)
        sidebarWidthConstraint.constant = settings.sidebarCollapsed ? 0 : width
        stripHeightConstraint.constant = settings.stripCollapsed ? 0 : height
        sidebar.isHidden = settings.sidebarCollapsed
        strip.isHidden = settings.stripCollapsed
        sidebarResizer.isHidden = settings.sidebarCollapsed
        stripResizer.isHidden = settings.stripCollapsed
        updatePaneButtonStates()
        updateCanvasSafeInsets()

        sidebarResizer.onDrag = { [weak self] delta in
            guard let self, !self.sidebar.isHidden else { return }
            let newWidth = self.clamp(self.sidebarWidthConstraint.constant - delta, 252, self.maxSidebarWidth)
            self.sidebarWidthConstraint.constant = newWidth
            self.updateCanvasSafeInsets()
            self.rootView.layoutSubtreeIfNeeded()
        }
        sidebarResizer.onEnd = { [weak self] in
            guard let self, !self.sidebar.isHidden else { return }
            AppSettings.shared.sidebarWidth = Double(self.sidebarWidthConstraint.constant)
        }
        sidebarResizer.onDoubleClick = { [weak self] in
            self?.setSidebarCollapsed(true)
        }

        stripResizer.onDrag = { [weak self] delta in
            guard let self, !self.strip.isHidden else { return }
            let newHeight = self.clamp(self.stripHeightConstraint.constant + delta, 108, self.maxStripHeight)
            self.stripHeightConstraint.constant = newHeight
            self.updateCanvasSafeInsets()
            self.rootView.layoutSubtreeIfNeeded()
        }
        stripResizer.onEnd = { [weak self] in
            guard let self, !self.strip.isHidden else { return }
            AppSettings.shared.stripHeight = Double(self.stripHeightConstraint.constant)
        }
        stripResizer.onDoubleClick = { [weak self] in
            self?.setStripCollapsed(true)
        }
    }

    private func updatePaneButtonStates() {
        sidebarToggleButton.isToggledOn = !sidebar.isHidden
        sidebarToggleButton.alphaValueOverride = sidebar.isHidden ? 0.5 : 1.0
        stripToggleButton.isToggledOn = !strip.isHidden
        stripToggleButton.alphaValueOverride = strip.isHidden ? 0.5 : 1.0
    }

    private func setSidebarCollapsed(_ collapsed: Bool) {
        AppSettings.shared.sidebarCollapsed = collapsed
        if collapsed {
            sidebarWidthConstraint.constant = 0
            sidebar.isHidden = true
            sidebarResizer.isHidden = true
        } else {
            sidebar.isHidden = false
            sidebarWidthConstraint.constant = clamp(CGFloat(AppSettings.shared.sidebarWidth), 252, maxSidebarWidth)
            sidebarResizer.isHidden = false
        }
        updatePaneButtonStates()
        updateCanvasSafeInsets()
        rootView.layoutSubtreeIfNeeded()
    }

    private func setStripCollapsed(_ collapsed: Bool) {
        AppSettings.shared.stripCollapsed = collapsed
        if collapsed {
            stripHeightConstraint.constant = 0
            strip.isHidden = true
            stripResizer.isHidden = true
        } else {
            strip.isHidden = false
            stripHeightConstraint.constant = clamp(CGFloat(AppSettings.shared.stripHeight), 108, maxStripHeight)
            stripResizer.isHidden = false
        }
        updatePaneButtonStates()
        updateCanvasSafeInsets()
        rootView.layoutSubtreeIfNeeded()
    }

    @objc private func sidebarTogglePressed() {
        setSidebarCollapsed(!sidebar.isHidden)
    }

    @objc private func stripTogglePressed() {
        setStripCollapsed(!strip.isHidden)
    }

    // MARK: - 快捷键

    private func setupShortcuts() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleKey(event) ?? event
        }
    }

    private func handleKey(_ event: NSEvent) -> NSEvent? {
        guard let window, window.isKeyWindow, window.attachedSheet == nil else { return event }
        if let responder = window.firstResponder, responder is NSTextView { return event }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let characters = event.charactersIgnoringModifiers?.lowercased() ?? ""

        if flags.contains(.option) || flags.contains(.command) {
            return event
        }
        if flags.contains(.control) {
            switch event.keyCode {
            case 123:
                canvas.panByStep(dx: -56, dy: 0)
                return nil
            case 124:
                canvas.panByStep(dx: 56, dy: 0)
                return nil
            case 126:
                canvas.panByStep(dx: 0, dy: 56)
                return nil
            case 125:
                canvas.panByStep(dx: 0, dy: -56)
                return nil
            default:
                break
            }
            if characters == "z" {
                session.undo()
                return nil
            }
            if characters == "o" {
                openFolderPanel()
                return nil
            }
            return event
        }

        switch event.keyCode {
        case 123: // ←
            session.select(offset: -1)
            return nil
        case 124: // →
            session.select(offset: 1)
            return nil
        case 126: // ↑
            canvas.zoomInStep()
            return nil
        case 125: // ↓
            canvas.zoomOutStep()
            return nil
        case 36, 76: // Enter / 小键盘 Enter
            canvas.zoomToActual(anchor: nil)
            return nil
        case 115: // Home
            if !session.items.isEmpty { session.select(index: 0) }
            return nil
        case 119: // End
            if !session.items.isEmpty { session.select(index: session.items.count - 1) }
            return nil
        case 96: // F5
            session.refresh()
            return nil
        case 103: // F11
            window.toggleFullScreen(nil)
            return nil
        case 49: // 空格
            toggleCurrentMark()
            return nil
        default:
            break
        }

        if characters == "x" {
            toggleCurrentMark()
            return nil
        }
        if characters == "s" {
            if let item = session.currentItem { session.toggleLock(item) }
            return nil
        }
        if characters == "z" {
            canvas.zoomToFit()
            return nil
        }
        if characters == "0" {
            if let item = session.currentItem { session.setStars(item, 0) }
            return nil
        }
        if let digit = Int(characters), (1...5).contains(digit) {
            if let item = session.currentItem { session.setStars(item, digit) }
            return nil
        }
        if characters == "+" || characters == "=" {
            canvas.zoomIn()
            return nil
        }
        if characters == "-" {
            canvas.zoomOut()
            return nil
        }
        return event
    }

    @objc private func needleToggled() {
        let enabled = !AppSettings.shared.frameNeedleEnabled
        AppSettings.shared.frameNeedleEnabled = enabled
        needleButton.isToggledOn = enabled
        strip.setNeedleEnabled(enabled)
    }

    @objc func shortcutsPressed() {
        if shortcutsWindowController == nil {
            shortcutsWindowController = ShortcutsWindowController()
        }
        shortcutsWindowController?.showWindow(nil)
        shortcutsWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func toggleCurrentMark() {
        guard let item = session.currentItem else { return }
        session.toggleMark(item)
    }

    // MARK: - 右键菜单

    private func makeContextMenu(for item: PhotoItem?) -> NSMenu {
        let menu = NSMenu()
        if let item {
            let markTitle: String
            switch item.markState {
            case .marked: markTitle = "取消筛选"
            case .queued, .processing: markTitle = "取消排队的操作"
            default: markTitle = "移入筛选"
            }
            let markItem = NSMenuItem(title: markTitle, action: #selector(contextToggleMark(_:)), keyEquivalent: "")
            markItem.target = self
            markItem.representedObject = item
            menu.addItem(markItem)

            let reveal = NSMenuItem(title: "在访达中显示", action: #selector(contextReveal(_:)), keyEquivalent: "")
            reveal.target = self
            reveal.representedObject = item
            menu.addItem(reveal)
            menu.addItem(.separator())
        }
        let fit = NSMenuItem(title: "适应窗口", action: #selector(fitAction), keyEquivalent: "0")
        fit.target = self
        menu.addItem(fit)
        let actual = NSMenuItem(title: "100% 原图", action: #selector(actualAction), keyEquivalent: "1")
        actual.target = self
        menu.addItem(actual)
        menu.addItem(.separator())
        let refresh = NSMenuItem(title: "刷新文件夹", action: #selector(refreshAction), keyEquivalent: "r")
        refresh.target = self
        menu.addItem(refresh)
        return menu
    }

    @objc private func contextToggleMark(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? PhotoItem else { return }
        session.toggleMark(item)
    }

    @objc private func contextReveal(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? PhotoItem else { return }
        FileTools.revealInFinder(item.decodeURL)
    }

    // MARK: - 关于

    func showAbout() {
        let alert = NSAlert()
        alert.messageText = "\(AppInfo.name)  v\(AppInfo.version)"
        alert.informativeText = """
        macOS 原生 Liquid Glass 照片筛选工具 · 复制到「筛选」而不动原文件

        制作：\(AppInfo.author)
        软件图标：Ho Wing Own（YSLGOG）
        \(AppInfo.testCredit)
        开发协作：DeepSeek / GLM / Gemini 系列 AI
        主代码许可：MIT
        RAW 解码：macOS ImageIO 系统框架
        界面材质：macOS 原生 Liquid Glass（NSGlassEffectView）

        数据目录：~/Library/Application Support/影·筛
        点击左上角红色按钮会直接退出应用。
        """
        alert.addButton(withTitle: "好")
        if let icon = NSApp.applicationIconImage {
            alert.icon = icon
        }
        alert.runModal()
    }

    // MARK: - 提示

    private func showAlert(title: String, message: String) {
        let now = Date()
        if now.timeIntervalSince(lastAlertDate) < 0.5 { return }
        lastAlertDate = now
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        if let window, window.isVisible {
            alert.beginSheetModal(for: window, completionHandler: nil)
        } else {
            alert.runModal()
        }
    }

    // MARK: - 窗口

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        true
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        topStackLeadingConstraint.constant = 16
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        topStackLeadingConstraint.constant = 78
    }

    func windowDidResize(_ notification: Notification) {
        if !sidebar.isHidden {
            sidebarWidthConstraint.constant = clamp(sidebarWidthConstraint.constant, 252, maxSidebarWidth)
        }
        if !strip.isHidden {
            stripHeightConstraint.constant = clamp(stripHeightConstraint.constant, 108, maxStripHeight)
        }
        updateCanvasSafeInsets()
        rootView.layoutSubtreeIfNeeded()
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing == window else { return }
        // 用户要求：红色按钮直接退出，而不是只关窗口
        session.cancelAllOperations()
        NSApp.terminate(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if window?.firstResponder === window {
            window?.makeFirstResponder(canvas)
        }
    }
}
