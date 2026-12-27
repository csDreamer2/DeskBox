#if DEBUG
    import AppKit
    import DeskBoxCore

    extension DeskBoxApp {
        /// Isolated smoke panels ignore actual input. Send local events directly to their views.
        func checkCustomization(_ first: BoxController, _ second: BoxController) throws {
            guard isolated, let screen = first.window.screen?.visibleFrame else { throw BoxError("缺少测试屏幕") }
            let view = first.view
            let initial = first.window.frame
            let other = second.window.frame
            let startPreferences = preferences
            defer {
                first.setExpandedFrame(initial)
                first.savePosition()
                second.setExpandedFrame(other)
                setGlassTransparency(startPreferences.glassTransparency)
            }
            func event(_ point: CGPoint, _ type: NSEvent.EventType = .mouseMoved) throws -> NSEvent {
                guard
                    let e = NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [],
                        timestamp: 0, windowNumber: first.window.windowNumber, context: nil,
                        eventNumber: 0, clickCount: 1, pressure: 0)
                else { throw BoxError("鼠标事件创建失败") }
                return e
            }
            guard first.window.acceptsMouseMovedEvents,
                view.trackingAreas.contains(where: {
                    $0.options.contains([.activeAlways, .mouseMoved, .inVisibleRect])
                })
            else { throw BoxError("缺少非激活状态鼠标跟踪") }
            for edge in Edge.allCases {
                let area = edge.area(in: view.bounds)
                view.mouseMoved(with: try event(CGPoint(x: area.midX, y: area.midY)))
                guard view.hoveredEdge == edge, NSCursor.current != NSCursor.arrow else {
                    throw BoxError("缩放光标错误 · \(edge)")
                }
            }
            view.mouseMoved(with: try event(CGPoint(x: 55, y: 30)))
            guard view.hoveredEdge == nil, NSCursor.current == NSCursor.arrow else {
                throw BoxError("光标未复位")
            }

            let settings = SettingsPanel(app: self)
            for value in [0, 100, 42] {
                settings.slider.integerValue = value
                settings.slider.sendAction(settings.slider.action, to: settings.slider.target)
                view.layoutSubtreeIfNeeded()
                guard preferences.glassTransparency == value, view.content.alphaValue == 1,
                    view.grid.urls.count == 1, !view.grid.scroll.isHidden
                else { throw BoxError("透明度干扰前景") }
                if !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
                    guard let glass = view.subviews.first?.subviews.first as? NSGlassEffectView,
                        let finish = glass.contentView, finish.bounds.size == view.bounds.size,
                        let alpha = finish.layer?.backgroundColor?.alpha,
                        abs(alpha - (1 - CGFloat(value) / 100)) < 0.01
                    else { throw BoxError("玻璃背景未实时变化") }
                }
            }
            settings.close()
            guard try storage.loadLayout().preferences.glassTransparency == 42 else {
                throw BoxError("透明度未保存")
            }

            func choose(_ size: IconSize) throws {
                guard let menu = first.menu().item(withTitle: "图标大小")?.submenu,
                    let choice = menu.item(withTitle: size.rawValue)
                else { throw BoxError("缺少图标菜单") }
                menu.performActionForItem(at: menu.index(of: choice))
                view.layoutSubtreeIfNeeded()
                first.window.displayIfNeeded()
                guard let list = view.grid.scroll.documentView as? NSCollectionView,
                    let tile = list.visibleItems().first?.view,
                    let icon = tile.subviews.compactMap({ $0 as? NSImageView }).first,
                    icon.frame.width == size.points, tile.frame.height == size.rowHeight,
                    second.box.iconSize == .medium
                else { throw BoxError("图标尺寸或网格异常 · \(size)") }
            }
            try choose(.small)
            try choose(.large)
            let frame = CGRect(x: screen.minX + 32, y: screen.minY + 36, width: 212, height: 165)
            first.setExpandedFrame(frame)
            first.savePosition()
            createBox()
            guard let third = boxes.last, third !== second else { throw BoxError("第三个盒子创建失败") }
            defer { remove(third) }
            third.window.makeFirstResponder(nil)
            guard third.box.style == .glass, third.window.frame.size == frame.size,
                third.box.iconSize == .large, !third.box.isPinned, !third.box.isCollapsed
            else {
                throw BoxError("未继承最新盒子设置")
            }
            try choose(.medium)
            if screen.width >= 760 {
                second.setExpandedFrame(frame.offsetBy(dx: 240, dy: 0))
                third.setExpandedFrame(frame.offsetBy(dx: 480, dy: 0))
                let down = try event(CGPoint(x: 70, y: frame.height - 20), .leftMouseDown)
                view.mouseDown(with: down)
                view.dragPanel(by: CGPoint(x: 4, y: 5), within: screen)
                guard first.window.frame == frame, view.overlay?.isVisible == true,
                    view.overlay?.ignoresMouseEvents == true
                else { throw BoxError("实际拖动时提示线未显示") }
                view.dragPanel(by: CGPoint(x: 4, y: 5), within: screen, snapping: false)
                guard first.window.frame == frame.offsetBy(dx: 4, dy: 5), view.overlay?.isVisible == false
                else { throw BoxError("未能临时关闭吸附") }
                view.mouseUp(with: try event(CGPoint(x: 70, y: frame.height - 20), .leftMouseUp))
                guard view.overlay == nil else { throw BoxError("提示窗未释放") }
            }
            print("PASS: inactive cursor tracking, glass slider, icon sizes, template and snap overlay")
        }
    }
#endif
