import CoreGraphics
import Foundation

public enum Material: String, Codable, CaseIterable, Sendable {
    case glass = "液态玻璃"
    case blur = "毛玻璃"
    case clear = "透明"
}

public enum IconSize: String, CaseIterable, Codable, Sendable {
    case small = "小"
    case medium = "中"
    case large = "大"
    public var points: CGFloat {
        switch self {
        case .small: 32
        case .medium: 48
        case .large: 64
        }
    }
    public var rowHeight: CGFloat { points + 32 }
}

public struct CreateShortcut: Codable, Equatable, Sendable {
    public let code: UInt16
    public let modifiers: UInt
    public let key: String

    public init(code: UInt16, modifiers: UInt, key: String) {
        self.code = code
        self.modifiers = modifiers
        self.key = key
    }
}

public struct Preferences: Codable, Sendable {
    public var createShortcut: CreateShortcut?
    public var menuBarIconHidden: Bool?
    public var showsMenuBarIcon: Bool { menuBarIconHidden != true }
    public var stableGlass: Bool?
    public var stabilizesGlass: Bool { stableGlass ?? true }
    public var glassTransparency = 100
    public var size = CGSize(width: 360, height: 240)
    public var style = Material.clear
    public var icons = IconSize.medium

    public init() {}
    public mutating func remember(_ box: Box) {
        if box.relativeFrame.width > 0 && box.relativeFrame.height > 0 { size = box.relativeFrame.size }
        style = box.style
        icons = box.iconSize
    }
    public func prepare(_ box: inout Box, in bounds: CGRect, avoiding occupied: [CGRect], display: String) {
        box.style = style
        box.iconSize = icons
        let proposed = CGRect(
            x: (bounds.midX - size.width / 2).rounded(), y: (bounds.midY - size.height / 2).rounded(),
            width: size.width, height: size.height)
        box.record(
            frame: Layout.place(proposed, in: bounds, avoiding: occupied), in: bounds, display: display)
    }
}

public enum Edge: CaseIterable, Sendable {
    case left, right, bottom, top, bottomLeft, bottomRight, topLeft, topRight

    public func enabled(whenPinned pinned: Bool, collapsed: Bool) -> Bool {
        guard !collapsed else { return false }
        return !pinned || self == .right || self == .bottom || self == .bottomRight
    }

    public func area(in r: CGRect) -> CGRect {
        switch self {
        case .left: return CGRect(x: 0, y: 12, width: 6, height: r.height - 24)
        case .right: return CGRect(x: r.width - 6, y: 12, width: 6, height: r.height - 24)
        case .bottom: return CGRect(x: 12, y: 0, width: r.width - 24, height: 6)
        case .top: return CGRect(x: 12, y: r.height - 6, width: r.width - 24, height: 6)
        case .bottomLeft: return CGRect(x: 0, y: 0, width: 12, height: 12)
        case .bottomRight: return CGRect(x: r.width - 12, y: 0, width: 12, height: 12)
        case .topLeft: return CGRect(x: 0, y: r.height - 12, width: 12, height: 12)
        case .topRight: return CGRect(x: r.width - 12, y: r.height - 12, width: 12, height: 12)
        }
    }

    public func resize(_ frame: CGRect, by delta: CGPoint, within screen: CGRect) -> CGRect {
        let f = Layout.fit(frame, in: screen)
        var x1 = f.minX
        var x2 = f.maxX
        var y1 = f.minY
        var y2 = f.maxY
        let w = min(160, screen.width)
        let h = min(120, screen.height)
        switch self {
        case .left, .bottomLeft, .topLeft: x1 = max(screen.minX, min(x1 + delta.x, x2 - w))
        case .right, .bottomRight, .topRight: x2 = min(screen.maxX, max(x2 + delta.x, x1 + w))
        default: break
        }
        switch self {
        case .bottom, .bottomLeft, .bottomRight: y1 = max(screen.minY, min(y1 + delta.y, y2 - h))
        case .top, .topLeft, .topRight: y2 = min(screen.maxY, max(y2 + delta.y, y1 + h))
        default: break
        }
        return CGRect(x: x1, y: y1, width: x2 - x1, height: y2 - y1)
    }
}

public enum Layout {
    /// Normalized bottom-left coordinates, matching an unflipped AppKit layer.
    public static func wallpaperCrop(panel: CGRect, screen: CGRect, image: CGSize) -> CGRect {
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        guard image.width > 0, image.height > 0, screen.width > 0, screen.height > 0 else { return unit }
        let scale = max(screen.width / image.width, screen.height / image.height)
        let w = image.width * scale
        let h = image.height * scale
        return CGRect(
            x: 0.5 + (panel.minX - screen.midX) / w,
            y: 0.5 + (panel.minY - screen.midY) / h,
            width: panel.width / w, height: panel.height / h)
    }

