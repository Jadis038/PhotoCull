// 影·筛 / PhotoCull — 下方悬浮液态玻璃缩略图坞（单容器 NSGlassEffectView + 零阴影零模糊虚拟化单元）
import AppKit
import ImageIO

/// 竖向滚轮映射为横向滚动，方便鼠标用户浏览缩略图条
final class HorizontalWheelScrollView: NSScrollView {
    var onUserScroll: (() -> Void)?
    var stepModeEnabled = false
    var onStepScroll: ((Int) -> Void)?

    override func scrollWheel(with event: NSEvent) {
        onUserScroll?()
        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY
        // 帧针模式下的普通鼠标滚轮：一格 = 相邻一张，不做像素滚动
        if stepModeEnabled, !event.hasPreciseScrollingDeltas {
            let delta = abs(dy) > 0.001 ? dy : dx
            guard abs(delta) > 0.001 else { return }
            onStepScroll?(delta < 0 ? 1 : -1)
            return
        }
        if abs(dx) > abs(dy) {
            super.scrollWheel(with: event)
            return
        }
        guard let document = documentView, abs(dy) > 0.001 else { return }
        let maxX = max(0, document.frame.width - contentView.bounds.width)
        let factor: CGFloat = event.hasPreciseScrollingDeltas ? 1.0 : 18.0
        let target = contentView.bounds.origin.x - dy * factor
        let x = min(maxX, max(0, target))
        if abs(x - contentView.bounds.origin.x) > 0.01 {
            contentView.scroll(to: NSPoint(x: x, y: 0))
            reflectScrolledClipView(contentView)
        }
    }
}

final class ThumbnailStripView: NSView {
    static let cellIdentifier = NSUserInterfaceItemIdentifier("PhotoThumbCell")

    // 外层单一原生 Liquid Glass 玻璃坞（千张缩略图共用单层 GPU 材质，细胞内零模糊/零阴影）
    private let glassDock = LiquidGlassSurface(radius: 18, variant: .regular, tint: StudioTheme.glassTintPanel)
    private let scrollView = HorizontalWheelScrollView()
    private let collectionView = NSCollectionView()
    private let flowLayout = NSCollectionViewFlowLayout()
    private let emptyLabel = NSTextField(labelWithString: "打开一个文件夹开始筛选")

    private var items: [PhotoItem] = []
    private var selectedIndex: Int = -1
    private let needleView = NeedleView()
    private(set) var needleEnabled = false
    private var suppressNeedleUntil = Date.distantPast
    private var needleDrivenSelection = false

