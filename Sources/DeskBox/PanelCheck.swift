#if DEBUG
    import AppKit
    import DeskBoxCore
    import ImageIO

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
                surface.shade.layer?.backgroundColor?.alpha == 0
            else { throw BoxError("满透明度缺少稳定底层") }
            await backdrop.waitForPicture()
            let picture = layer.contents as AnyObject?
            if let screen = window.screen, let url = NSWorkspace.shared.desktopImageURL(for: screen),
                url.pathExtension.lowercased() == "heic", !WallpaperThumbnails.isPlaceholder(url),
                let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 1
            {
                guard picture != nil, let index = backdrop.pictureIndex else {
                    throw BoxError("动态 HEIC 没有稳定底图")
                }
                print("PASS: multi-frame HEIC installed frame \(index) of \(CGImageSourceGetCount(source))")
            }
            let alpha = layer.backgroundColor?.alpha
            guard let alpha, picture == nil ? alpha < 1 : alpha == 1 else {
                throw BoxError("壁纸不可用时未切回实时玻璃")
            }
            let crop = layer.contentsRect
            for _ in 0..<5 {
                NSWorkspace.shared.notificationCenter.post(
                    name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
                guard layer.contents as AnyObject? === picture, layer.backgroundColor?.alpha == alpha,
                    layer.contentsRect == crop, surface.glass.contentView === view.content,
                    view.grid.urls.count == 100, !view.grid.scroll.isHidden
                else { throw BoxError("切换空间时丢失玻璃背景或前景") }
            }
            await backdrop.waitForPicture()
            guard layer.contents as AnyObject? === picture, layer.backgroundColor?.alpha == alpha else {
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
                print("PASS: live glass retained across Space notifications without a static wallpaper")
            }
            try await verifyWallpaperChange(in: surface)
        }

        /// Simulate WallpaperAgent replacing its store index. Never change the user's wallpaper.
        private func verifyWallpaperChange(in surface: GlassSurface) async throws {
            let dir = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            let store = dir.appending(path: "Store")
            try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let photo = dir.appending(path: "Test.png")
            func replace(_ width: Int) throws {
                guard
                    let bitmap = NSBitmapImageRep(
                        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: 12,
                        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                        colorSpaceName: .deviceRGB,
                        bytesPerRow: 0, bitsPerPixel: 0),
                    let data = bitmap.representation(using: .png, properties: [:])
                else { throw BoxError("测试壁纸生成失败") }
                try data.write(to: photo, options: .atomic)
                try Data([UInt8(width)]).write(to: store.appending(path: "Index.plist"), options: .atomic)
            }
            try replace(32)
            let changes = WallpaperUpdates(directory: store)
            var current: URL? = photo
            let views = (0..<2).map { _ in
                let view = DesktopBackdrop(
                    frame: surface.bounds, updates: changes, desktopURL: { _ in current })
                view.wantsLayer = true
                view.isHidden = true
                surface.addSubview(view)
                return view
            }
            defer { views.forEach { $0.removeFromSuperview() } }
            func waitForWidth(_ width: Int) async throws {
                for _ in 0..<80 {
                    if views.allSatisfy({ $0.pictureWidth == width }) { return }
                    try await Task.sleep(for: .milliseconds(25))
                }
                throw BoxError("壁纸变更未同步到两个盒子")
            }
            try await waitForWidth(32)
            try replace(42)
            try replace(56)
            try await waitForWidth(56)
            current = nil
            for view in views { view.refresh() }
            try await Task.sleep(for: .milliseconds(100))
            guard views.allSatisfy({ $0.pictureWidth == 56 && $0.layer?.contents != nil }) else {
                throw BoxError("暂时缺失墙纸地址时清空了底图")
            }
            current = photo
            for view in views { await view.waitForPicture() }
            guard views.allSatisfy({ $0.pictureWidth == 56 }) else { throw BoxError("重试后丢失底图") }
            views[0].refresh()
            try replace(64)
            guard views.allSatisfy({ $0.pictureWidth == 56 && $0.layer?.backgroundColor?.alpha == 1 })
            else { throw BoxError("新墙纸就绪前丢失旧底图") }
            try await waitForWidth(64)
            current = URL(fileURLWithPath: "/System/Library/CoreServices/DefaultDesktop.heic")
            for view in views { view.refresh() }
            for view in views { await view.waitForPicture() }
            guard
                views.allSatisfy({ $0.layer?.contents == nil && ($0.layer?.backgroundColor?.alpha ?? 1) < 1 })
            else { throw BoxError("占位墙纸保留了过期底图") }
            current = photo
            changes.scheduleChange(at: Date().addingTimeInterval(60))
            changes.scheduleChange(at: Date().addingTimeInterval(0.1))
            try await waitForWidth(64)
            print(
                "PASS: shared timer, two backdrops, transient URL loss, replacements and placeholder fallback"
            )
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
            if screen.width >= 760 && screen.height >= 540 {
                // Put a narrow box below a wide one. Align only their right sides.
                let small = frame.offsetBy(dx: 125, dy: 0)
                let big = CGRect(x: frame.minX, y: frame.maxY + 24, width: 386, height: 260)
                second.setExpandedFrame(big)
                first.setExpandedFrame(small)
                let handle = CGPoint(x: small.width - 3, y: small.height / 2)
                view.mouseDown(with: try event(handle, .leftMouseDown))
                let delta = CGPoint(x: big.maxX - small.maxX - 5, y: 0)
                view.dragPanel(by: delta, within: screen)
                guard first.window.frame.maxX == big.maxX, first.window.frame.minX == small.minX,
                    first.window.frame.height == small.height, view.overlay?.isVisible == true
                else { throw BoxError("不同大小的盒子未沿右边吸附") }
                view.dragPanel(by: delta, within: screen, snapping: false)
                guard first.window.frame.maxX == big.maxX - 5, view.overlay?.isVisible == false
                else { throw BoxError("未能暂时关闭边缘吸附") }
                view.dragPanel(by: delta, within: screen)
                view.mouseUp(with: try event(handle, .leftMouseUp))
                guard view.overlay == nil, first.box.frame(in: screen).maxX == big.maxX else {
                    throw BoxError("松手后未保留右边对齐位置")
                }
                print(
                    "PASS: single edge resize against larger panel, Option bypass and alignment saved on mouse up"
                )
            }
            print("PASS: inactive cursor tracking, glass slider, icon sizes, template and snap overlay")
        }
    }
#endif