    public static func fit(_ frame: CGRect, in screen: CGRect) -> CGRect {
        let w = min(screen.width, max(160, frame.width))
        let h = min(screen.height, max(120, frame.height))
        return CGRect(
            x: max(screen.minX, min(screen.maxX - w, frame.minX)),
            y: max(screen.minY, min(screen.maxY - h, frame.minY)), width: w, height: h)
    }

    /// Prefer the requested location, then the nearest open area beside an existing window.
    public static func place(_ proposed: CGRect, in screen: CGRect, avoiding occupied: [CGRect]) -> CGRect {
        let initial = fit(proposed, in: screen)
        let obstacles = occupied.filter { $0.intersects(screen) }
        guard obstacles.contains(where: { initial.intersects($0) }) else { return initial }

        let gap: CGFloat = 14
        let xs =
            [initial.minX, screen.minX, screen.maxX - initial.width]
            + obstacles.flatMap {
                [$0.maxX + gap, $0.minX - gap - initial.width]
            }
        let ys =
            [initial.minY, screen.minY, screen.maxY - initial.height]
            + obstacles.flatMap {
                [$0.minY - gap - initial.height, $0.maxY + gap]
            }
        var best = initial
        var bestOverlap = CGFloat.infinity
        var bestDistance = CGFloat.infinity
        for x in xs where x >= screen.minX && x + initial.width <= screen.maxX {
            for y in ys where y >= screen.minY && y + initial.height <= screen.maxY {
                let candidate = CGRect(origin: CGPoint(x: x, y: y), size: initial.size)
                let overlap = obstacles.reduce(CGFloat.zero) { total, rect in
                    let common = candidate.intersection(rect)
                    return total + common.width * common.height
                }
                let distance = hypot(x - initial.minX, y - initial.minY)
                if overlap < bestOverlap || (overlap == bestOverlap && distance < bestDistance) {
                    best = candidate
                    bestOverlap = overlap
                    bestDistance = distance
                }
            }
        }
        return best
    }

    /// Only separate legacy default-sized boxes in the old 24-point cascade.
    public static func restored(
        _ frame: CGRect, in screen: CGRect, originalFrames: [CGRect], occupied: [CGRect]
    ) -> CGRect {
        guard frame.size == CGSize(width: 360, height: 240),
            originalFrames.contains(frame.offsetBy(dx: -24, dy: 24))
        else { return frame }
        return place(frame, in: screen, avoiding: occupied)
    }

    /// An insertion point is a boundary between items before the original item is removed.
    public static func destination(from original: Int, before boundary: Int, count: Int) -> Int? {
        guard (0..<count).contains(original), (0...count).contains(boundary) else { return nil }
        return boundary > original ? boundary - 1 : boundary
    }

    public static func columns(width: CGFloat, icons: IconSize = .medium) -> Int {
        max(1, Int((width - 16) / (icons.points + 36)))
    }
}

public struct Box: Codable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var bookmark: Data
    public var style: Material = .clear
    private var icons: IconSize?
    public var iconSize: IconSize {
        get { icons ?? .medium }
        set { icons = newValue }
    }
    public var display = ""
    public var relativeFrame: CGRect = .zero
    public var order: [String] = []
    public var orderKeys: [String: String]?

    // Missing values preserve compatibility with layouts from before header controls.
    private var collapsed: Bool?
    private var pinned: Bool?
    private var centered: Bool?

    public var isCollapsed: Bool {
        get { collapsed ?? false }
        set { collapsed = newValue }
    }
    public var isPinned: Bool {
        get { pinned ?? false }
        set { pinned = newValue }
    }
    public var centersTitle: Bool {
        get { centered ?? true }
        set { centered = newValue }
    }

    public static let headerHeight: CGFloat = 40

    /// Keep the saved geometry expanded. Only the on-screen panel becomes a title bar.
    public func visibleFrame(for expanded: CGRect) -> CGRect {
        guard isCollapsed else { return expanded }
        let height = min(Self.headerHeight, expanded.height)
        return CGRect(x: expanded.minX, y: expanded.maxY - height, width: expanded.width, height: height)
    }

    public func expandedFrame(for panel: CGRect, in screen: CGRect) -> CGRect {
        guard isCollapsed else { return panel }
        let height = min(screen.height, max(120, relativeFrame.height))
        return CGRect(x: panel.minX, y: panel.maxY - height, width: panel.width, height: height)
    }

    public init(folder: URL) throws {
        id = UUID()
        name = folder.lastPathComponent
        bookmark = try folder.bookmarkData()
    }

    public mutating func record(frame: CGRect, in screen: CGRect, display: String) {
        self.display = display
        relativeFrame = CGRect(
            x: frame.minX - screen.minX, y: screen.maxY - frame.maxY,
            width: frame.width, height: frame.height)
    }

    public func frame(in screen: CGRect) -> CGRect {
        Layout.fit(
            CGRect(
                x: screen.minX + relativeFrame.minX,
                y: screen.maxY - relativeFrame.maxY,
                width: relativeFrame.width, height: relativeFrame.height), in: screen)
    }
}