    var onNeedleSelect: ((Int) -> Void)?
    var onSelect: ((Int) -> Void)?
    var onToggleMark: ((PhotoItem) -> Void)?
    var onRequestThumbnail: ((PhotoItem) -> Void)?
    var cachedImage: ((PhotoItem) -> CGImage?)?
    var contextMenuProvider: ((PhotoItem) -> NSMenu?)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func setup() {
        wantsLayer = true
        layer?.cornerRadius = 18
        layer?.masksToBounds = true

        glassDock.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glassDock)
        NSLayoutConstraint.activate([
            glassDock.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassDock.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassDock.topAnchor.constraint(equalTo: topAnchor),
            glassDock.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasHorizontalScroller = true
        scrollView.hasVerticalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.scrollerStyle = .overlay
        addSubview(scrollView)

        flowLayout.scrollDirection = .horizontal
        flowLayout.itemSize = NSSize(width: 172, height: 154)
        flowLayout.minimumLineSpacing = 8
        flowLayout.minimumInteritemSpacing = 8
        flowLayout.sectionInset = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)

        collectionView.collectionViewLayout = flowLayout
        collectionView.isSelectable = false
        collectionView.backgroundColors = [.clear]
        collectionView.dataSource = self
        collectionView.register(ThumbnailCollectionItem.self, forItemWithIdentifier: Self.cellIdentifier)

        scrollView.documentView = collectionView
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrollBoundsChanged),
                                               name: NSView.boundsDidChangeNotification,
                                               object: scrollView.contentView)
        scrollView.onUserScroll = { [weak self] in
            guard let self else { return }
            self.suppressNeedleUntil = .distantPast
        }
        scrollView.onStepScroll = { [weak self] direction in
            self?.stepBy(direction)
        }

        needleView.translatesAutoresizingMaskIntoConstraints = false
        needleView.isHidden = true
        addSubview(needleView)
        NSLayoutConstraint.activate([
            needleView.leadingAnchor.constraint(equalTo: leadingAnchor),
            needleView.trailingAnchor.constraint(equalTo: trailingAnchor),
            needleView.topAnchor.constraint(equalTo: topAnchor),
            needleView.bottomAnchor.constraint(equalTo: bottomAnchor),

            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.alignment = .center
        emptyLabel.textColor = StudioTheme.textLabel
        emptyLabel.font = NSFont.systemFont(ofSize: 12.5)
        addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            emptyLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    func setItems(_ items: [PhotoItem]) {
        self.items = items
        selectedIndex = -1
        emptyLabel.isHidden = !items.isEmpty
        updateItemMetrics()
        updateLayoutInsets()
        updateCollectionFrame()
        collectionView.reloadData()
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 0))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        needleView.isHidden = !needleEnabled || items.isEmpty
        if needleEnabled {
            setNeedleCenter()
        }
    }

    private var viewportWidth: CGFloat {
        let value = scrollView.contentView.bounds.width
        return max(1, value > 1 ? value : bounds.width)
    }

    private var itemHeight: CGFloat {
        max(88, bounds.height - 28)
    }

    private var itemWidth: CGFloat {
        max(114, itemHeight * 1.12)
    }

    private var sideInset: CGFloat {
        guard needleEnabled else { return 12 }
        return max(12, (viewportWidth - itemWidth) / 2)
    }

    private func updateItemMetrics() {
        let size = NSSize(width: itemWidth, height: itemHeight)
        if abs(flowLayout.itemSize.width - size.width) > 0.5 ||
            abs(flowLayout.itemSize.height - size.height) > 0.5 {
            flowLayout.itemSize = size
            flowLayout.invalidateLayout()
        }
    }

    private func updateLayoutInsets() {
        let inset = NSEdgeInsets(top: 10, left: sideInset, bottom: 10, right: sideInset)
        if abs(flowLayout.sectionInset.left - inset.left) > 0.5 {
            flowLayout.sectionInset = inset
            flowLayout.invalidateLayout()
        }
    }

    private func updateCollectionFrame() {
        let height = max(bounds.height, itemHeight + 20)
        let side = sideInset
        let content = side * 2 + CGFloat(items.count) * itemWidth + CGFloat(max(0, items.count - 1)) * 8
        let width = max(viewportWidth, content)
        collectionView.frame = NSRect(x: 0, y: 0, width: width, height: height)
    }

    override func layout() {
        super.layout()
        updateItemMetrics()
        updateLayoutInsets()
        updateCollectionFrame()
        collectionView.layoutSubtreeIfNeeded()
        if needleEnabled {
            if selectedIndex >= 0 {
                syncNeedleToItem(selectedIndex)
            } else {
                setNeedleCenter()
            }
        }
    }

    func setSelected(index: Int, scroll: Bool) {
        guard index >= 0, index < items.count else { return }
        let fromNeedle = needleDrivenSelection
        needleDrivenSelection = false
        selectedIndex = index
        refreshSelectionForVisibleCells()
        guard needleEnabled else {
            if scroll { revealIndexIfNeeded(index) }
            return
        }
        if fromNeedle { return }
        if scroll { syncNeedleToItem(index) }
    }

    // MARK: - 帧针模式

    func setNeedleEnabled(_ enabled: Bool) {
        needleEnabled = enabled
        scrollView.stepModeEnabled = enabled
        needleView.isHidden = !enabled || items.isEmpty
        updateLayoutInsets()
        updateCollectionFrame()
        collectionView.layoutSubtreeIfNeeded()
        if enabled {
            if selectedIndex >= 0, selectedIndex < items.count {
                syncNeedleToItem(selectedIndex)
            } else {
                setNeedleCenter()
            }
        } else if selectedIndex >= 0 {
            revealIndexIfNeeded(selectedIndex)
        }
    }

    private var itemStride: CGFloat { itemWidth + 8 }
    private var itemCenterOffset: CGFloat { itemWidth / 2 }

    private func itemCenterX(_ index: Int) -> CGFloat {
        sideInset + CGFloat(index) * itemStride + itemCenterOffset
    }

    private func indexForCenter(_ center: CGFloat) -> Int {
        guard !items.isEmpty else { return 0 }
        let raw = (center - sideInset - itemCenterOffset) / itemStride
        return min(items.count - 1, max(0, Int(raw.rounded())))
    }

    private func setNeedleCenter() {
        needleView.needleX = bounds.midX
    }

    private func syncNeedleToItem(_ index: Int) {
        guard needleEnabled, index >= 0, index < items.count else { return }
        collectionView.layoutSubtreeIfNeeded()
        let viewport = scrollView.contentView.bounds.width
        let maxOffset = max(0, collectionView.frame.width - viewport)
        let desired = itemCenterX(index) - viewport / 2
        let offset = min(maxOffset, max(0, desired))
        suppressNeedleUntil = Date().addingTimeInterval(0.22)
        scrollView.contentView.scroll(to: NSPoint(x: offset, y: 0))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        setNeedleCenter()
        refreshSelectionForVisibleCells()
    }

    @objc private func scrollBoundsChanged() {
        guard needleEnabled, !items.isEmpty else { return }
        if Date() < suppressNeedleUntil { return }
        let visible = scrollView.contentView.bounds
        let center = visible.midX
        let candidate = indexForCenter(center)
        setNeedleCenter()
        guard candidate != selectedIndex else { return }
        needleDrivenSelection = true
        onNeedleSelect?(candidate)
    }

    private func stepBy(_ direction: Int) {
        guard needleEnabled, !items.isEmpty, direction != 0 else { return }
        let current = selectedIndex >= 0 ? selectedIndex : 0
        let target = min(items.count - 1, max(0, current + direction))
        guard target != selectedIndex else {
            setNeedleCenter()
            return
        }
        selectedIndex = target
        syncNeedleToItem(target)
        needleDrivenSelection = true
        onNeedleSelect?(target)
    }

    private func revealIndexIfNeeded(_ index: Int, attempt: Int = 0) {
        DispatchQueue.main.async { [weak self] in
            guard let self, index >= 0, index < self.items.count else { return }
            self.collectionView.layoutSubtreeIfNeeded()
            let indexPath = IndexPath(item: index, section: 0)
            guard let attributes = self.collectionView.layoutAttributesForItem(at: indexPath) else {
                if attempt < 3 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        self.revealIndexIfNeeded(index, attempt: attempt + 1)
                    }
                }
                return
            }
            let visible = self.scrollView.contentView.bounds
            let frame = attributes.frame
            let margin: CGFloat = 12
            var targetX = visible.origin.x
            if frame.minX < visible.minX + margin {
                targetX = frame.minX - margin
            } else if frame.maxX > visible.maxX - margin {
                targetX = frame.maxX - visible.maxX + margin
            } else {
                self.refreshSelectionForVisibleCells()
                return
            }
            let maxX = max(0, self.collectionView.frame.width - visible.width)
            targetX = min(maxX, max(0, targetX))
            if abs(targetX - visible.origin.x) > 0.5 {
                self.scrollView.contentView.scroll(to: NSPoint(x: targetX, y: 0))
                self.scrollView.reflectScrolledClipView(self.scrollView.contentView)
            }
            self.refreshSelectionForVisibleCells()
        }
    }

    private func refreshSelectionForVisibleCells() {
        for indexPath in collectionView.indexPathsForVisibleItems() {
            guard let cell = collectionView.item(at: indexPath) as? ThumbnailCollectionItem else { continue }
            cell.cellView.isSelectedItem = indexPath.item == selectedIndex
        }
    }

    func updateThumbnail(path: String, image: CGImage?) {
        guard let index = items.firstIndex(where: { $0.url.path == path }) else { return }
        if let cell = collectionView.item(at: IndexPath(item: index, section: 0)) as? ThumbnailCollectionItem {
            cell.cellView.setImage(image)
        }
    }

    func updateMarkState(for item: PhotoItem) {
        guard let index = items.firstIndex(where: { $0.url.path == item.url.path }) else { return }
        if let cell = collectionView.item(at: IndexPath(item: index, section: 0)) as? ThumbnailCollectionItem {
            cell.cellView.updateMarkState()
        }
    }

    func updateAuxState(for item: PhotoItem) {
        guard let index = items.firstIndex(where: { $0.url.path == item.url.path }) else { return }
        if let cell = collectionView.item(at: IndexPath(item: index, section: 0)) as? ThumbnailCollectionItem {
            cell.cellView.updateAuxBadges()
        }
    }

    func refreshVisibleItems() {
        for cell in collectionView.visibleItems() {
            guard let cell = cell as? ThumbnailCollectionItem else { continue }
            cell.cellView.refresh()
        }
    }

    func selectVisibleIndex(at point: NSPoint) -> Int? {
        guard let indexPath = collectionView.indexPathForItem(at: point) else { return nil }
        return indexPath.item
    }

    func cellIndex(for view: NSView) -> Int? {
        guard let item = items.firstIndex(where: { $0.url.path == (view as? ThumbnailItemView)?.itemPath }) else { return nil }
        return item
    }
}

