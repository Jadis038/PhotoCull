// 影·筛 / PhotoCull — 右侧悬浮液态玻璃信息栏（原生 NSGlassEffectView + 通透分组卡）
import AppKit

final class InfoSidebarView: NSView {
    private let glassPanel = LiquidGlassSurface(radius: 18, variant: .regular, tint: StudioTheme.glassTintPanel, flipped: true)
    private var host: NSView { glassPanel.contentContainer }

    // 顶部文件名
    private let sectionCaption = NSTextField(labelWithString: "照片信息")
    private let fileNameLabel = NSTextField(labelWithString: "—")

    // 2×2 核心曝光参数玻璃卡片
    private let exposureCard = StudioCardView(radius: 12, flipped: true)
    private let exposureVLine = StudioTheme.makeDivider()
    private let exposureHLine = StudioTheme.makeDivider()
    private var exposureTitles: [String: NSTextField] = [:]
    private var exposureValues: [String: NSTextField] = [:]
    private let exposureKeys: [(key: String, title: String)] = [
        ("focal", "焦距"),
        ("aperture", "光圈"),
        ("shutter", "快门"),
        ("iso", "ISO")
    ]

    // 紧凑 2 列器材与文件表卡片
    private let gearCard = StudioCardView(radius: 12, flipped: true)
    private var gearTitles: [String: NSTextField] = [:]
    private var gearValues: [String: NSTextField] = [:]
    private var gearDividers: [NSView] = []
    private let gearFields: [(key: String, title: String, mono: Bool, twoLines: Bool)] = [
        ("camera", "机型", false, false),
        ("lens", "镜头", false, true),
        ("capture", "拍摄时间", true, false),
        ("resolution", "分辨率", true, false),
        ("size", "文件大小", true, false),
        ("color", "色彩空间", false, false),
        ("format", "格式", false, false)
    ]

    // 筛选标注状态卡
    private let statusCard = StudioCardView(radius: 12, flipped: true)
    private var statusTitles: [String: NSTextField] = [:]
    private var statusValues: [String: NSTextField] = [:]
    private var statusDividers: [NSView] = []
    private let statusFields: [(key: String, title: String)] = [
        ("state", "状态"),
        ("lock", "保护"),
        ("stars", "星级")
    ]

    // 紧凑进度区
    private let progressDivider = StudioTheme.makeDivider()
    private let countsLabel = NSTextField(labelWithString: "已筛 0 / 共 0")
    private let remainingLabel = NSTextField(labelWithString: "待筛 0 张")
    private let thumbProgress = StudioThinProgressBar()
    private let thumbStatusLabel = NSTextField(labelWithString: "")
    private let queueLabel = NSTextField(labelWithString: "")
    private let cancelButton = StudioButton(title: "取消队列", style: .secondary)
    private let transientStatusLabel = NSTextField(labelWithString: "")

    // 底部署名版本玻璃卡
    private let creditCard = StudioCardView(radius: 12, flipped: true)
    private let versionLabel = NSTextField(labelWithString: "\(AppInfo.name) v\(AppInfo.version)")
    private let licenseLabel = NSTextField(labelWithString: "MIT")
    private let creditLine1 = NSTextField(labelWithString: "制作：\(AppInfo.author)  ·  软件图标：Ho Wing Own")
    private let creditLine2 = NSTextField(labelWithString: "测试支持：López208")
    private let creditLine3 = NSTextField(labelWithString: "开发协作：DeepSeek / GLM / Gemini 系列 AI")

