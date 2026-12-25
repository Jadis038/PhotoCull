// 影·筛 / PhotoCull — 更新提示窗口（macOS 原生 Liquid Glass 风格）
import AppKit

final class UpdateWindowController: NSWindowController, NSWindowDelegate {
    private let titleLabel = NSTextField(labelWithString: "")
    private let versionPill = NSView()
    private let versionPillLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let notesCard = StudioCardView(radius: 14)
    private let notesTextView = NSTextView()
    private let progressBar = StudioThinProgressBar()
    private let statusLabel = NSTextField(labelWithString: "")
    private let installButton = StudioButton(title: "下载并安装", symbol: "arrow.down.circle", style: .primaryBlue)
    private let laterButton = StudioButton(title: "以后再说", style: .secondary)

    private var release: UpdateRelease?
    private var isInstalling = false

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 580, height: 510),
                              styleMask: [.titled, .closable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "发现新版本"
        window.isReleasedWhenClosed = false
        StudioTheme.styleWindow(window)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.center()
        super.init(window: window)
        window.delegate = self
        buildUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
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

        titleLabel.font = NSFont.systemFont(ofSize: 19, weight: .semibold)
        titleLabel.textColor = StudioTheme.textPrimary

        versionPill.translatesAutoresizingMaskIntoConstraints = false
        versionPill.wantsLayer = true
        versionPill.layer?.backgroundColor = StudioTheme.markedGreenBg.cgColor
        versionPill.layer?.borderColor = StudioTheme.markedGreenBdr.cgColor
        versionPill.layer?.borderWidth = 0.75
        versionPill.layer?.cornerRadius = 11

        versionPillLabel.font = StudioTheme.monoDigit(11.5, weight: .semibold)
        versionPillLabel.textColor = StudioTheme.markedGreen
        versionPillLabel.translatesAutoresizingMaskIntoConstraints = false
        versionPill.addSubview(versionPillLabel)
        NSLayoutConstraint.activate([
            versionPill.heightAnchor.constraint(equalToConstant: 22),
            versionPillLabel.leadingAnchor.constraint(equalTo: versionPill.leadingAnchor, constant: 10),
            versionPillLabel.trailingAnchor.constraint(equalTo: versionPill.trailingAnchor, constant: -10),
            versionPillLabel.centerYAnchor.constraint(equalTo: versionPill.centerYAnchor)
        ])

        let headerRow = NSStackView(views: [titleLabel, versionPill])
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 10

        subtitleLabel.font = StudioTheme.monoDigit(12, weight: .regular)
        subtitleLabel.textColor = StudioTheme.textSecondary

        notesCard.translatesAutoresizingMaskIntoConstraints = false
        let notesScroll = NSScrollView()
        notesScroll.translatesAutoresizingMaskIntoConstraints = false
        notesScroll.hasVerticalScroller = true
        notesScroll.autohidesScrollers = true
        notesScroll.drawsBackground = false
        notesScroll.borderType = .noBorder
        notesScroll.scrollerStyle = .overlay

        notesTextView.isEditable = false
        notesTextView.isSelectable = true
        notesTextView.drawsBackground = false
        notesTextView.font = NSFont.systemFont(ofSize: 12.5)
        notesTextView.textColor = StudioTheme.textPrimary
        notesTextView.textContainerInset = NSSize(width: 14, height: 12)
        notesTextView.isVerticallyResizable = true
        notesTextView.isHorizontallyResizable = false
        notesTextView.autoresizingMask = [.width]
        notesTextView.frame = NSRect(x: 0, y: 0, width: 510, height: 220)
        notesTextView.textContainer?.widthTracksTextView = true
        notesScroll.documentView = notesTextView
        notesCard.addSubview(notesScroll)
        NSLayoutConstraint.activate([
            notesScroll.leadingAnchor.constraint(equalTo: notesCard.leadingAnchor, constant: 2),
            notesScroll.trailingAnchor.constraint(equalTo: notesCard.trailingAnchor, constant: -2),
            notesScroll.topAnchor.constraint(equalTo: notesCard.topAnchor, constant: 2),
            notesScroll.bottomAnchor.constraint(equalTo: notesCard.bottomAnchor, constant: -2)
        ])

        progressBar.translatesAutoresizingMaskIntoConstraints = false
        progressBar.fillColor = StudioTheme.markedGreen
        progressBar.isHidden = true

        statusLabel.font = StudioTheme.monoDigit(11.5, weight: .regular)
        statusLabel.textColor = StudioTheme.textSecondary

        installButton.contentInsets = NSEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        installButton.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        installButton.cornerRadius = 15
        installButton.target = self
        installButton.action = #selector(installPressed)

        laterButton.contentInsets = NSEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        laterButton.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        laterButton.cornerRadius = 15
        laterButton.target = self
        laterButton.action = #selector(laterPressed)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttonRow = NSStackView(views: [spacer, laterButton, installButton])
        buttonRow.orientation = .horizontal
        buttonRow.spacing = 10

        let stack = NSStackView(views: [headerRow, subtitleLabel, notesCard, progressBar, statusLabel, buttonRow])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        backdrop.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: backdrop.topAnchor, constant: 46),
            stack.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor, constant: -20),
            notesCard.widthAnchor.constraint(equalTo: stack.widthAnchor),
            notesCard.heightAnchor.constraint(greaterThanOrEqualToConstant: 230),
            progressBar.widthAnchor.constraint(equalTo: stack.widthAnchor),
            progressBar.heightAnchor.constraint(equalToConstant: 6),
            statusLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            buttonRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            installButton.heightAnchor.constraint(equalToConstant: 32),
            laterButton.heightAnchor.constraint(equalToConstant: 32)
        ])
    }

    func present(release: UpdateRelease) {
        self.release = release
        isInstalling = false
        titleLabel.stringValue = "发现影·筛新版本"
        versionPillLabel.stringValue = "v\(release.version)"
        subtitleLabel.stringValue = "当前版本 v\(AppInfo.version) · 发布于 GitHub Releases"
        notesTextView.string = release.notes
        notesTextView.textColor = StudioTheme.textPrimary
        progressBar.isHidden = true
        progressBar.progress = 0
        statusLabel.stringValue = ""
        installButton.isEnabled = true
        laterButton.isEnabled = true
        installButton.titleText = "下载并安装"
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func installPressed() {
        guard let release, !isInstalling else { return }
        isInstalling = true
        installButton.isEnabled = false
        laterButton.isEnabled = false
        progressBar.isHidden = false
        progressBar.progress = 0
        statusLabel.stringValue = "正在下载 \(release.assetName)…"

        UpdateChecker.shared.download(release, progress: { [weak self] value in
            self?.progressBar.progress = value
            self?.statusLabel.stringValue = "正在下载 \(Int(value * 100))%…"
        }, completion: { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let dmgURL):
                self.progressBar.progress = 1.0
                self.statusLabel.stringValue = "正在安装，应用即将重启…"
                UpdateChecker.shared.installDownloadedUpdate(dmgURL: dmgURL) { installResult in
                    switch installResult {
                    case .success:
                        self.statusLabel.stringValue = "安装完成，正在重启…"
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                            NSApp.terminate(nil)
                        }
                    case .failure(let error):
                        self.finishWithError(error)
                    }
                }
            case .failure(let error):
                self.finishWithError(error)
            }
        })
    }

    private func finishWithError(_ error: Error) {
        isInstalling = false
        installButton.isEnabled = true
        laterButton.isEnabled = true
        progressBar.isHidden = true
        statusLabel.stringValue = ""
        let alert = NSAlert()
        alert.messageText = "更新失败"
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "好")
        if let window { alert.beginSheetModal(for: window, completionHandler: nil) } else { alert.runModal() }
    }

    @objc private func laterPressed() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        // 只关闭更新窗口，主窗口仍在
    }
}
