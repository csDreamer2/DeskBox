#if DEBUG
    import AppKit
    import DeskBoxCore

    /// Exercise AppKit destination methods without sending input or touching the general pasteboard.
    @MainActor
    final class DragCheck: NSObject, NSDraggingInfo {
        var draggingDestinationWindow: NSWindow?
        var draggingSourceOperationMask: NSDragOperation = .move
        var draggingLocation: NSPoint = .zero
        var draggedImageLocation: NSPoint = .zero
        nonisolated var draggedImage: NSImage? { nil }
        let draggingPasteboard = NSPasteboard.withUniqueName()
        var draggingSource: Any?
        var draggingSequenceNumber = 1
        var draggingFormation = NSDraggingFormation.none
        var animatesToDestination = false
        var numberOfValidItemsForDrop = 1
        var springLoadingHighlight = NSSpringLoadingHighlight.none
        func slideDraggedImage(to screenPoint: NSPoint) {}
        func resetSpringLoading() {}
        func enumerateDraggingItems(
            options: NSDraggingItemEnumerationOptions, for view: NSView?,
            classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
            using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
        ) {}

        private static func checkPanelDrag(_ controller: BoxController) throws {
            let panel = controller.window
            let view = controller.view
            guard let screen = panel.screen?.visibleFrame else { throw BoxError("找不到盒子所在屏幕") }
            let original = panel.frame
            let delta = CGPoint(x: original.midX < screen.midX ? 16 : -16, y: -8)
            func drag(_ location: CGPoint) throws {
                guard
                    let event = NSEvent.mouseEvent(
                        with: .leftMouseDown, location: location,
                        modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
                        context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                else { throw BoxError("无法构造窗口测试事件") }
                view.mouseDown(with: event)
                view.dragPanel(by: delta, within: screen)
                view.mouseUp(with: event)
            }
            func pin() throws {
                let menu = controller.menu()
                guard let item = menu.item(withTitle: "固定位置") else { throw BoxError("缺少固定菜单") }
                menu.performActionForItem(at: menu.index(of: item))
            }
            try pin()
            try drag(CGPoint(x: 60, y: original.height - 20))
            try drag(CGPoint(x: 2, y: 60))
            try drag(CGPoint(x: 60, y: original.height - 2))
            guard panel.frame == original else { throw BoxError("固定状态仍能拖动") }
            try drag(CGPoint(x: original.width - 2, y: 2))
            guard panel.frame == Edge.bottomRight.resize(original, by: delta, within: screen)
            else { throw BoxError("固定后右下角不能调整尺寸") }
            controller.toggleCollapse()
            let bar = panel.frame
            try drag(CGPoint(x: 60, y: 20))
            guard panel.frame == bar else { throw BoxError("收起时固定失效") }
            try pin()
            let expected = Layout.fit(controller.expandedFrame.offsetBy(dx: delta.x, dy: delta.y), in: screen)
            try drag(CGPoint(x: 60, y: 20))
            controller.toggleCollapse()
            guard panel.frame == expected, controller.box.frame(in: screen) == expected
            else { throw BoxError("移动收起的标题栏后未恢复尺寸和位置") }
            controller.setExpandedFrame(original)
            controller.savePosition()
            view.layoutSubtreeIfNeeded()
            print("PASS: pinned drag, anchored resize and moving collapsed header")
        }

        static func run(_ controller: BoxController) throws {
            try checkPanelDrag(controller)
            let drag = DragCheck()
            defer { drag.draggingPasteboard.releaseGlobally() }
            let grid = controller.view.grid
            guard let collection = grid.scroll.documentView as? NSCollectionView,
                let first = grid.urls.first
            else { throw BoxError("缺少拖放测试项目") }
            drag.draggingDestinationWindow = controller.window
            collection.scroll(.zero)
            controller.view.layoutSubtreeIfNeeded()
            drag.draggingPasteboard.writeObjects([first as NSURL])
            drag.draggingSourceOperationMask = .copy
            guard collection.draggingEntered(drag).isEmpty else { throw BoxError("错误接受了只允许复制的普通文件") }
            drag.draggingSourceOperationMask = .move
            controller.toggleCollapse()
            guard controller.view.draggingEntered(drag).isEmpty, !controller.view.performDragOperation(drag)
            else { throw BoxError("收起状态错误接收了文件") }
            controller.toggleCollapse()
            guard collection.draggingEntered(drag) == .move, grid.scroll.alphaValue < 1 else {
                throw BoxError("未显示拖入反馈")
            }
            collection.draggingExited(drag)
            guard grid.scroll.alphaValue == 1, !controller.busy else { throw BoxError("取消后未恢复显示") }
            drag.draggingPasteboard.clearContents()
            drag.draggingPasteboard.writeObjects([
                URL(fileURLWithPath: "/System/Applications/Calculator.app") as NSURL
            ])
            drag.draggingSourceOperationMask = [.copy, .link]
            guard collection.draggingEntered(drag) == .link else { throw BoxError("应用未声明替身操作") }
            collection.draggingExited(drag)
            drag.draggingPasteboard.clearContents()
            drag.draggingPasteboard.writeObjects([first as NSURL])
            drag.draggingSourceOperationMask = .move
            drag.draggingSource = collection
            guard let third = collection.item(at: IndexPath(item: 2, section: 0)) else {
                throw BoxError("缺少测试图标")
            }
            drag.draggingLocation = collection.convert(
                CGPoint(x: third.view.frame.maxX - 2, y: third.view.frame.midY), to: nil)
            guard collection.draggingEntered(drag) == .move,
                collection.draggingUpdated(drag) == .move,
                collection.visibleRect.minY == 0,
                collection.performDragOperation(drag),
                grid.urls[2] == first,
                controller.box.order[2] == first.lastPathComponent,
                collection.selectionIndexPaths.contains(IndexPath(item: 2, section: 0)),
                FileManager.default.fileExists(atPath: first.path)
            else { throw BoxError("盒内拖动的落点或选择错误") }
            // Exercise the opaque accessibility fallback locally without changing system preferences.
            let panel = controller.window
            let previous = panel.appearance
            defer {
                panel.appearance = previous
                controller.view.apply(controller.box.style)
            }
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                panel.appearance = NSAppearance(named: appearance)
                for style in Material.allCases {
                    controller.view.apply(style, reduce: true)
                    controller.view.layoutSubtreeIfNeeded()
                    guard controller.view.subviews.first?.layer?.backgroundColor?.alpha == 1,
                        controller.view.content.window === panel, grid.urls.count == 100,
                        !controller.view.title.isHiddenOrHasHiddenAncestor
                    else {
                        throw BoxError("降低透明度时内容不可见")
                    }
                }
            }
            print("PASS: light and dark opaque accessibility fallback")
            print("PASS: private pasteboard, operation mask, cancel, insertion and selection")
        }
    }
#endif
