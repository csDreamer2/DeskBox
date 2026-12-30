import CoreGraphics
import Foundation
import Testing

@testable import DeskBoxCore

private let desktop = CGRect(x: -1500, y: -500, width: 3200, height: 1800)
private func tile(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat = 200, _ h: CGFloat = 140) -> CGRect {
    CGRect(x: x, y: y, width: w, height: h)
}

@Test func edgesSnapIndependently() {
    let moving = tile(-704, 116)
    let result = Snapping.move(
        moving, collapsed: false, in: desktop,
        near: [
            tile(-700, 640, 280, 160), tile(30, 71, 190, 181),
        ])
    #expect(result.frame == tile(-700, 112))
    #expect(result.guides.count == 2)
    #expect(result.guides.allSatisfy { !$0.isGap })
    #expect(result.guides.contains { $0.start.x == -700 && $0.end.x == -700 })
    #expect(result.guides.contains { $0.start.y == 252 && $0.end.y == 252 })
    let near = Snapping.move(
        tile(4, 4), collapsed: false, in: desktop,
        near: [
            tile(0, 400), tile(6, 700), tile(700, 0),
        ])
    #expect(near.frame == tile(6, 0))
}

@Test func outsideSnapRangeAndScreenLimits() {
    let raw = tile(307, 407)
    let noSnap = Snapping.move(raw, collapsed: false, in: desktop, near: [tile(300, 400)])
    #expect(noSnap.frame == raw && noSnap.guides.isEmpty)
    let screen = tile(0, 0, 800, 600)
    let clamped = Snapping.move(
        tile(-100, 480), collapsed: false, in: screen,
        near: [
            tile(-4, 20), tile(300, 463), tile(0, 610),
        ])
    #expect(clamped.frame == tile(0, 460))
    #expect(clamped.guides.isEmpty)
}

@Test(arguments: [0, 1, 2])
func equalGapsAtEitherEndOrMiddle(index: Int) {
    var row = [tile(0, 20), tile(222, 30, 187, 145), tile(431, 10)]
    let expected = row.remove(at: index)
    let result = Snapping.move(
        expected.offsetBy(dx: 5, dy: 0), collapsed: false, in: desktop, near: row.reversed())
    #expect(result.frame == expected)
    let gaps = result.guides.filter(\.isGap)
    #expect(gaps.count == 2)
    #expect(gaps.allSatisfy { $0.end.x - $0.start.x == 22 && $0.start.y == $0.end.y })
    var column = [tile(-20, -300), tile(-35, -143, 200, 181), tile(-45, 55)]
    let target = column.remove(at: index)
    let vertical = Snapping.move(target.offsetBy(dx: 0, dy: -4), collapsed: false, in: desktop, near: column)
    #expect(vertical.frame == target)
    let between = vertical.guides.filter(\.isGap)
    #expect(between.count == 2)
    #expect(between.allSatisfy { $0.end.y - $0.start.y == 17 && $0.start.x == $0.end.x })
}

@Test func gapGuidesCanCoexistWithEdgeGuides() {
    let result = Snapping.move(
        tile(223, -4), collapsed: false, in: desktop, near: [tile(0, 0), tile(440, 0)])
    #expect(result.frame == tile(220, 0))
    #expect(result.guides.filter(\.isGap).count == 2)
    #expect(result.guides.contains { !$0.isGap })
    let unrelated = Snapping.move(
        tile(223, 400), collapsed: false, in: desktop, near: [tile(0, 0), tile(440, 0)])
    #expect(unrelated.guides.isEmpty)
    let blocked = Snapping.move(
        tile(602, 0), collapsed: false, in: desktop, near: [tile(0, 0), tile(300, 0), tile(510, 0, 60, 140)])
    #expect(blocked.guides.filter(\.isGap).isEmpty)
}

@Test func collapsedHeaderSnapsUsingVisibleEdges() {
    let result = Snapping.move(tile(-50, 60), collapsed: true, in: desktop, near: [tile(250, 164)])
    #expect(result.frame == tile(-50, 64))
    #expect(result.guides.contains { $0.start.y == 164 && $0.end.y == 164 })
    let screen = tile(0, 0, 900, 600)
    let lower = Snapping.move(tile(50, 0), collapsed: true, in: screen, near: [tile(260, 97)])
    #expect(screen.contains(lower.frame))
}