extension ThumbnailStripView: NSCollectionViewDataSource {
    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        items.count
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        guard let cell = collectionView.makeItem(withIdentifier: Self.cellIdentifier, for: indexPath) as? ThumbnailCollectionItem,
              indexPath.item < items.count else {
            return NSCollectionViewItem()
        }
        let item = items[indexPath.item]
        var image = cachedImage?(item)
        if image == nil {
            onRequestThumbnail?(item)
        }
        if image == nil, item.thumbReady {
            image = cachedImage?(item)
        }
        cell.configure(item: item, image: image, selected: indexPath.item == selectedIndex)
        cell.cellView.onClick = { [weak self, weak item] in
            guard let self, let item, let index = self.items.firstIndex(where: { $0 === item }) else { return }
            self.selectedIndex = index
            self.onSelect?(index)
        }
        cell.cellView.onDoubleClick = { [weak self, weak item] in
            guard let self, let item else { return }
            self.onToggleMark?(item)
        }
        cell.cellView.menuProvider = { [weak self, weak item] in
            guard let self, let item else { return nil }
            return self.contextMenuProvider?(item)
        }
        return cell
    }
}

// MARK: - 缩略图单元（零阴影、零单元格模糊、纯 CALayer 同心圆角 + 静态复用颜色）

final class ThumbnailCollectionItem: NSCollectionViewItem {
    var cellView: ThumbnailItemView!

