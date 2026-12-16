// 影·筛 / PhotoCull — 侧栏 / 缩略图条拖拽分隔条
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

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        return super.hitTest(point)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.withAlphaComponent(0.45).setStroke()
        let path = NSBezierPath()
        path.lineWidth = 1
        if axis == .vertical {
            path.move(to: NSPoint(x: bounds.midX, y: 0))
            path.line(to: NSPoint(x: bounds.midX, y: bounds.height))
        } else {
            path.move(to: NSPoint(x: 0, y: bounds.midY))
            path.line(to: NSPoint(x: bounds.width, y: bounds.midY))
        }
        path.stroke()
    }

    private func coordinate(of event: NSEvent) -> CGFloat {
        let point = convert(event.locationInWindow, from: nil)
        return axis == .vertical ? point.x : point.y
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 {
            onDoubleClick?()
            lastCoordinate = nil
            return
        }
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
        onEnd?()
    }
}
