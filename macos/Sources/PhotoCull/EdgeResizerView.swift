// 影·筛 / PhotoCull — 悬浮玻璃面板拖拽分隔抓手（8pt 热区，常态微光细胶囊，悬停/拖拽高亮蓝色）
import AppKit

final class EdgeResizerView: NSView {
    enum Axis {
        case vertical   // 调宽度，光标左右
        case horizontal // 调高度，光标上下
    }

    let axis: Axis
    var onDrag: ((CGFloat) -> Void)?
    var onEnd: (() -> Void)?
    var onDoubleClick: (() -> Void)?

    private var lastCoordinate: CGFloat?
    private var isHovered = false
    private var isDragging = false
    private var trackingArea: NSTrackingArea?

    init(axis: Axis) {
        self.axis = axis
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: axis == .vertical ? .resizeLeftRight : .resizeUpDown)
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
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        return super.hitTest(point)
    }

    override func draw(_ dirtyRect: NSRect) {
        let highlighted = isHovered || isDragging
        if highlighted {
            StudioTheme.accentBlue.withAlphaComponent(0.9).setFill()
            if axis == .vertical {
                let rect = NSRect(x: floor((bounds.width - 3) / 2), y: 8, width: 3, height: max(20, bounds.height - 16))
                NSBezierPath(roundedRect: rect, xRadius: 1.5, yRadius: 1.5).fill()
            } else {
                let rect = NSRect(x: 8, y: floor((bounds.height - 3) / 2), width: max(20, bounds.width - 16), height: 3)
                NSBezierPath(roundedRect: rect, xRadius: 1.5, yRadius: 1.5).fill()
            }
        } else {
            // 常态极简居中抓手胶囊，保持悬浮玻璃岛之间的通透呼吸感
            StudioTheme.color(0xFFFFFF, alpha: 0.16).setFill()
            if axis == .vertical {
                let h: CGFloat = min(44, bounds.height * 0.3)
                let rect = NSRect(x: floor((bounds.width - 2) / 2), y: floor((bounds.height - h) / 2), width: 2, height: h)
                NSBezierPath(roundedRect: rect, xRadius: 1, yRadius: 1).fill()
            } else {
                let w: CGFloat = min(44, bounds.width * 0.3)
                let rect = NSRect(x: floor((bounds.width - w) / 2), y: floor((bounds.height - 2) / 2), width: w, height: 2)
                NSBezierPath(roundedRect: rect, xRadius: 1, yRadius: 1).fill()
            }
        }
    }

    private func coordinate(of event: NSEvent) -> CGFloat {
        let point = convert(event.locationInWindow, from: nil)
        return axis == .vertical ? point.x : point.y
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 {
            onDoubleClick?()
            lastCoordinate = nil
            isDragging = false
            needsDisplay = true
            return
        }
        isDragging = true
        needsDisplay = true
        lastCoordinate = coordinate(of: event)
        window?.makeFirstResponder(nil)
    }

    override func mouseDragged(with event: NSEvent) {
        let current = coordinate(of: event)
        defer { lastCoordinate = current }
        guard let last = lastCoordinate else { return }
        let delta = current - last
        if abs(delta) > 0.01 { onDrag?(delta) }
    }

    override func mouseUp(with event: NSEvent) {
        lastCoordinate = nil
        isDragging = false
        needsDisplay = true
        onEnd?()
    }
}
