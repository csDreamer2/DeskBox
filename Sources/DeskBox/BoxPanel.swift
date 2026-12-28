import AppKit
import DeskBoxCore

extension NSScreen {
    var displayKey: String {
        guard let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
            let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue()
        else { return "" }
        return CFUUIDCreateString(nil, uuid) as String
    }

    static var underPointer: NSScreen {
        screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? screens[0]
    }
}

extension Edge {
    var cursor: NSCursor {
        let position: NSCursor.FrameResizePosition =
            switch self {
            case .left: .left
            case .right: .right
            case .top: .top
            case .bottom: .bottom
            case .bottomLeft: .bottomLeft
            case .topLeft: .topLeft
            case .bottomRight: .bottomRight
            case .topRight: .topRight
            }
        return .frameResize(position: position, directions: .all)
    }
}

final class BoxPanel: NSPanel {
    // Keep panels and guides on ordinary Spaces, but let Mission Control hide both.
    static let desktopBehavior: NSWindow.CollectionBehavior = [
        .canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenNone,
    ]

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(frame: CGRect) {
        super.init(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isFloatingPanel = false
        acceptsMouseMovedEvents = true
        hidesOnDeactivate = false
        canHide = false
        becomesKeyOnlyIfNeeded = true
        isOpaque = false
        hasShadow = false
        backgroundColor = .clear
        level = .init(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        collectionBehavior = Self.desktopBehavior
        animationBehavior = .none
    }
}

private final class HeaderButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class BoxView: NSView, NSTextFieldDelegate {
    weak var owner: BoxController?
    let title = NSTextField(labelWithString: "")
    let collapse: NSButton = HeaderButton()
    let more: NSButton = HeaderButton()
    private var collapsed: Bool { owner?.box.isCollapsed == true }
    private var pinned: Bool { owner?.box.isPinned == true }
    private var centered: Bool { owner?.box.centersTitle ?? true }
    private var titleHelp: String {
        pinned ? "双击编辑名称。位置已固定。" : "双击编辑名称，拖动标题栏移动盒子。"
    }
    let hint = NSTextField(labelWithString: "拖入应用或文件")
    let symbol = NSImageView()
    let content = NSView()
    let grid = FileGrid()
    private var background = NSView()
    private var transparent = false
    private var opaqueFallback = false
    private var drag: (edge: Edge?, point: CGPoint, frame: CGRect, screen: CGRect)?
    private(set) var overlay: GuideOverlay?
    private(set) var hoveredEdge: Edge?
    private var editing = false
    private var dropActive = false
    private let progress = NSTextField(labelWithString: "")
    private let separator = NSBox()
    private let dropBadge = NSView()
    private let dropLabel = NSTextField(wrappingLabelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 20
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        title.setAccessibilityHelp(titleHelp)
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        title.usesSingleLineMode = true
        title.delegate = self
        title.focusRingType = .none
        title.setAccessibilityLabel("盒子名称")
        for button in [collapse, more] {
            button.bezelStyle = .accessoryBarAction
            button.isBordered = false
            button.imagePosition = .imageOnly
            button.target = self
        }
        collapse.symbolConfiguration = .init(pointSize: 12, weight: .semibold)
        collapse.action = #selector(toggleCollapse)
        more.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "盒子菜单")
        more.action = #selector(showMenu)
        more.toolTip = "盒子菜单"
        symbol.image = NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: nil)
        symbol.symbolConfiguration = .init(pointSize: 22, weight: .regular)
        symbol.contentTintColor = .secondaryLabelColor
        hint.alignment = .center
        hint.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: 12)
        // Reuse this exact grid, selection and scroll view across material changes.
        addSubview(content)
        progress.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        progress.alignment = .center
        progress.isHidden = true
        progress.toolTip = "点右侧菜单可停止收纳，已完成的项目会保留。"
        separator.boxType = .separator
        dropLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        dropLabel.alignment = .center
        dropLabel.textColor = .white
        dropBadge.addSubview(dropLabel)
        dropBadge.isHidden = true
        dropBadge.wantsLayer = true
        dropBadge.layer?.cornerRadius = 9
        dropBadge.layer?.masksToBounds = true
        dropBadge.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.80).cgColor
        for view in [title, collapse, more, grid.scroll, symbol, hint, progress, separator, dropBadge] {
            content.addSubview(view)
        }
        // Cursor rects alone are only reliable in the key window. Desktop panels rarely become key.
        addTrackingArea(
            NSTrackingArea(
                rect: .zero,
                options: [
                    .activeAlways, .inVisibleRect,
                    .mouseMoved, .mouseEnteredAndExited,
                ], owner: self, userInfo: nil))
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func toggleCollapse() { owner?.toggleCollapse() }

    func updateHeader() {
        endDrag()
        let action = collapsed ? "展开盒子" : "收起盒子"
        collapse.image = NSImage(
            systemSymbolName: collapsed ? "chevron.down" : "chevron.up",
            accessibilityDescription: action)
        collapse.toolTip = action
        collapse.setAccessibilityLabel(action)
        title.alignment = centered ? .center : .left
        if !editing { title.setAccessibilityHelp(titleHelp) }
        grid.scroll.isHidden = collapsed
        separator.isHidden = collapsed || transparent || background is GlassSurface
        progress.isHidden = collapsed || progress.stringValue.isEmpty
        window?.isMovable = !pinned
        window?.invalidateCursorRects(for: self)
        highlight(false)
    }

    func refreshGlass() {
        guard let surface = background as? GlassSurface else { return }
        let preferences = owner?.app.preferences ?? Preferences()
        surface.stabilizeDesktop(preferences.stabilizesGlass)
        surface.setTransparency(preferences.glassTransparency)
    }

    func apply(
        _ style: Material, reduce: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    ) {
        let previous = background
        let glass = style == .glass && !reduce
        if let surface = previous as? GlassSurface {
            surface.glass.contentView = nil
            addSubview(content)
        }
        opaqueFallback = reduce
        if reduce || style == .clear {
            let plain = NSView()
            plain.wantsLayer = true
            effectiveAppearance.performAsCurrentDrawingAppearance {
                plain.layer?.backgroundColor =
                    reduce
                    ? NSColor.windowBackgroundColor.cgColor : NSColor.black.withAlphaComponent(0.16).cgColor
            }
            background = plain
        } else if style == .glass {
            background = GlassSurface(frame: bounds, content: content)
            refreshGlass()
        } else {
            let blur = NSVisualEffectView()
            blur.blendingMode = .behindWindow
            blur.material = .sidebar
            blur.state = .active
            background = blur
        }
        background.frame = bounds
        background.autoresizingMask = [.width, .height]
        if glass {
            addSubview(background)
        } else {
            addSubview(background, positioned: .below, relativeTo: content)
        }
        previous.removeFromSuperview()
        window?.hasShadow = glass
        layer?.cornerRadius = glass ? 22 : 20
        let clear = style == .clear && !reduce
        transparent = clear
        separator.isHidden = clear || collapsed || glass
        grid.clear = clear
        for label in [title, hint] {
            label.textColor = clear ? .white : (label === title ? .labelColor : .secondaryLabelColor)
            label.drawsBackground = false
            label.backgroundColor = .clear
            label.wantsLayer = true
            label.layer?.cornerRadius = 5
            label.layer?.masksToBounds = true
        }
        more.contentTintColor = clear ? .white : .labelColor
        collapse.contentTintColor = more.contentTintColor
        symbol.contentTintColor = clear ? .white : .secondaryLabelColor
        progress.textColor = clear ? .white : .labelColor
        for view in [title, hint, collapse, more, symbol, progress] {
            view.wantsLayer = true
            view.layer?.backgroundColor =
                clear ? NSColor.black.withAlphaComponent(0.38).cgColor : nil
            view.layer?.cornerRadius = view is NSButton ? 14 : 6
        }
        highlight(false)
        needsLayout = true
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if opaqueFallback {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                background.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            }
        }
        updateBorder()
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        background.frame = bounds
        if content.superview === self { content.frame = bounds }
        collapse.frame = CGRect(x: 10, y: h - 34, width: 28, height: 28)
        more.frame = CGRect(x: w - 38, y: h - 34, width: 28, height: 28)
        let inset: CGFloat = 42
        let space = max(0, w - 2 * inset)
        let progressWidth = min(space, progress.intrinsicContentSize.width + 10)
        let reserved = progress.isHidden ? 0 : progressWidth + 6
        let available = max(0, space - reserved * (centered ? 2 : 1))
        title.isHidden = available < 36
        let width =
            transparent && !editing ? min(available, title.intrinsicContentSize.width + 10) : available
        title.frame = CGRect(x: centered ? (w - width) / 2 : inset, y: h - 30, width: width, height: 20)
        let progressX = title.isHidden ? (w - progressWidth) / 2 : w - inset - progressWidth
        progress.frame = CGRect(x: progressX, y: h - 29, width: progressWidth, height: 18)
        guard !collapsed else { return }
        separator.frame = CGRect(x: 14, y: h - 39, width: w - 28, height: 1)
        grid.scroll.frame = CGRect(x: 0, y: 6, width: w, height: h - 50)
        grid.updateWidth()
        let centerY = (h - 36) / 2
        symbol.frame = CGRect(x: (w - 32) / 2, y: centerY - 3, width: 32, height: 30)
        hint.frame = CGRect(x: 12, y: centerY - 27, width: w - 24, height: 18)
        if dropActive {
            let width = min(w - 20, dropLabel.intrinsicContentSize.width + 24)
            let textBounds = NSRect(x: 0, y: 0, width: width - 18, height: 60)
            let textHeight = dropLabel.cell?.cellSize(forBounds: textBounds).height ?? 18
            dropBadge.frame = CGRect(
                x: (w - width) / 2, y: centerY - textHeight / 2 - 6,
                width: width, height: textHeight + 12)
            dropLabel.frame = dropBadge.bounds.insetBy(dx: 9, dy: 6)
        }
    }

    func showProgress(_ text: String?) {
        progress.stringValue = text ?? ""
        progress.isHidden = collapsed || text == nil
        needsLayout = true
    }

    func refreshHint() {
        let hidden = collapsed || !grid.urls.isEmpty || dropActive
        hint.isHidden = hidden
        symbol.isHidden = hidden
        hint.stringValue = owner?.folder == nil ? "文件夹不可用" : "拖入应用或文件"
    }

    private func updateBorder() {
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        layer?.borderWidth =
            dropActive
            ? 2 : (highContrast ? 1.5 : (background is GlassSurface ? 0 : (transparent ? 1.1 : 0.7)))
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let normal =
                highContrast
                ? NSColor.labelColor : NSColor.white.withAlphaComponent(transparent ? 0.60 : 0.30)
            layer?.borderColor = (dropActive ? NSColor.controlAccentColor : normal).cgColor
        }
    }

    func highlight(_ active: Bool, text: String = "") {
        dropActive = active
        updateBorder()
        refreshHint()
        dropLabel.stringValue = text
        dropBadge.isHidden = !active
        grid.scroll.alphaValue = active ? 0.45 : 1
        needsLayout = true
    }

    @objc private func showMenu() {
        owner?.menu().popUp(positioning: nil, at: CGPoint(x: 0, y: 0), in: more)
    }

    override func menu(for event: NSEvent) -> NSMenu? { owner?.menu() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        guard bounds.contains(p) else { return nil }
        if edge(at: p) != nil { return self }
        if p.y > bounds.height - Box.headerHeight {
            if collapse.frame.contains(p) || more.frame.contains(p) || (editing && title.frame.contains(p)) {
                return super.hitTest(point)
            }
            return self
        }
        return grid.urls.isEmpty ? self : super.hitTest(point)
    }

    private func edge(at p: CGPoint) -> Edge? {
        Edge.allCases.first {
            $0.enabled(whenPinned: pinned, collapsed: collapsed) && $0.area(in: bounds).contains(p)
        }
    }

    private func trackEdge(_ edge: Edge?) {
        if let edge {
            edge.cursor.set()
        } else if hoveredEdge != nil {
            NSCursor.arrow.set()
        }
        hoveredEdge = edge
    }

    override func mouseMoved(with event: NSEvent) {
        trackEdge(edge(at: convert(event.locationInWindow, from: nil)))
    }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) {
        if drag == nil { trackEdge(nil) }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        for edge in Edge.allCases where edge.enabled(whenPinned: pinned, collapsed: collapsed) {
            addCursorRect(edge.area(in: bounds), cursor: edge.cursor)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let p = convert(event.locationInWindow, from: nil)
        let edge = edge(at: p)
        if editing { window.makeFirstResponder(nil) }
        guard edge != nil || p.y > bounds.height - Box.headerHeight else { return }
        if edge == nil && event.clickCount == 2 {
            editTitle()
            return
        }
        guard let owner, edge != nil || !pinned else { return }
        trackEdge(edge)
        drag = (
            edge, NSEvent.mouseLocation, owner.expandedFrame,
            (window.screen ?? NSScreen.underPointer).visibleFrame
        )
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        let point = NSEvent.mouseLocation
        let delta = CGPoint(x: point.x - drag.point.x, y: point.y - drag.point.y)
        dragPanel(
            by: delta, within: NSScreen.underPointer.visibleFrame,
            snapping: !event.modifierFlags.contains(.option))
    }

    func dragPanel(by delta: CGPoint, within screen: CGRect, snapping: Bool = true) {
        guard let drag, let window, let owner else { return }
        let peers = snapping ? owner.app.peers(of: owner) : []
        let bounds = drag.edge == nil ? screen : drag.screen
        let result: SnapResult
        if let edge = drag.edge {
            result = Snapping.resize(drag.frame, edge: edge, by: delta, in: bounds, near: peers)
            trackEdge(edge)
        } else {
            let raw = drag.frame.offsetBy(dx: delta.x, dy: delta.y)
            result = Snapping.move(raw, collapsed: collapsed, in: bounds, near: peers)
        }
        if result.guides.isEmpty {
            if overlay?.isVisible == true { overlay?.orderOut(nil) }
        } else {
            if overlay == nil { overlay = GuideOverlay(screen: bounds, level: window.level) }
            overlay?.show(result.guides, screen: bounds)
        }
        if owner.expandedFrame != result.frame {
            owner.setExpandedFrame(result.frame, display: false)
            if drag.edge != nil { window.invalidateCursorRects(for: self) }
        }
    }

    func endDrag() {
        drag = nil
        overlay?.close()
        overlay = nil
        trackEdge(nil)
    }

    override func mouseUp(with event: NSEvent) {
        guard drag != nil else { return }
        endDrag()
        mouseMoved(with: event)
        window?.invalidateCursorRects(for: self)
        owner?.savePosition()
    }

    func editTitle() {
        guard owner?.folder != nil, owner?.busy == false else { return }
        editing = true
        needsLayout = true
        layoutSubtreeIfNeeded()
        title.isEditable = true
        title.setAccessibilityHelp("回车保存，Esc 取消。")
        window?.makeKey()
        title.selectText(nil)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            title.stringValue = owner?.box.name ?? ""
            window?.makeFirstResponder(nil)
            return true
        }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard editing else { return }
        editing = false
        needsLayout = true
        title.isEditable = false
        title.setAccessibilityHelp(titleHelp)
        title.isSelectable = false
        window?.resignKey()
        owner?.rename(title.stringValue)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { grid.validate(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        collapsed ? [] : grid.operation
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { highlight(false) }
    override func draggingEnded(_ sender: NSDraggingInfo) { highlight(false) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { grid.accept(sender, at: nil) }
}
