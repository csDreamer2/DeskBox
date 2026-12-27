import CoreGraphics
import Foundation
import Testing

@testable import DeskBoxCore

private let screen = CGRect(x: -1920, y: -80, width: 1920, height: 1080)
private let frame = CGRect(x: -1000, y: 300, width: 360, height: 240)

@Test(arguments: Edge.allCases)
func independentResize(edge: Edge) {
    let result = edge.resize(frame, by: CGPoint(x: 23, y: -36), within: screen)
    let left = [Edge.left, .bottomLeft, .topLeft].contains(edge)
    let right = [Edge.right, .bottomRight, .topRight].contains(edge)
    let bottom = [Edge.bottom, .bottomLeft, .bottomRight].contains(edge)
    let top = [Edge.top, .topLeft, .topRight].contains(edge)
    #expect(result.minX == frame.minX + (left ? 23 : 0))
    #expect(result.minY == frame.minY - (bottom ? 36 : 0))
    #expect(result.maxX == frame.maxX + (right ? 23 : 0))
    #expect(result.maxY == frame.maxY - (top ? 36 : 0))
    for x in [-4000.0, 4000.0] {
        for y in [-4000.0, 4000.0] {
            let limited = edge.resize(frame, by: CGPoint(x: x, y: y), within: screen)
            #expect(limited.width >= 160 && limited.height >= 120)
            #expect(screen.contains(limited))
        }
    }
}

@Test func gridAndScreenLimits() {
    #expect(Layout.columns(width: 160) == 1)
    #expect(Layout.columns(width: 351) == 3)
    #expect(Layout.columns(width: 352) == 4)
    #expect(Layout.columns(width: 360) == 4)
    let tiny = CGRect(x: 0, y: 0, width: 130, height: 100)
    #expect(Layout.fit(frame, in: tiny) == tiny)
}

private func withStorage(_ body: (Storage, URL) throws -> Void) throws {
    let temp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(
        path: UUID().uuidString)
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: temp) }
    try body(Storage(root: temp.appending(path: "Boxes"), config: temp.appending(path: "layout.json")), temp)
}

@Test func layoutRoundTripAndRename() throws {
    try withStorage { storage, _ in
        var first = try storage.create()
        let second = try storage.create()
        #expect(first.name != second.name)
        for name in ["", "  ", "..", ".hidden", "a/b", "a:b", second.name] {
            #expect(throws: (any Error).self) { try storage.rename(first, to: name) }
        }
        first = try storage.rename(first, to: "开发工具")
        first.style = .blur
        first.record(frame: frame, in: screen, display: "external")
        first.order = ["B", "A"]
        try storage.save([first, second])
        let stored = try #require(storage.load().first)
        #expect(stored.id == first.id)
        #expect(stored.style == .blur)
        #expect(stored.frame(in: screen) == frame)
        #expect(stored.order == ["B", "A"])
        #expect(try storage.resolve(stored).lastPathComponent == "开发工具")
        try storage.save([])
        #expect(try storage.resolve(first).lastPathComponent == "开发工具")
    }
}

@Test func importAndConflicts() throws {
    try withStorage { storage, temp in
        let box = try storage.create()
        let source = temp.appending(path: "sample.txt")
        try Data([1]).write(to: source)
        let moved = try storage.importItem(source, into: box)
        #expect(!FileManager.default.fileExists(atPath: source.path))
        try Data([2]).write(to: source)
        #expect(throws: (any Error).self) { try storage.importItem(source, into: box) }
        #expect(try Data(contentsOf: source) == Data([2]))
        #expect(try Data(contentsOf: moved) == Data([1]))
        let copy = try storage.importItem(source, into: box, keepBoth: true)
        #expect(copy.lastPathComponent == "sample 2.txt")
        #expect(try Data(contentsOf: copy) == Data([2]))
        try FileManager.default.createSymbolicLink(at: source, withDestinationURL: moved)
        #expect(throws: (any Error).self) { try storage.importItem(source, into: box, keepBoth: true) }
        #expect(throws: (any Error).self) { try storage.importItem(temp, into: box) }
    }
}

@Test func appAlias() throws {
    try withStorage { storage, _ in
        let box = try storage.create()
        let source = URL(fileURLWithPath: "/System/Applications/Calculator.app")
        let alias = try storage.importItem(source, into: box)
        #expect(try alias.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile == true)
        let resolved = try URL(resolvingAliasFileAt: alias, options: .withoutUI)
        #expect(resolved.path == source.path)
        #expect(FileManager.default.fileExists(atPath: source.path))
    }
}

@Test func unsafeRootAndInvalidConfiguration() throws {
    try withStorage { storage, temp in
        try FileManager.default.createSymbolicLink(at: storage.root, withDestinationURL: temp)
        #expect(throws: (any Error).self) { try storage.create() }
        let damaged = Data("incomplete".utf8)
        try damaged.write(to: storage.config)
        #expect(throws: (any Error).self) { try storage.load() }
        #expect(try Data(contentsOf: storage.config) == damaged)
    }
}