    override func loadView() {
        cellView = ThumbnailItemView(frame: NSRect(x: 0, y: 0, width: 172, height: 154))
        view = cellView
    }

    func configure(item: PhotoItem, image: CGImage?, selected: Bool) {
        cellView.configure(item: item, image: image, selected: selected)
    }
}

/// 22×22 翠绿圆点 + 居中矢量对勾（纯 CALayer + CAShapeLayer，零阴影开销）
private final class CheckmarkCircleView: NSView {
    private let checkLayer = CAShapeLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = StudioTheme.markedGreenCG
        layer?.cornerRadius = 11

        let path = CGMutablePath()
        path.move(to: CGPoint(x: 6.2, y: 10.8))
        path.addLine(to: CGPoint(x: 9.6, y: 7.4))
        path.addLine(to: CGPoint(x: 15.8, y: 14.2))
        checkLayer.path = path
        checkLayer.fillColor = nil
        checkLayer.strokeColor = NSColor.white.cgColor
        checkLayer.lineWidth = 2.2
        checkLayer.lineCap = .round
        checkLayer.lineJoin = .round
        layer?.addSublayer(checkLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private final class FlippedFrameView: NSView {
    override var isFlipped: Bool { true }
}

final class ThumbnailItemView: NSView {
    // 严格上下两行：上方同心圆角画框 + 下方固定高度文件名栏
    private let imageFrameView = FlippedFrameView()
    private let imageView = NSImageView()
    private let overlay = NSView()
    private let checkBadge = CheckmarkCircleView(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
    private let auxCapsule = NSView()
    private let auxLabel = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private let unsupportedLabel = NSTextField(labelWithString: "无法预览")
    private let nameLabel = NSTextField(labelWithString: "")

    private var baseImage: CGImage?
    private var displayedMarkState: MarkState = .none
    private var isHovered = false
    private var trackingArea: NSTrackingArea?

    var isSelectedItem = false {
        didSet {
            if oldValue != isSelectedItem { updateCardAppearance() }
        }
    }

    private(set) var itemPath: String = ""
    private weak var item: PhotoItem?

    var onClick: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var menuProvider: (() -> NSMenu?)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    override var isFlipped: Bool { true }

    private func setup() {
        wantsLayer = true
        layer?.cornerRadius = 11
        layer?.masksToBounds = true
        layer?.borderWidth = 0.75
        layer?.borderColor = StudioTheme.thumbBorderCG
        layer?.backgroundColor = StudioTheme.thumbCardBgCG

        imageFrameView.wantsLayer = true
        imageFrameView.layer?.backgroundColor = StudioTheme.thumbFrameBgCG
        imageFrameView.layer?.cornerRadius = 7
        imageFrameView.layer?.masksToBounds = true
        addSubview(imageFrameView)

        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        imageFrameView.addSubview(imageView)

        overlay.wantsLayer = true
        overlay.layer?.backgroundColor = StudioTheme.markedOverlayCG
        overlay.isHidden = true
        imageFrameView.addSubview(overlay)

        checkBadge.isHidden = true
        imageFrameView.addSubview(checkBadge)

        auxCapsule.wantsLayer = true
        auxCapsule.layer?.backgroundColor = StudioTheme.badgePillBgCG
        auxCapsule.layer?.borderColor = StudioTheme.badgePillBdrCG
        auxCapsule.layer?.borderWidth = 0.75
        auxCapsule.layer?.cornerRadius = 9
        auxCapsule.isHidden = true
        imageFrameView.addSubview(auxCapsule)

        auxLabel.font = StudioTheme.monoDigit(10.5, weight: .bold)
        auxLabel.textColor = StudioTheme.amberGold
        auxLabel.alignment = .center
        auxLabel.isBordered = false
        auxLabel.drawsBackground = false
        auxCapsule.addSubview(auxLabel)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.isHidden = true
        imageFrameView.addSubview(spinner)

        unsupportedLabel.font = NSFont.systemFont(ofSize: 11)
        unsupportedLabel.textColor = StudioTheme.textLabel
        unsupportedLabel.alignment = .center
        unsupportedLabel.isHidden = true
        imageFrameView.addSubview(unsupportedLabel)

        nameLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        nameLabel.textColor = StudioTheme.textSecondary
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingMiddle
        addSubview(nameLabel)
    }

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
        isHovered = true
        updateCardAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateCardAppearance()
    }

    override func layout() {
        super.layout()
        let pad: CGFloat = 5
        let nameBarH: CGFloat = 20
        let frameW = max(20, bounds.width - pad * 2)
        let frameH = max(20, bounds.height - pad - nameBarH - 3)
        let frameRect = CGRect(x: pad, y: pad, width: frameW, height: frameH)

        imageFrameView.frame = frameRect
        imageView.frame = imageFrameView.bounds
        overlay.frame = imageFrameView.bounds

        let badgeSize: CGFloat = 22
        checkBadge.frame = CGRect(x: frameW - badgeSize - 5, y: 5, width: badgeSize, height: badgeSize)

        layoutAuxCapsule()

        spinner.frame = CGRect(x: (frameW - 20) / 2, y: (frameH - 20) / 2, width: 20, height: 20)
        unsupportedLabel.frame = CGRect(x: 4, y: (frameH - 16) / 2, width: frameW - 8, height: 16)
        nameLabel.frame = CGRect(x: 6, y: frameRect.maxY + 3, width: bounds.width - 12, height: 16)
    }

    private func layoutAuxCapsule() {
        guard !auxCapsule.isHidden else { return }
        auxLabel.sizeToFit()
        let pillW = ceil(auxLabel.frame.width) + 12
        let pillH: CGFloat = 18
        auxCapsule.frame = CGRect(x: 5, y: 5, width: pillW, height: pillH)
        auxLabel.frame = CGRect(x: 6, y: 2, width: pillW - 12, height: 14)
    }

    private func updateCardAppearance() {
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if isSelectedItem {
            layer.backgroundColor = StudioTheme.selectedFillCG
            layer.borderColor = StudioTheme.accentBlueCG
            layer.borderWidth = 2
        } else if isHovered {
            layer.backgroundColor = StudioTheme.thumbHoverBgCG
            layer.borderColor = StudioTheme.thumbHoverBdrCG
            layer.borderWidth = 0.75
        } else {
            layer.backgroundColor = StudioTheme.thumbCardBgCG
            layer.borderColor = StudioTheme.thumbBorderCG
            layer.borderWidth = 0.75
        }
        CATransaction.commit()
        updateNameColor()
    }

    private func updateNameColor() {
        if displayedMarkState == .marked {
            nameLabel.textColor = StudioTheme.markedGreen
        } else if isSelectedItem {
            nameLabel.textColor = StudioTheme.textPrimary
        } else {
            nameLabel.textColor = StudioTheme.textSecondary
        }
    }

    func configure(item: PhotoItem, image: CGImage?, selected: Bool) {
        self.item = item
        self.itemPath = item.currentURL.path
        nameLabel.stringValue = item.name
        isHovered = false
        isSelectedItem = selected
        displayedMarkState = item.markState
        setImage(image, force: true)
        updateMarkState()
        updateAuxBadges()
        updateCardAppearance()
        needsLayout = true
    }

    func setImage(_ image: CGImage?, force: Bool = false) {
        if !force, image == nil, baseImage != nil { return }
        baseImage = image
        if image == nil {
            imageView.image = nil
            unsupportedLabel.isHidden = !(item?.thumbReady ?? false)
        } else {
            unsupportedLabel.isHidden = true
            applyDisplayImage()
        }
    }

    private func applyDisplayImage() {
        guard let baseImage else {
            imageView.image = nil
            return
        }
        let source = displayedMarkState == .marked ? (ImageEffects.desaturated(baseImage) ?? baseImage) : baseImage
        imageView.image = NSImage(cgImage: source, size: NSSize(width: source.width, height: source.height))
    }

    func updateMarkState() {
        guard let item else { return }
        displayedMarkState = item.markState
        switch item.markState {
        case .marked:
            checkBadge.isHidden = false
            overlay.layer?.backgroundColor = StudioTheme.markedOverlayCG
            overlay.isHidden = false
            spinner.stopAnimation(nil)
            spinner.isHidden = true
        case .queued, .processing:
            checkBadge.isHidden = true
            overlay.layer?.backgroundColor = StudioTheme.queueOverlayCG
            overlay.isHidden = false
            spinner.isHidden = false
            spinner.startAnimation(nil)
        case .none, .error:
            checkBadge.isHidden = true
            overlay.isHidden = true
            spinner.stopAnimation(nil)
            spinner.isHidden = true
        }
        updateNameColor()
        applyDisplayImage()
    }

    func refresh() {
        setImage(baseImage)
        updateMarkState()
        updateAuxBadges()
        updateCardAppearance()
    }

    func updateAuxBadges() {
        guard let item else { return }
        let locked = item.isLocked
        let stars = item.stars
        if !locked && stars <= 0 {
            auxCapsule.isHidden = true
            return
        }
        let text: String
        if locked && stars > 0 {
            text = "🔒 ★\(stars)"
        } else if locked {
            text = "🔒"
        } else {
            text = "★\(stars)"
        }
        auxLabel.stringValue = text
        auxCapsule.isHidden = false
        layoutAuxCapsule()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return super.hitTest(point) != nil ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 1 {
            onClick?()
        } else if event.clickCount % 2 == 0 {
            onDoubleClick?()
        }
    }

    override func scrollWheel(with event: NSEvent) {
        if let scrollView = enclosingScrollView {
            scrollView.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        return menuProvider?()
    }
}

/// 帧针：#FFD04B 2pt 竖线 + 顶部五边形指针头，零阴影滤镜
final class NeedleView: NSView {
    var needleX: CGFloat = 0 { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        StudioTheme.amberGold.setFill()
        let x = max(6, min(bounds.width - 6, needleX))

        let head = NSBezierPath()
        head.move(to: NSPoint(x: x - 6, y: 0))
        head.line(to: NSPoint(x: x + 6, y: 0))
        head.line(to: NSPoint(x: x + 6, y: 5))
        head.line(to: NSPoint(x: x, y: 11))
        head.line(to: NSPoint(x: x - 6, y: 5))
        head.close()
        head.fill()

        NSRect(x: x - 1, y: 10, width: 2, height: max(0, bounds.height - 10)).fill()
    }
}
