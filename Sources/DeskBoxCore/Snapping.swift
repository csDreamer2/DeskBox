import CoreGraphics

public struct Guide: Equatable, Sendable {
    public let start: CGPoint
    public let end: CGPoint
    public enum Kind: Sendable { case edge, gap, dimension }
    public let kind: Kind
    public var isGap: Bool { kind == .gap }
}

public struct SnapResult: Sendable {
    public let frame: CGRect
    public let guides: [Guide]
}

/// All calculations use screen points, including on displays with a negative origin.
public enum Snapping {
    public static let tolerance: CGFloat = 6

    private enum Axis {
        case x, y
        func low(_ r: CGRect) -> CGFloat { self == .x ? r.minX : r.minY }
        func high(_ r: CGRect) -> CGFloat { self == .x ? r.maxX : r.maxY }
        var cross: Axis { self == .x ? .y : .x }
        func point(_ along: CGFloat, _ across: CGFloat) -> CGPoint {
            self == .x ? CGPoint(x: along, y: across) : CGPoint(x: across, y: along)
        }

        func match(_ moving: CGRect, _ others: [CGRect], _ screen: CGRect, limit: CGFloat) -> (
            CGFloat, [Guide]
        ) {
            let a = low(moving)
            let b = high(moving)
            var distance = limit
            var offset: CGFloat = 0
            var lines: [Guide] = []
            func eligible(_ delta: CGFloat) -> Bool {
                abs(delta) <= distance && a + delta >= low(screen) && b + delta <= high(screen)
            }
            for other in others {
                for edge in [low(other), high(other)] {
                    for source in [a, b] {
                        let delta = edge - source
                        guard eligible(delta) else { continue }
                        if lines.isEmpty || abs(delta) < distance {
                            lines = []
                            offset = delta
                            distance = abs(delta)
                        }
                        guard offset == delta else { continue }
                        let from = min(cross.low(other), cross.low(moving))
                        let to = max(cross.high(other), cross.high(moving))
                        lines.append(Guide(start: point(edge, from), end: point(edge, to), kind: .edge))
                    }
                }
            }
            // Only consecutive neighbours in the same row or column can form a spacing guide.
            guard others.count > 1 else { return (offset, lines) }
            let lane = others.filter {
                cross.high($0) > cross.low(moving) && cross.low($0) < cross.high(moving)
            }.sorted { low($0) < low($1) }
            guard lane.count >= 2 else { return (offset, lines) }
            for (left, right) in zip(lane, lane.dropFirst()) {
                let lower = max(cross.low(moving), cross.low(left), cross.low(right))
                let upper = min(cross.high(moving), cross.high(left), cross.high(right))
                guard upper > lower, high(left) < low(right) else { continue }
                let mid = (lower + upper) / 2
                let gap = low(right) - high(left)
                let width = b - a
                let targets = [low(left) - gap - width, high(left) + (gap - width) / 2, high(right) + gap]
                for target in targets {
                    let delta = target - a
                    guard eligible(delta) else { continue }
                    let moved = moving.offsetBy(dx: point(delta, 0).x, dy: point(delta, 0).y)
                    let group = [left, right, moved].sorted { low($0) < low($1) }
                    let length = low(group[1]) - high(group[0])
                    guard length > 0, abs(low(group[2]) - high(group[1]) - length) < 0.01 else { continue }
                    guard
                        !lane.contains(where: {
                            $0 != left && $0 != right && cross.low($0) < mid && cross.high($0) > mid
                                && low($0) < high(group[2]) && high($0) > low(group[0])
                        })
                    else { continue }
                    if offset != delta { lines.removeAll() }
                    offset = delta
                    distance = abs(delta)
                    for i in 0...1 {
                        lines.append(
                            Guide(
                                start: point(high(group[i]), mid),
                                end: point(low(group[i + 1]), mid), kind: .gap))
                    }
                    if distance == 0 { return (offset, lines) }
                }
            }
            return (offset, lines)
        }
    }