@Test func restoreLegacyCascadeOnly() {
    let desktop = CGRect(x: 0, y: 0, width: 1800, height: 1130)
    let first = CGRect(x: 720, y: 445, width: 360, height: 240)
    let second = first.offsetBy(dx: 24, dy: -24)
    let fixed = Layout.restored(second, in: desktop, originalFrames: [first], occupied: [first])
    #expect(!fixed.intersects(first))
    #expect(fixed.size == second.size)
    #expect(desktop.contains(fixed))
    let manual = first.offsetBy(dx: 80, dy: -20)
    #expect(Layout.restored(manual, in: desktop, originalFrames: [first], occupied: [first]) == manual)
    let third = second.offsetBy(dx: 24, dy: -24)
    let placed = Layout.restored(
        third, in: desktop, originalFrames: [first, second], occupied: [first, fixed])
    #expect(!placed.intersects(first) && !placed.intersects(fixed))
}

@Test func placeNewPanelsOnExternalDisplay() {
    var placements = [CGRect]()
    for _ in 0..<6 {
        let next = Layout.place(frame, in: screen, avoiding: placements)
        #expect(screen.contains(next))
        #expect(!placements.contains { $0.intersects(next) })
        placements.append(next)
    }
    let small = CGRect(x: 0, y: 0, width: 240, height: 160)
    #expect(Layout.place(frame, in: small, avoiding: [small]) == small)
}

@Test func renamedFileKeepsPlaceEvenWhenOldNameIsReused() throws {
    try withStorage { storage, _ in
        var box = try storage.create()
        let dir = try storage.resolve(box)
        let a = dir.appending(path: "A.txt")
        let b = dir.appending(path: "B.txt")
        try Data([1]).write(to: a)
        try Data([2]).write(to: b)
        box.rememberOrder([b, a])
        try storage.save([box])
        let renamed = dir.appending(path: "Z.txt")
        try FileManager.default.moveItem(at: b, to: renamed)
        try Data([3]).write(to: b)
        let loaded = try #require(storage.load().first)
        let current = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        let names = loaded.sortedItems(current).map(\.lastPathComponent)
        #expect(names == ["Z.txt", "A.txt", "B.txt"])
    }
}

@Test func legacyOrderFallback() throws {
    try withStorage { storage, _ in
        var box = try storage.create()
        box.order = ["C", "B", "missing"]
        try storage.save([box])
        let legacy = try #require(storage.load().first)
        let dir = try storage.resolve(legacy)
        let items = ["A10", "B", "C", "A2"].map { dir.appending(path: $0) }
        #expect(legacy.sortedItems(items).map(\.lastPathComponent) == ["C", "B", "A2", "A10"])
    }
}

@Test func insertionBoundaryAccountsForRemovedItem() {
    #expect(Layout.destination(from: 0, before: 4, count: 4) == 3)
    #expect(Layout.destination(from: 3, before: 0, count: 4) == 0)
    #expect(Layout.destination(from: 1, before: 2, count: 4) == 1)
    #expect(Layout.destination(from: 1, before: 1, count: 4) == 1)
    #expect(Layout.destination(from: 1, before: 3, count: 4) == 2)
    #expect(Layout.destination(from: 2, before: 1, count: 4) == 1)
    #expect(Layout.destination(from: 1, before: 5, count: 4) == nil)
    #expect(Layout.destination(from: 1, before: 0, count: 0) == nil)
}

@Test func compactHeaderRestoresTheExpandedFrame() throws {
    try withStorage { storage, _ in
        var box = try storage.create()
        box.record(frame: frame, in: screen, display: "external")
        try storage.save([box])
        let legacy = try #require(storage.load().first)
        #expect(!legacy.isPinned && !legacy.isCollapsed && legacy.centersTitle)
        box.isCollapsed = true
        box.isPinned = true
        box.centersTitle = false
        let other = try storage.create()
        try storage.save([other, box])
        let loaded = try storage.load()
        #expect(loaded[0].centersTitle && !loaded[0].isPinned && !loaded[0].isCollapsed)
        var restored = loaded[1]
        #expect(restored.isPinned && restored.isCollapsed && !restored.centersTitle)
        let bar = restored.visibleFrame(for: restored.frame(in: screen))
        #expect(bar.height == 40 && bar.maxY == frame.maxY && bar.minX == frame.minX)
        #expect(bar.width == frame.width)
        let moved = bar.offsetBy(dx: 47, dy: -83)
        restored.isPinned = false
        restored.record(
            frame: restored.expandedFrame(for: moved, in: screen), in: screen, display: "external")
        restored.isCollapsed = false
        #expect(restored.frame(in: screen) == frame.offsetBy(dx: 47, dy: -83))
    }
}

@Test func pinnedResizeKeepsTopLeftCorner() {
    let allowed = Edge.allCases.filter { $0.enabled(whenPinned: true, collapsed: false) }
    #expect(allowed == [.right, .bottom, .bottomRight])
    for edge in allowed {
        let result = edge.resize(frame, by: CGPoint(x: 100, y: -32), within: screen)
        #expect(result.minX == frame.minX && result.maxY == frame.maxY)
    }
    for edge in Edge.allCases {
        #expect(!edge.enabled(whenPinned: true, collapsed: true))
        #expect(!edge.enabled(whenPinned: false, collapsed: true))
        #expect(edge.enabled(whenPinned: false, collapsed: false))
    }
}