@Test func templateRoundTripAndLegacyDefaults() throws {
    let temp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(
        path: UUID().uuidString)
    let storage = Storage(root: temp.appending(path: "Boxes"), config: temp.appending(path: "layout.json"))
    defer { try? FileManager.default.removeItem(at: temp) }
    var prefs = try storage.loadLayout().preferences
    var first = try storage.create()
    #expect(first.iconSize == .medium && first.style == .clear)
    prefs.prepare(&first, in: desktop, avoiding: [], display: "one")
    #expect(first.relativeFrame.size == CGSize(width: 360, height: 240))
    first.record(frame: tile(100, 200, 478, 333), in: desktop, display: "one")
    first.style = .glass
    first.iconSize = .large
    first.isCollapsed = true
    first.isPinned = true
    try storage.save([first])
    prefs = try storage.loadLayout().preferences
    #expect(prefs.style == .glass && prefs.size == first.relativeFrame.size)
    prefs.glassTransparency = 41
    try storage.save([first], preferences: prefs)
    let restored = try storage.loadLayout()
    #expect(restored.preferences.glassTransparency == 41)
    #expect(restored.boxes.first?.iconSize == .large)
    var next = try storage.create()
    restored.preferences.prepare(&next, in: desktop, avoiding: [first.frame(in: desktop)], display: "two")
    #expect(next.style == .glass && next.iconSize == .large)
    #expect(!next.isPinned && !next.isCollapsed)
    #expect(next.relativeFrame.size == first.relativeFrame.size)
    #expect(next.id != first.id && !next.frame(in: desktop).intersects(first.frame(in: desktop)))
    #expect(Layout.columns(width: 360, icons: .small) == 5)
    #expect(Layout.columns(width: 360, icons: .medium) == 4)
    #expect(Layout.columns(width: 360, icons: .large) == 3)
}

@Test func closerGapWinsWhenFourBoxesCompete() {
    let result = Snapping.move(
        tile(442, 100), collapsed: false, in: desktop,
        near: [tile(0, 100), tile(220, 100), tile(666, 100)])
    #expect(result.frame.minX == 443)
    #expect(result.guides.filter(\.isGap).count == 2)
}

@Test func alignOnBothAxesWithFiveBoxes() {
    let result = Snapping.move(
        tile(-3, 4), collapsed: false, in: desktop,
        near: [tile(-222, 0), tile(222, 0), tile(0, 172), tile(0, -172)])
    #expect(result.frame == tile(0, 0))
    #expect(result.guides.filter(\.isGap).count == 4)
}

@Test(arguments: Edge.allCases)
func resizeMatchesOnlyDraggedAxes(edge: Edge) {
    let original = tile(-400, -200)
    let left = [.left, .topLeft, .bottomLeft].contains(edge)
    let bottom = [.bottom, .bottomLeft, .bottomRight].contains(edge)
    let width = edge != .top && edge != .bottom
    let height = edge != .left && edge != .right
    let result = Snapping.resize(
        original, edge: edge, by: CGPoint(x: left ? -28 : 28, y: bottom ? -24 : 24), in: desktop,
        near: [tile(-125, -200, 232, 168)])
    #expect(result.frame.width == (width ? 232 : 200))
    #expect(result.frame.height == (height ? 168 : 140))
    #expect(left ? result.frame.maxX == original.maxX : result.frame.minX == original.minX)
    #expect(bottom ? result.frame.maxY == original.maxY : result.frame.minY == original.minY)
    #expect(result.guides.count == (width && height ? 4 : 2))
    #expect(result.guides.allSatisfy { $0.kind == .dimension })
}

@Test func resizeMatchesIndependentNeighborsAndBreaksTiesByDistance() {
    let result = Snapping.resize(
        tile(0, 0), edge: .topRight, by: CGPoint(x: 26, y: 22), in: desktop,
        near: [tile(500, 0, 224, 180), tile(270, 0, 228, 190), tile(0, 200, 240, 168)])
    #expect(result.frame == tile(0, 0, 228, 168))
    #expect(result.guides.count == 4)
    #expect(result.guides.filter { $0.end.x - $0.start.x == 228 }.count == 2)
    #expect(result.guides.filter { $0.end.y - $0.start.y == 168 }.count == 2)
}

@Test func resizeSkipsDistantOrImpossibleTargets() {
    let bounds = tile(0, 0, 900, 600)
    let result = Snapping.resize(
        tile(690, 0), edge: .topRight, by: CGPoint(x: 8, y: -20), in: bounds,
        near: [
            tile(0, 0, 208, 120), tile(450, 0, 211, 118), tile(410, 0, 201, 127), tile(430, 0, 219, 40),
            tile(910, 0, 208, 120),
        ])
    #expect(result.frame == tile(690, 0, 208, 120))
    #expect(result.guides.isEmpty)
}