    /// Match only the dimensions controlled by the dragged edge. Reuse Edge.resize
    /// for the final correction so the fixed edge, minimum and screen limits agree.
    public static func resize(
        _ original: CGRect, edge: Edge, by delta: CGPoint,
        in screen: CGRect, near frames: [CGRect]
    ) -> SnapResult {
        let raw = edge.resize(original, by: delta, within: screen)
        let left = [.left, .topLeft, .bottomLeft].contains(edge)
        let bottom = [.bottom, .bottomLeft, .bottomRight].contains(edge)
        let horizontal = edge != .top && edge != .bottom
        let vertical = edge != .left && edge != .right
        var widthPeer: CGRect?
        var heightPeer: CGRect?
        var bestWidth = (tolerance, CGFloat.infinity)
        var bestHeight = bestWidth
        for peer in frames where screen.intersects(peer) {
            let dx = max(0, peer.minX - raw.maxX, raw.minX - peer.maxX)
            let dy = max(0, peer.minY - raw.maxY, raw.minY - peer.maxY)
            let distance = hypot(dx, dy)
            guard distance <= 320 else { continue }
            let dw = peer.width - raw.width
            let dh = peer.height - raw.height
            if horizontal, (abs(dw), distance) < bestWidth,
                edge.resize(raw, by: CGPoint(x: left ? -dw : dw, y: 0), within: screen).width == peer.width
            {
                widthPeer = peer
                bestWidth = (abs(dw), distance)
            }
            if vertical, (abs(dh), distance) < bestHeight,
                edge.resize(raw, by: CGPoint(x: 0, y: bottom ? -dh : dh), within: screen).height
                    == peer.height
            {
                heightPeer = peer
                bestHeight = (abs(dh), distance)
            }
        }
        let dw = (widthPeer?.width ?? raw.width) - raw.width
        let dh = (heightPeer?.height ?? raw.height) - raw.height
        let frame = edge.resize(raw, by: CGPoint(x: left ? -dw : dw, y: bottom ? -dh : dh), within: screen)
        var guides = [Guide]()
        if let widthPeer {
            for r in [frame, widthPeer] {
                let y = r.minY + 10
                guides.append(
                    Guide(start: CGPoint(x: r.minX, y: y), end: CGPoint(x: r.maxX, y: y), kind: .dimension))
            }
        }
        if let heightPeer {
            for r in [frame, heightPeer] {
                let x = r.maxX - 10
                guides.append(
                    Guide(start: CGPoint(x: x, y: r.minY), end: CGPoint(x: x, y: r.maxY), kind: .dimension))
            }
        }
        return SnapResult(frame: frame, guides: guides)
    }

    public static func move(_ expanded: CGRect, collapsed: Bool, in screen: CGRect, near frames: [CGRect])
        -> SnapResult
    {
        let peers = frames.filter { $0.intersects(screen) }
        let fit = Layout.fit(expanded, in: screen)
        guard !peers.isEmpty else { return SnapResult(frame: fit, guides: []) }
        let h = collapsed ? min(Box.headerHeight, fit.height) : fit.height
        var visible = CGRect(x: fit.minX, y: fit.maxY - h, width: fit.width, height: h)
        var limits = screen
        limits.origin.y += fit.height - h
        limits.size.height -= fit.height - h
        let dx = Axis.x.match(visible, peers, limits, limit: tolerance).0
        visible.origin.x += dx
        let dy = Axis.y.match(visible, peers, limits, limit: tolerance).0
        visible.origin.y += dy
        // Re-evaluate after both axes move so endpoints reflect the final geometry.
        let x = Axis.x.match(visible, peers, limits, limit: 0).1
        let y = Axis.y.match(visible, peers, limits, limit: 0).1
        return SnapResult(frame: fit.offsetBy(dx: dx, dy: dy), guides: x + y)
    }
}
