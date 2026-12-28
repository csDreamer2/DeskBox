#if DEBUG
    import AppKit
    import DeskBoxCore

    extension DeskBoxApp {
        func verifyDesktopBackdrop(_ controller: BoxController) async throws {
            guard isolated, !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency else { return }
            let view = controller.view
            let window = controller.window
            let original = window.frame
            let style = controller.box.style
            view.apply(.glass)
            defer {
                window.setFrame(original, display: true)
                view.apply(style)
            }
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            guard let surface = view.subviews.first as? GlassSurface,
                let backdrop = surface.desktop, let layer = backdrop.layer,
                surface.subviews.first === backdrop, surface.subviews.last === surface.glass,
                surface.shade.layer?.backgroundColor?.alpha == 0, layer.backgroundColor?.alpha == 1
            else { throw BoxError("满透明度缺少稳定底层") }
            await backdrop.waitForPicture()
            let picture = layer.contents as AnyObject?
            let crop = layer.contentsRect
            for _ in 0..<5 {
                NSWorkspace.shared.notificationCenter.post(
                    name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
                guard layer.contents as AnyObject? === picture, layer.backgroundColor?.alpha == 1,
                    layer.contentsRect == crop, surface.glass.contentView === view.content,
                    view.grid.urls.count == 100, !view.grid.scroll.isHidden
                else { throw BoxError("切换空间时丢失玻璃背景或前景") }
            }
            await backdrop.waitForPicture()
            guard layer.contents as AnyObject? === picture, layer.backgroundColor?.alpha == 1 else {
                throw BoxError("桌面切换完成后背景不稳定")
            }
            if picture != nil {
                window.setFrame(original.offsetBy(dx: 10, dy: 0), display: true)
                guard layer.contentsRect.minX > crop.minX, layer.contentsRect.width == crop.width else {
                    throw BoxError("移动时壁纸定位异常")
                }
                var smaller = window.frame
                smaller.size.width -= 16
                window.setFrame(smaller, display: true)
                guard layer.contentsRect.width < crop.width, layer.contentsRect.height == crop.height else {
                    throw BoxError("缩放后壁纸定位异常")
                }
                print("PASS: desktop image retained during Space notifications and aligned after moving")
            } else {
                print("PASS: neutral undercoat retained for unavailable wallpaper")
            }
        }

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
            func key(_ flags: NSEvent.ModifierFlags, code: UInt16 = 45) throws -> NSEvent {
                let text = code == 53 ? "\u{1B}" : "n"
                guard
                    let event = NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                        windowNumber: settings.windowNumber, context: nil, characters: text,
                        charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)
                else { throw BoxError("键盘事件创建失败") }
                return event
            }
            settings.recordButton.performClick(nil)
            settings.sendEvent(try key(.command))
            guard preferences.createShortcut == nil, settings.recording else { throw BoxError("⌘N 未保留") }
            guard try settings.performKeyEquivalent(with: key([.control, .option])),
                !settings.recording, preferences.createShortcut?.display == "⌃⌥N",
                try storage.loadLayout().preferences.createShortcut == preferences.createShortcut
            else { throw BoxError("快捷键未保存") }
            settings.recordButton.performClick(nil)
            settings.sendEvent(try key([], code: 53))
            guard !settings.recording, preferences.createShortcut?.display == "⌃⌥N" else {
                throw BoxError("取消录制失败")
            }
            settings.clearButton.performClick(nil)
            guard try storage.loadLayout().preferences.createShortcut == nil else {
                throw BoxError("清除快捷键失败")
            }
            print("PASS: shortcut recording, Finder reservation, persistence, cancel and clear")
            for value in [0, 100, 42] {
                settings.slider.integerValue = value
                settings.slider.sendAction(settings.slider.action, to: settings.slider.target)
                view.layoutSubtreeIfNeeded()
                guard preferences.glassTransparency == value, view.content.alphaValue == 1,
                    view.grid.urls.count == 1, !view.grid.scroll.isHidden
                else { throw BoxError("透明度干扰前景") }
                if !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
                    let strength = 1 - CGFloat(value) / 100
                    guard let surface = view.subviews.first as? GlassSurface,
                        surface.glass.contentView === view.content, surface.glass.style == .regular,
                        view.content.bounds.size == view.bounds.size,
                        let alpha = surface.shade.layer?.backgroundColor?.alpha,
                        abs(alpha - strength * strength) < 0.01
                    else { throw BoxError("玻璃背景未实时变化") }
                }
            }
            if let surface = view.subviews.first as? GlassSurface {
                settings.stabilize.performClick(nil)
                guard surface.desktop == nil, try !storage.loadLayout().preferences.stabilizesGlass
                else { throw BoxError("无法恢复实时玻璃") }
                settings.stabilize.performClick(nil)
                guard surface.desktop != nil, try storage.loadLayout().preferences.stabilizesGlass,
                    surface.glass.contentView === view.content, preferences.glassTransparency == 42
                else { throw BoxError("恢复稳定模式时丢失前景或透明度") }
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
                guard view.overlay?.collectionBehavior.contains([.canJoinAllSpaces, .transient]) == true
                else {
                    throw BoxError("参考线应随调度中心隐藏")
                }
                view.dragPanel(by: CGPoint(x: 4, y: 5), within: screen, snapping: false)
                guard first.window.frame == frame.offsetBy(dx: 4, dy: 5), view.overlay?.isVisible == false
                else { throw BoxError("未能临时关闭吸附") }
                view.mouseUp(with: try event(CGPoint(x: 70, y: frame.height - 20), .leftMouseUp))
                guard view.overlay == nil else { throw BoxError("提示窗未释放") }
                first.setExpandedFrame(frame)
                let corner = CGPoint(x: frame.width - 4, y: 4)
                view.mouseDown(with: try event(corner, .leftMouseDown))
                view.dragPanel(by: CGPoint(x: 4, y: -5), within: screen)
                guard first.window.frame == frame, view.overlay?.isVisible == true
                else { throw BoxError("未吸附相同尺寸") }
                view.dragPanel(by: CGPoint(x: 4, y: -5), within: screen, snapping: false)
                guard first.window.frame.size == CGSize(width: 216, height: 170),
                    view.overlay?.isVisible == false
                else { throw BoxError("未能临时关闭尺寸吸附") }
                view.mouseUp(with: try event(corner, .leftMouseUp))
                guard view.overlay == nil else { throw BoxError("尺寸提示窗未释放") }
            }
            print("PASS: inactive cursor tracking, glass slider, icon sizes, template and snap overlay")
        }
    }
#endif