    var onCancelQueue: (() -> Void)?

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
        glassPanel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glassPanel)
        NSLayoutConstraint.activate([
            glassPanel.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassPanel.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassPanel.topAnchor.constraint(equalTo: topAnchor),
            glassPanel.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        sectionCaption.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        sectionCaption.textColor = StudioTheme.textLabel
        host.addSubview(sectionCaption)

        fileNameLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        fileNameLabel.textColor = StudioTheme.textPrimary
        fileNameLabel.maximumNumberOfLines = 2
        fileNameLabel.lineBreakMode = .byTruncatingMiddle
        fileNameLabel.cell?.wraps = true
        host.addSubview(fileNameLabel)

        // 2×2 曝光卡片
        host.addSubview(exposureCard)
        exposureCard.addSubview(exposureVLine)
        exposureCard.addSubview(exposureHLine)
        for item in exposureKeys {
            let t = NSTextField(labelWithString: item.title)
            t.font = NSFont.systemFont(ofSize: 10, weight: .medium)
            t.textColor = StudioTheme.textLabel
            exposureCard.addSubview(t)
            exposureTitles[item.key] = t

            let v = NSTextField(labelWithString: "—")
            v.font = StudioTheme.monoDigit(13.5, weight: .semibold)
            v.textColor = StudioTheme.textPrimary
            v.lineBreakMode = .byTruncatingTail
            exposureCard.addSubview(v)
            exposureValues[item.key] = v
        }

        // 器材与文件表
        host.addSubview(gearCard)
        for (idx, field) in gearFields.enumerated() {
            let t = NSTextField(labelWithString: field.title)
            t.font = NSFont.systemFont(ofSize: 11, weight: .regular)
            t.textColor = StudioTheme.textLabel
            gearCard.addSubview(t)
            gearTitles[field.key] = t

            let v = NSTextField(labelWithString: "—")
            v.font = field.mono ? StudioTheme.monoDigit(11.5, weight: .regular) : NSFont.systemFont(ofSize: 11.5, weight: .regular)
            v.textColor = StudioTheme.textPrimary
            v.alignment = .right
            v.maximumNumberOfLines = field.twoLines ? 2 : 1
            v.lineBreakMode = .byTruncatingTail
            v.cell?.wraps = field.twoLines
            gearCard.addSubview(v)
            gearValues[field.key] = v

            if idx < gearFields.count - 1 {
                let d = StudioTheme.makeDivider()
                gearCard.addSubview(d)
                gearDividers.append(d)
            }
        }

        // 状态卡
        host.addSubview(statusCard)
        for (idx, field) in statusFields.enumerated() {
            let t = NSTextField(labelWithString: field.title)
            t.font = NSFont.systemFont(ofSize: 11, weight: .regular)
            t.textColor = StudioTheme.textLabel
            statusCard.addSubview(t)
            statusTitles[field.key] = t

            let v = NSTextField(labelWithString: "—")
            v.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
            v.textColor = StudioTheme.textPrimary
            v.alignment = .right
            v.lineBreakMode = .byTruncatingTail
            statusCard.addSubview(v)
            statusValues[field.key] = v

            if idx < statusFields.count - 1 {
                let d = StudioTheme.makeDivider()
                statusCard.addSubview(d)
                statusDividers.append(d)
            }
        }

        // 紧凑进度区
        host.addSubview(progressDivider)

        countsLabel.font = StudioTheme.monoDigit(12, weight: .semibold)
        countsLabel.textColor = StudioTheme.textPrimary
        host.addSubview(countsLabel)

        remainingLabel.font = StudioTheme.monoDigit(11, weight: .regular)
        remainingLabel.textColor = StudioTheme.textSecondary
        remainingLabel.alignment = .right
        host.addSubview(remainingLabel)

        thumbProgress.fillColor = StudioTheme.accentBlue
        thumbProgress.isHidden = true
        host.addSubview(thumbProgress)

        thumbStatusLabel.font = StudioTheme.monoDigit(10.5, weight: .regular)
        thumbStatusLabel.textColor = StudioTheme.textLabel
        thumbStatusLabel.lineBreakMode = .byTruncatingTail
        host.addSubview(thumbStatusLabel)

        queueLabel.font = StudioTheme.monoDigit(11, weight: .medium)
        queueLabel.textColor = StudioTheme.amberOrange
        queueLabel.isHidden = true
        host.addSubview(queueLabel)

        cancelButton.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        cancelButton.contentInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        cancelButton.cornerRadius = 11
        cancelButton.isHidden = true
        cancelButton.target = self
        cancelButton.action = #selector(cancelQueueClicked)
        host.addSubview(cancelButton)

        transientStatusLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        transientStatusLabel.textColor = StudioTheme.textSecondary
        transientStatusLabel.maximumNumberOfLines = 1
        transientStatusLabel.lineBreakMode = .byTruncatingTail
        host.addSubview(transientStatusLabel)

        // 底部署名版本卡
        host.addSubview(creditCard)
        versionLabel.font = StudioTheme.monoDigit(11.5, weight: .semibold)
        versionLabel.textColor = StudioTheme.textPrimary
        creditCard.addSubview(versionLabel)

        licenseLabel.font = StudioTheme.monoDigit(10, weight: .medium)
        licenseLabel.textColor = StudioTheme.textLabel
        licenseLabel.alignment = .right
        creditCard.addSubview(licenseLabel)

        for line in [creditLine1, creditLine2, creditLine3] {
            line.font = NSFont.systemFont(ofSize: 10, weight: .regular)
            line.textColor = StudioTheme.textSecondary
            line.lineBreakMode = .byTruncatingTail
            creditCard.addSubview(line)
        }
        creditLine3.textColor = StudioTheme.textLabel
    }

    @objc private func cancelQueueClicked() {
        onCancelQueue?()
    }

    // MARK: - 数据更新

    func update(item: PhotoItem?) {
        guard let item else {
            fileNameLabel.stringValue = "—"
            fileNameLabel.toolTip = nil
            for (_, v) in exposureValues { v.stringValue = "—" }
            for (_, v) in gearValues { v.stringValue = "—" }
            for (_, v) in statusValues {
                v.stringValue = "—"
                v.textColor = StudioTheme.textSecondary
            }
            return
        }

        let meta = item.metadata
        fileNameLabel.stringValue = item.name
        fileNameLabel.toolTip = item.currentURL.path

        setExposure("focal", MetadataFormat.focal(meta))
        setExposure("aperture", MetadataFormat.aperture(meta))
        setExposure("shutter", MetadataFormat.shutter(meta))
        setExposure("iso", MetadataFormat.iso(meta))

        setGear("camera", MetadataFormat.camera(meta))
        setGear("lens", MetadataFormat.lens(meta))
        setGear("capture", MetadataFormat.captureTime(meta))
        setGear("resolution", MetadataFormat.resolution(meta))
        setGear("size", Fmt.bytes(item.size))
        setGear("color", MetadataFormat.colorSpace(meta))
        setGear("format", MetadataFormat.format(meta))

        let stateLabel = statusValues["state"]
        switch item.markState {
        case .marked:
            stateLabel?.stringValue = item.sourceMissing ? "已筛选（源文件已移位）" : "● 已移入筛选"
            stateLabel?.textColor = StudioTheme.markedGreen
        case .queued:
            stateLabel?.stringValue = "排队中…"
            stateLabel?.textColor = StudioTheme.amberOrange
        case .processing:
            stateLabel?.stringValue = item.record?.mode == .move ? "正在移动…" : "正在复制…"
            stateLabel?.textColor = StudioTheme.amberOrange
        case .error:
            stateLabel?.stringValue = "操作失败"
            stateLabel?.textColor = StudioTheme.amberOrange
        case .none:
            stateLabel?.stringValue = "未筛选"
            stateLabel?.textColor = StudioTheme.textSecondary
        }

        let lockLabel = statusValues["lock"]
        if item.isLocked {
            lockLabel?.stringValue = "🔒 已保护（S 解锁）"
            lockLabel?.textColor = StudioTheme.amberOrange
        } else {
            lockLabel?.stringValue = "未保护"
            lockLabel?.textColor = StudioTheme.textLabel
        }

        let starsLabel = statusValues["stars"]
        if item.stars > 0 {
            starsLabel?.stringValue = String(repeating: "★", count: item.stars)
            starsLabel?.textColor = StudioTheme.amberGold
        } else {
            starsLabel?.stringValue = "—"
            starsLabel?.textColor = StudioTheme.textLabel
        }
    }

    private func setExposure(_ key: String, _ value: String) {
        exposureValues[key]?.stringValue = value.isEmpty ? "—" : value
    }

    private func setGear(_ key: String, _ value: String) {
        let text = value.isEmpty ? "—" : value
        gearValues[key]?.stringValue = text
        gearValues[key]?.toolTip = text
    }

    func setCounts(marked: Int, total: Int) {
        countsLabel.stringValue = "已筛 \(marked) / 共 \(total)"
        remainingLabel.stringValue = "待筛 \(max(0, total - marked)) 张"
    }

    func setThumbnailProgress(done: Int, total: Int) {
        guard total > 0 else {
            thumbProgress.isHidden = true
            thumbStatusLabel.stringValue = ""
            return
        }
        if done >= total {
            thumbProgress.isHidden = true
            thumbStatusLabel.stringValue = "缩略图已就绪（\(total) 张）"
        } else {
            thumbProgress.isHidden = false
            thumbProgress.progress = Double(done) / Double(total)
            thumbStatusLabel.stringValue = "正在生成缩略图 \(done) / \(total)"
        }
    }

    func setQueueCount(_ count: Int) {
        if count > 0 {
            queueLabel.stringValue = "任务队列：\(count) 项"
            queueLabel.isHidden = false
            cancelButton.isHidden = false
        } else {
            queueLabel.isHidden = true
            cancelButton.isHidden = true
        }
    }

    func setStatusText(_ text: String?) {
        transientStatusLabel.stringValue = text ?? ""
    }

    // MARK: - 布局

    override func layout() {
        super.layout()
        let pad: CGFloat = 14
        let cardW = max(120, bounds.width - pad * 2)
        var y: CGFloat = 14

        sectionCaption.frame = CGRect(x: pad, y: y, width: cardW, height: 14)
        y += 17
        fileNameLabel.frame = CGRect(x: pad, y: y, width: cardW, height: 34)
        y += 38

        // 2×2 核心曝光卡片
        let expH: CGFloat = 102
        exposureCard.frame = CGRect(x: pad, y: y, width: cardW, height: expH)
        let halfW = floor(cardW / 2)
        let halfH = floor(expH / 2)
        exposureVLine.frame = CGRect(x: halfW, y: 8, width: 1, height: expH - 16)
        exposureHLine.frame = CGRect(x: 10, y: halfH, width: cardW - 20, height: 1)

        for (index, item) in exposureKeys.enumerated() {
            let col = index % 2
            let row = index / 2
            let cellX: CGFloat = col == 0 ? 12 : halfW + 12
            let cellW: CGFloat = (col == 0 ? halfW : (cardW - halfW)) - 18
            let cellY: CGFloat = row == 0 ? 8 : halfH + 7
            exposureTitles[item.key]?.frame = CGRect(x: cellX, y: cellY, width: cellW, height: 13)
            exposureValues[item.key]?.frame = CGRect(x: cellX, y: cellY + 16, width: cellW, height: 20)
        }
        y += expH + 10

        // 器材与文件表
        let gearRowH: CGFloat = 24
        let lensRowH: CGFloat = 32
        let gearTotalH: CGFloat = 8 + CGFloat(gearFields.count - 1) * gearRowH + lensRowH + CGFloat(gearDividers.count) + 6
        gearCard.frame = CGRect(x: pad, y: y, width: cardW, height: gearTotalH)
        let labelColW: CGFloat = 56
        let valColX: CGFloat = 12 + labelColW + 6
        let valColW: CGFloat = max(60, cardW - valColX - 12)
        var gy: CGFloat = 5
        for (idx, field) in gearFields.enumerated() {
            let rh = field.twoLines ? lensRowH : gearRowH
            gearTitles[field.key]?.frame = CGRect(x: 12, y: gy + 4, width: labelColW, height: 16)
            gearValues[field.key]?.frame = CGRect(x: valColX, y: gy + (field.twoLines ? 2 : 4), width: valColW, height: field.twoLines ? 28 : 16)
            gy += rh
            if idx < gearDividers.count {
                gearDividers[idx].frame = CGRect(x: 12, y: gy, width: cardW - 24, height: 1)
                gy += 1
            }
        }
        y += gearTotalH + 10

        // 状态卡
        let statusRowH: CGFloat = 25
        let statusTotalH: CGFloat = 8 + CGFloat(statusFields.count) * statusRowH + CGFloat(statusDividers.count) + 4
        statusCard.frame = CGRect(x: pad, y: y, width: cardW, height: statusTotalH)
        var sy: CGFloat = 5
        for (idx, field) in statusFields.enumerated() {
            statusTitles[field.key]?.frame = CGRect(x: 12, y: sy + 4, width: 46, height: 16)
            statusValues[field.key]?.frame = CGRect(x: 62, y: sy + 4, width: max(60, cardW - 74), height: 16)
            sy += statusRowH
            if idx < statusDividers.count {
                statusDividers[idx].frame = CGRect(x: 12, y: sy, width: cardW - 24, height: 1)
                sy += 1
            }
        }
        y += statusTotalH + 10

        // 底部署名版本卡
        let creditH: CGFloat = 84
        let creditY = max(y + 82, bounds.height - creditH - 12)
        creditCard.frame = CGRect(x: pad, y: creditY, width: cardW, height: creditH)
        versionLabel.frame = CGRect(x: 12, y: 10, width: cardW - 60, height: 16)
        licenseLabel.frame = CGRect(x: cardW - 46, y: 11, width: 34, height: 14)
        creditLine1.frame = CGRect(x: 12, y: 30, width: cardW - 24, height: 14)
        creditLine2.frame = CGRect(x: 12, y: 46, width: cardW - 24, height: 14)
        creditLine3.frame = CGRect(x: 12, y: 62, width: cardW - 24, height: 14)

        // 紧凑进度区
        let progressBlockH: CGFloat = 78
        let progressTop = max(y, creditY - progressBlockH - 8)
        progressDivider.frame = CGRect(x: pad, y: progressTop, width: cardW, height: 1)
        countsLabel.frame = CGRect(x: pad, y: progressTop + 8, width: cardW * 0.56, height: 16)
        remainingLabel.frame = CGRect(x: pad + cardW * 0.56, y: progressTop + 9, width: cardW * 0.44, height: 15)
        thumbProgress.frame = CGRect(x: pad, y: progressTop + 28, width: cardW, height: 4)
        thumbStatusLabel.frame = CGRect(x: pad, y: progressTop + 35, width: cardW, height: 14)
        queueLabel.frame = CGRect(x: pad, y: progressTop + 53, width: cardW - 76, height: 16)
        cancelButton.frame = CGRect(x: bounds.width - pad - 70, y: progressTop + 49, width: 70, height: 22)
        transientStatusLabel.frame = CGRect(x: pad, y: progressTop + (queueLabel.isHidden ? 53 : 72), width: cardW, height: 14)
    }
}