@Test func shortcutIsOptInForExistingLayouts() throws {
    var preferences = Preferences()
    #expect(preferences.createShortcut == nil)
    #expect(preferences.glassTransparency == 100)
    preferences.glassTransparency = 65
    let old = try JSONEncoder().encode(preferences)
    #expect(!String(decoding: old, as: UTF8.self).contains("createShortcut"))
    var restored = try JSONDecoder().decode(Preferences.self, from: old)
    #expect(restored.createShortcut == nil && restored.glassTransparency == 65)
    let shortcut = CreateShortcut(code: 45, modifiers: 0xC0000, key: "N")
    restored.createShortcut = shortcut
    let updated = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(restored))
    #expect(updated.createShortcut == shortcut)
}

@Test(arguments: Edge.allCases)
func resizingSmallBoxAlignsWithLargerBoxesWithoutMatchingSize(edge: Edge) {
    let small = tile(0, 0)
    let left = [.left, .topLeft, .bottomLeft].contains(edge)
    let bottom = [.bottom, .bottomLeft, .bottomRight].contains(edge)
    let horizontal = edge != .top && edge != .bottom
    let vertical = edge != .left && edge != .right
    let above = tile(left ? -36 : -194, 240, 430, 260)
    let beside = tile(330, bottom ? -32 : -188, 410, 360)
    let result = Snapping.resize(
        small, edge: edge, by: CGPoint(x: left ? -30 : 30, y: bottom ? -27 : 27),
        in: desktop, near: [above, beside])
    let expected = edge.resize(small, by: CGPoint(x: left ? -36 : 36, y: bottom ? -32 : 32), within: desktop)
    #expect(result.frame == expected)
    #expect(result.guides.count == (horizontal && vertical ? 2 : 1))
    #expect(result.guides.allSatisfy { $0.kind == .edge })
    if horizontal {
        let x = left ? above.minX : above.maxX
        #expect(
            result.guides.contains {
                $0.start == CGPoint(x: x, y: expected.minY) && $0.end == CGPoint(x: x, y: above.maxY)
            })
    }
    if vertical {
        let y = bottom ? beside.minY : beside.maxY
        #expect(
            result.guides.contains {
                $0.start == CGPoint(x: expected.minX, y: y) && $0.end == CGPoint(x: beside.maxX, y: y)
            })
    }
}

@Test func alignFacingEdgesAndCombineWithHeightMatch() {
    let result = Snapping.resize(
        tile(0, 0), edge: .topRight, by: CGPoint(x: 32, y: 31), in: desktop,
        near: [tile(235, -100, 480, 480), tile(15, 250, 236, 175)])
    #expect(result.frame == tile(0, 0, 235, 175))
    #expect(result.guides.filter { $0.kind == .dimension }.count == 2)
    #expect(result.guides.contains { $0.kind == .edge && $0.start.x == 235 && $0.end.x == 235 })
}

@Test func resizeRespectsMinimumSizeScreenAndTolerance() {
    let original = tile(0, 0)
    for x: CGFloat in [157, 167] {
        let result = Snapping.resize(
            original, edge: .right, by: CGPoint(x: -40, y: 0), in: desktop,
            near: [tile(x, 222, 420, 320)])
        #expect(result.frame.width == 160 && result.guides.isEmpty)
    }
    let bounds = tile(0, 0, 800, 600)
    let pinned = Snapping.resize(
        tile(580, 220), edge: .right, by: CGPoint(x: 18, y: 0), in: bounds,
        near: [tile(402, 400, 400, 140)])
    #expect(pinned.frame == tile(580, 220, 218, 140) && pinned.guides.isEmpty)
}

@Test func moveUnequalBoxesByOneSide() {
    let large = tile(-300, 50, 600, 400)
    for expected in [tile(-300, -120), tile(100, -120), tile(350, 50), tile(350, 310)] {
        let raw =
            expected.minX < large.maxX
            ? expected.offsetBy(dx: 5, dy: 0) : expected.offsetBy(dx: 0, dy: 5)
        let result = Snapping.move(raw, collapsed: false, in: desktop, near: [large])
        #expect(result.frame == expected)
        #expect(result.guides.count == 1 && result.guides.first?.kind == .edge)
    }
}

@Test func menuBarPreferenceDefaultsToVisibleAndPersistsWhenHidden() throws {
    let data = try JSONEncoder().encode(Preferences())
    #expect(!String(decoding: data, as: UTF8.self).contains("menuBarIconHidden"))
    var prefs = try JSONDecoder().decode(Preferences.self, from: data)
    #expect(prefs.showsMenuBarIcon)
    prefs.menuBarIconHidden = true
    let restored = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs))
    #expect(!restored.showsMenuBarIcon)
}
