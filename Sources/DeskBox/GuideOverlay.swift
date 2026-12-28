import AppKit
import DeskBoxCore

/// A drag-only, click-through surface just above the desktop panels.
final class GuideOverlay: NSPanel {
    private let canvas = GuideCanvas()
    init(screen: CGRect, level: NSWindow.Level) {
        super.init(
            contentRect: screen, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
            defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        animationBehavior = .none
        collectionBehavior = [.stationary, .canJoinAllSpaces, .fullScreenNone, .ignoresCycle]
        self.level = NSWindow.Level(rawValue: level.rawValue + 1)
        contentView = canvas
    }

    func show(_ lines: [Guide], screen: CGRect) {
        if frame != screen { setFrame(screen, display: false) }
        if canvas.lines != lines || canvas.origin != screen.origin {
            canvas.lines = lines
            canvas.origin = screen.origin
            canvas.needsDisplay = true
        }
        if !isVisible { orderFrontRegardless() }
    }
}

private final class GuideCanvas: NSView {
    var lines: [Guide] = []
    var origin = CGPoint.zero

    override func draw(_ dirtyRect: NSRect) {
        dirtyRect.fill(using: .clear)
        for line in lines {
            let path = NSBezierPath()
            let a = CGPoint(x: line.start.x - origin.x, y: line.start.y - origin.y)
            let b = CGPoint(x: line.end.x - origin.x, y: line.end.y - origin.y)
            path.move(to: a)
            path.line(to: b)
            if line.kind != .edge {
                let x: CGFloat = a.x == b.x ? 5 : 0
                let y: CGFloat = a.y == b.y ? 5 : 0
                for end in [a, b] {
                    path.move(to: CGPoint(x: end.x - x, y: end.y - y))
                    path.line(to: CGPoint(x: end.x + x, y: end.y + y))
                }
            }
            path.lineCapStyle = .round
            path.lineWidth = line.kind == .edge ? 2.5 : 3.5
            NSColor.white.withAlphaComponent(0.74).setStroke()
            path.stroke()
            path.lineWidth = line.kind == .edge ? 1.25 : 2
            switch line.kind {
            case .edge: NSColor.systemBlue.setStroke()
            case .gap: NSColor.systemRed.setStroke()
            case .dimension: NSColor.systemTeal.setStroke()
            }
            path.stroke()
        }
    }
}
