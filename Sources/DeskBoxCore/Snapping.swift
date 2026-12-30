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

        /// Compare both edge coordinates as well as the length. Only the
        /// dragged side can move, so reject corrections clipped by Edge.resize.
        func resizeTarget(
            _ raw: CGRect, edge: Edge, fromLow: Bool, screen: CGRect,
            peers: [(frame: CGRect, distance: CGFloat)]
        ) -> ResizeTarget? {
            let position = fromLow ? low(raw) : high(raw)
            var best: ResizeTarget?
            var score = (tolerance, CGFloat.infinity, 1)
            for (peer, distance) in peers {
                func consider(_ delta: CGFloat, dimension: Bool) {
                    let rank = (abs(delta), distance, dimension ? 0 : 1)
                    guard rank < score else { return }
                    let adjusted = edge.resize(raw, by: point(delta, 0), within: screen)
                    let actual = fromLow ? low(adjusted) : high(adjusted)
                    guard abs(actual - (position + delta)) < 0.001 else { return }
                    score = rank
                    best = ResizeTarget(delta: delta, peer: peer, dimension: dimension)
                }
                consider(low(peer) - position, dimension: false)
                consider(high(peer) - position, dimension: false)
                let difference = (high(peer) - low(peer)) - (high(raw) - low(raw))
                consider(fromLow ? -difference : difference, dimension: true)
            }
            return best
        }

        func resizeGuides(_ target: ResizeTarget?, frame: CGRect, fromLow: Bool) -> [Guide] {
            guard let target else { return [] }
            if target.dimension {
                return [frame, target.peer].map { rect in
                    let across = self == .x ? cross.low(rect) + 10 : cross.high(rect) - 10
                    return Guide(
                        start: point(low(rect), across), end: point(high(rect), across), kind: .dimension)
                }
            }
            let position = fromLow ? low(frame) : high(frame)
            let start = min(cross.low(frame), cross.low(target.peer))
            let end = max(cross.high(frame), cross.high(target.peer))
            return [Guide(start: point(position, start), end: point(position, end), kind: .edge)]
        }
    }

    private struct ResizeTarget {
        let delta: CGFloat
        let peer: CGRect
        let dimension: Bool
    }

    public static func resize(
        _ original: CGRect, edge: Edge, by delta: CGPoint,
        in screen: CGRect, near frames: [CGRect]
    ) -> SnapResult {
        let raw = edge.resize(original, by: delta, within: screen)
        let peers = frames.compactMap { peer -> (frame: CGRect, distance: CGFloat)? in
            guard screen.intersects(peer) else { return nil }
            let dx = max(0, peer.minX - raw.maxX, raw.minX - peer.maxX)
            let dy = max(0, peer.minY - raw.maxY, raw.minY - peer.maxY)
            let distance = hypot(dx, dy)
            return distance <= 320 ? (peer, distance) : nil
        }
        guard !peers.isEmpty else { return SnapResult(frame: raw, guides: []) }
        let left = [.left, .topLeft, .bottomLeft].contains(edge)
        let bottom = [.bottom, .bottomLeft, .bottomRight].contains(edge)
        let x =
            edge == .top || edge == .bottom
            ? nil : Axis.x.resizeTarget(raw, edge: edge, fromLow: left, screen: screen, peers: peers)
        let y =
            edge == .left || edge == .right
            ? nil : Axis.y.resizeTarget(raw, edge: edge, fromLow: bottom, screen: screen, peers: peers)
        let frame = edge.resize(raw, by: CGPoint(x: x?.delta ?? 0, y: y?.delta ?? 0), within: screen)
        let guides =
            Axis.x.resizeGuides(x, frame: frame, fromLow: left)
            + Axis.y.resizeGuides(y, frame: frame, fromLow: bottom)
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
