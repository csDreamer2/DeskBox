import AppKit
import DeskBoxCore

@main
@MainActor
final class DeskBoxApp: NSObject, NSApplicationDelegate {
    private var launchPanel: LaunchPanel?
    private lazy var login = LoginItem(isolated: isolated)
    private var statusItem: NSStatusItem?
    private let appMenu = NSMenu(title: DeskBoxInfo.name)
    private lazy var overview = MissionControl { [weak self] visible in
        self?.setOverviewVisible(visible)
    }
    private(set) var boxes: [BoxController] = [] {
        didSet {
            guard !smoke else { return }
            if boxes.isEmpty {
                overview.stop()
            } else {
                overview.start()
                if overview.active { setOverviewVisible(true) }
            }
        }
    }

    private func setOverviewVisible(_ visible: Bool) {
        for box in boxes {
            if visible { box.view.endDrag() }
            box.window.ignoresMouseEvents = visible || isolated
            box.window.alphaValue = visible ? 0 : 1
        }
    }

    private(set) var preferences = Preferences()
    private var settings: SettingsPanel?
    private var createItem: NSMenuItem?
    private(set) var shortcutError: String?
    private lazy var newBoxKey = NewBoxHotKey { [weak self] in
        guard let self, NSApp.modalWindow == nil else { return }
        if self.settings?.recording == true {
            self.settings?.stopRecording()
            return
        }
        self.createBox()
    }

    private var ready = false
    private var notice: Task<Void, Never>?
    private let smoke = CommandLine.arguments.contains("--smoke-test")
    #if DESKBOX_BENCHMARK
        let isolated = true
    #else
        var isolated: Bool { smoke }
    #endif
    private let scratch = FileManager.default.temporaryDirectory.appending(path: "DeskBox-\(UUID())")
        .resolvingSymlinksInPath()
    lazy var storage = Storage(
        root: (isolated ? scratch : URL.homeDirectory).appending(
            path: "DeskBox", directoryHint: .isDirectory),
        config: (isolated ? scratch : URL.applicationSupportDirectory).appending(path: "DeskBox/layout.json")
    )

    static func main() {
        let application = NSApplication.shared
        let delegate = DeskBoxApp()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { application.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let loginLaunch = LoginItem.isLoginLaunch(NSAppleEventManager.shared().currentAppleEvent)
        let menu = appMenu
        let create = menu.addItem(withTitle: "新建盒子", action: #selector(createBox), keyEquivalent: "")
        createItem = create
        create.target = self
        menu.addItem(withTitle: "找回盒子", action: #selector(revealBoxes), keyEquivalent: "").target = self
        menu.addItem(withTitle: "打开收纳目录", action: #selector(openRoot), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "设置…", action: #selector(showSettings), keyEquivalent: ",").target = self
        menu.delegate = login
        menu.addItem(login.item)
        menu.addItem(.separator())
        menu.addItem(
            withTitle: DeskBoxInfo.quitTitle, action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        ).target = NSApp
        #if DESKBOX_BENCHMARK
            // Temporary panels must not accept real files or expose their ephemeral storage.
            while menu.items.count > 1 { menu.removeItem(at: 0) }
        #endif
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appearanceChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        #if DESKBOX_BENCHMARK
            do {
                try Benchmark.prepare(storage)
            } catch {
                print("Benchmark setup failed: \(error)")
                NSApp.terminate(nil)
                return
            }
        #endif
        do {
            let layout = try storage.loadLayout()
            preferences = layout.preferences
            let records = layout.boxes
            var originalFrames = [CGRect]()
            for record in records {
                let controller = autoreleasepool { BoxController(box: record, app: self) }
                let original = controller.expandedFrame
                if !record.isPinned, let screen = controller.window.screen,
                    screen.displayKey == record.display
                {
                    let open = Layout.restored(
                        original, in: screen.visibleFrame, originalFrames: originalFrames,
                        occupied: boxes.map { $0.expandedFrame })
                    if open != original {
                        controller.setExpandedFrame(open)
                        controller.box.record(
                            frame: open, in: screen.visibleFrame, display: screen.displayKey)
                    }
                }
                originalFrames.append(original)
                boxes.append(controller)
            }
            placeDisconnectedBoxes()
            ready = true
            if let shortcut = preferences.createShortcut {
                do { try installShortcut(shortcut) } catch { shortcutError = error.localizedDescription }
            }
            if zip(records, boxes).contains(where: {
                $0.name != $1.box.name || $0.relativeFrame != $1.box.relativeFrame
                    || $0.order != $1.box.order || $0.orderKeys != $1.box.orderKeys
            }) {
                save()
            }
        } catch {
            create.action = nil
            NSAlert(error: BoxError("布局无法读取，已暂停写入以保护原配置。\n\(error.localizedDescription)")).runModal()
        }

        updateMenuBar()

        // Release unused allocations from AppKit and icon decoding once after bulk restore.
        if boxes.count > 1 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                _ = malloc_zone_pressure_relief(nil, 0)
            }
        }
        #if DESKBOX_BENCHMARK
            Task { await Benchmark.measure(boxes) }
        #else
            if !loginLaunch || smoke { showLauncher() }
            if smoke {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.checkMenuAndQuit() }
            }
        #endif
    }

    private func updateMenuBar() {
        if let statusItem {
            statusItem.isVisible = preferences.showsMenuBarIcon
            return
        }
        guard preferences.showsMenuBarIcon else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        if let button = item.button {
            if let icon = NSImage(systemSymbolName: "shippingbox", accessibilityDescription: DeskBoxInfo.name)
            {
                icon.isTemplate = true
                button.image = icon
                button.imagePosition = .imageLeading
            } else {
                button.title = DeskBoxInfo.name
            }
            button.toolTip = DeskBoxInfo.name
            button.setAccessibilityLabel(DeskBoxInfo.name)
        }

        item.menu = appMenu
        #if DESKBOX_BENCHMARK
            item.button?.toolTip = "DeskBox 性能测试"
        #endif
    }

    func setMenuBarIconVisible(_ visible: Bool) {
        preferences.menuBarIconHidden = !visible
        updateMenuBar()
        save()
    }

    @objc func showAppMenu(_ sender: NSButton) {
        appMenu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
    }

    private func installShortcut(_ shortcut: CreateShortcut?) throws {
        try shortcut?.validate()
        if !isolated { try newBoxKey.change(to: shortcut) }
        createItem?.keyEquivalent = shortcut?.key.lowercased() ?? ""
        createItem?.keyEquivalentModifierMask = shortcut?.flags ?? []
        shortcutError = nil
    }

    func setCreateShortcut(_ shortcut: CreateShortcut?) throws {
        try installShortcut(shortcut)
        preferences.createShortcut = shortcut
        save()
    }

    func peers(of owner: BoxController) -> [CGRect] {
        boxes.compactMap { $0 !== owner && $0.window.isVisible ? $0.window.frame : nil }
    }

    func remember(_ box: Box) {
        preferences.remember(box)
        save()
    }

    @objc func showSettings() {
        if settings == nil { settings = SettingsPanel(app: self) }
        settings?.present()
    }

    func setStableGlass(_ enabled: Bool) {
        preferences.stableGlass = enabled
        refreshGlassPanels()
        save()
    }

    func setGlassTransparency(_ value: Int) {
        preferences.glassTransparency = min(100, max(0, value))
        refreshGlassPanels()
    }

    private func refreshGlassPanels() {
        for controller in boxes where controller.box.style == .glass {
            controller.view.refreshGlass()
        }
    }

    private func showLauncher() {
        guard ready else { return }
        if launchPanel == nil { launchPanel = LaunchPanel(app: self) }
        launchPanel?.present(count: boxes.count, avoiding: boxes.map { $0.window.frame })
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !isolated || smoke { showLauncher() }
        return false
    }

    @objc func revealBoxes() {
        guard ready else { return }
        guard !boxes.isEmpty else {
            showLauncher()
            return
        }
        launchPanel?.orderOut(nil)
        var occupied = boxes.filter { $0.box.isPinned }.map { $0.expandedFrame }
        for controller in boxes {
            let panel = controller.window
            let screen = panel.screen ?? NSScreen.underPointer
            let current = controller.expandedFrame
            let frame =
                controller.box.isPinned
                ? current : Layout.place(current, in: screen.visibleFrame, avoiding: occupied)
            if frame != current {
                controller.setExpandedFrame(frame)
                controller.box.record(frame: frame, in: screen.visibleFrame, display: screen.displayKey)
            }
            if !controller.box.isPinned { occupied.append(frame) }
            controller.reload()
            panel.orderFrontRegardless()
        }
        save()
        if !boxes.contains(where: { $0.window.isOnActiveSpace }) { showLauncher() }
    }

    @objc func createBox() {
        guard ready else { return }
        do {
            var box = try storage.create()
            let screen = NSScreen.underPointer
            let bounds = screen.visibleFrame
            preferences.prepare(
                &box, in: bounds, avoiding: boxes.map { $0.expandedFrame }, display: screen.displayKey)
            preferences.remember(box)
            launchPanel?.orderOut(nil)
            let controller = BoxController(box: box, app: self)
            boxes.append(controller)
            save()
            if smoke {
                controller.view.editTitle()
            } else {
                notice?.cancel()
                statusItem?.button?.title = ""
                notice = Task { [weak controller] in
                    try? await Task.sleep(for: .milliseconds(180))
                    guard !Task.isCancelled, let controller, controller.window.isVisible else { return }
                    if controller.window.isOnActiveSpace
                        && controller.window.occlusionState.contains(.visible)
                    {
                        controller.view.editTitle()
                    } else {
                        self.statusItem?.button?.title = " 已创建，请查看桌面"
                        try? await Task.sleep(for: .seconds(4))
                        if !Task.isCancelled { self.statusItem?.button?.title = "" }
                    }
                }
            }
        } catch { report(error) }
    }

    @objc private func openRoot() {
        do {
            try FileManager.default.createDirectory(at: storage.root, withIntermediateDirectories: true)
            NSWorkspace.shared.open(storage.root)
        } catch { report(error) }
    }

    func remove(_ controller: BoxController) {
        controller.close()
        boxes.removeAll { $0 === controller }
        save()
    }

    func save() {
        guard ready else { return }
        do { try storage.save(boxes.map(\.box), preferences: preferences) } catch { report(error) }
    }

    private func report(_ error: Error) {
        if smoke {
            try? FileManager.default.removeItem(at: scratch)
            print("FAIL: \(error)")
            exit(EXIT_FAILURE)
        }
        NSAlert(error: error).runModal()
    }

    @objc private func appearanceChanged() {
        settings?.updatePreview()
        for controller in boxes { controller.view.apply(controller.box.style) }
    }

    // Temporarily place detached displays' boxes in free space without changing their saved homes.
    private func placeDisconnectedBoxes() {
        guard let main = NSScreen.screens.first else { return }
        let connected = Set(NSScreen.screens.map(\.displayKey))
        var occupied = boxes.filter { connected.contains($0.box.display) }.map { $0.expandedFrame }
        for controller in boxes where !connected.contains(controller.box.display) {
            let bounds = main.visibleFrame
            let frame = Layout.place(controller.box.frame(in: bounds), in: bounds, avoiding: occupied)
            controller.setExpandedFrame(frame)
            occupied.append(frame)
        }
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        for controller in boxes {
            guard let screen = NSScreen.screens.first(where: { $0.displayKey == controller.box.display })
            else {
                continue
            }
            let frame = controller.box.frame(in: screen.visibleFrame)
            if controller.expandedFrame != frame { controller.setExpandedFrame(frame) }
        }
        placeDisconnectedBoxes()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if boxes.contains(where: \.busy) {
            NSSound.beep()
            return .terminateCancel
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        overview.stop()
        newBoxKey.stop()
        settings?.saveIfNeeded()
        for controller in boxes { controller.close() }
        if isolated { try? FileManager.default.removeItem(at: scratch) }
    }

    private func checkMenuAndQuit() {
        guard NSApp.activationPolicy() == .accessory,
            let item = statusItem, item.isVisible,
            let button = item.button, button.image?.isValid == true,
            !button.bounds.isEmpty, !button.isHiddenOrHasHiddenAncestor,
            let window = button.window, window.isVisible,
            let menu = item.menu,
            let quit = menu.item(withTitle: DeskBoxInfo.quitTitle),
            quit.isEnabled, quit.target === NSApp, quit.action == #selector(NSApplication.terminate(_:))
        else {
            print("FAIL: menu bar icon or Quit action unavailable")
            exit(EXIT_FAILURE)
        }
        do {
            guard menu.item(withTitle: LoginItem.title) === login.item, login.item.target === login,
                login.item.action != nil, login.item.isEnabled
            else { throw BoxError("缺少登录启动菜单项") }
            let event = NSAppleEventDescriptor(
                eventClass: AEEventClass(kCoreEventClass),
                eventID: AEEventID(kAEOpenApplication), targetDescriptor: nil,
                returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID)
            )
            guard !LoginItem.isLoginLaunch(event), !LoginItem.isLoginLaunch(nil) else {
                throw BoxError("手动启动判断错误")
            }
            event.setParam(
                NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsLogInItem)),
                forKeyword: AEKeyword(keyAEPropData))
            login.refresh(.enabled)
            guard LoginItem.isLoginLaunch(event), login.item.state == .on else { throw BoxError("登录启动判断错误") }
            login.refresh(.requiresApproval)
            guard login.item.state == .mixed else { throw BoxError("未标明系统待允许状态") }
            login.refresh(.notRegistered)
            guard login.item.state == .off, login.item.title == LoginItem.title else {
                throw BoxError("未更新登录项状态")
            }
            print("PASS: login menu states and launch event detection (isolated)")
            guard let launchPanel, launchPanel.isVisible else { throw BoxError("启动窗口未显示") }
            guard let create = menu.item(withTitle: "新建盒子"), let settingsItem = menu.item(withTitle: "设置…"),
                create.image == nil, settingsItem.image == nil,
                create.indentationLevel == settingsItem.indentationLevel,
                create.target === self, settingsItem.target === self
            else { throw BoxError("菜单标题的缩进不一致") }
            menu.performActionForItem(at: menu.index(of: settingsItem))
            guard let settings, settings.menuBarIcon.state == .on else { throw BoxError("菜单栏图标应默认显示") }
            settings.menuBarIcon.performClick(nil)
            guard !item.isVisible, try !storage.loadLayout().preferences.showsMenuBarIcon else {
                throw BoxError("未隐藏菜单栏图标或未保存设置")
            }
            settings.close()
            launchPanel.close()
            _ = applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
            guard launchPanel.isVisible else { throw BoxError("重新打开失败") }
            guard launchPanel.more.target === self, launchPanel.more.action == #selector(showAppMenu(_:)),
                launchPanel.more.window === launchPanel, !launchPanel.more.isHiddenOrHasHiddenAncestor,
                appMenu === menu, !item.isVisible
            else { throw BoxError("无盒子时无法重新进入菜单") }
            launchPanel.create.performClick(nil)
            guard !launchPanel.isVisible else { throw BoxError("创建后启动窗口未收起") }
            guard let first = boxes.first, first.folder != nil, first.window.isVisible,
                first.window.level.rawValue < NSWindow.Level.normal.rawValue,
                first.view.title.currentEditor() != nil
            else { throw BoxError("面板创建或编辑失败") }
            first.view.title.currentEditor()?.string = "示例"
            first.window.makeFirstResponder(nil)
            let context = first.menu()
            guard let restore = context.item(withTitle: "DeskBox 设置…") else { throw BoxError("盒子菜单缺少设置") }
            context.performActionForItem(at: context.index(of: restore))
            guard settings.isVisible, settings.menuBarIcon.state == .off else { throw BoxError("隐藏后无法找回设置") }
            settings.menuBarIcon.performClick(nil)
            settings.close()
            guard item.isVisible, item.menu === menu, try storage.loadLayout().preferences.showsMenuBarIcon
            else {
                throw BoxError("未能恢复菜单栏图标和菜单")
            }
            print(
                "PASS: consistent menu indentation, hide, reopen without boxes, create, restore from box settings"
            )
            try verifyStyleChange(first)
            let original = first.window.frame
            let resized = Edge.topRight.resize(
                original, by: CGPoint(x: 100, y: 30),
                within: NSScreen.underPointer.visibleFrame)
            first.window.setFrame(resized, display: true)
            first.savePosition()
            for style in Material.allCases {
                first.change(NSMenuItem(title: style.rawValue, action: nil, keyEquivalent: ""))
                first.view.layoutSubtreeIfNeeded()
                first.window.displayIfNeeded()
            }
            let sample = scratch.appending(path: "示例.txt")
            try Data("DeskBox".utf8).write(to: sample)
            _ = try storage.importItem(sample, into: first.box)
            first.reload()
            guard let stored = try storage.load().first, stored.name == "示例", stored.style == .clear,
                first.view.grid.urls.count == 1,
                stored.frame(in: NSScreen.underPointer.visibleFrame) == resized,
                let folder = first.folder
            else { throw BoxError("保存或文件导入失败") }
            // Reload from persisted state, then verify external writes trigger a directory event.
            first.close()
            let restored = BoxController(box: stored, app: self)
            boxes = [restored]
            guard restored.window.frame == resized, restored.view.grid.urls.count == 1 else {
                throw BoxError("重新载入面板失败")
            }
            for i in 1...99 {
                try Data().write(to: folder.appending(path: "文件 \(i).txt"))
            }
            Task {
                for _ in 0..<30 where restored.view.grid.urls.count != 100 {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                do {
                    #if DEBUG
                        try await self.verifyDesktopBackdrop(restored)
                    #endif
                    try self.verifyGrid(restored)
                    try self.verifyHeader(restored)
                    #if DEBUG
                        try DragCheck.run(restored)
                    #endif
                    try await self.verifyImport(restored)
                    #if DEBUG
                        try await self.verifyFolderEvents(restored)
                    #endif
                    self.remove(restored)
                    guard try self.storage.load().isEmpty, FileManager.default.fileExists(atPath: folder.path)
                    else { throw BoxError("移除后检查失败") }
                    print(
                        "PASS: launch, reopen, create button, desktop panel, rename, resize, materials, layout, 100 files, sync, removal, \(quit.title)"
                    )
                    menu.performActionForItem(at: menu.index(of: quit))
                } catch { self.report(error) }
            }
        } catch { report(error) }
    }

    #if DEBUG
        private func verifyFolderEvents(_ controller: BoxController) async throws {
            guard let original = controller.folder else { throw BoxError("测试文件夹不可用") }
            let renamed = original.deletingLastPathComponent().appending(path: "外部改名")
            try FileManager.default.moveItem(at: original, to: renamed)
            for _ in 0..<80 where controller.box.name != "外部改名" {
                try await Task.sleep(for: .milliseconds(25))
            }
            guard controller.box.name == "外部改名", controller.view.grid.urls.count == 101,
                try storage.load().first?.name == "外部改名"
            else { throw BoxError("未跟随目录改名") }
            let offline = scratch.appending(path: "离线测试")
            try FileManager.default.moveItem(at: renamed, to: offline)
            for _ in 0..<80 where controller.folder != nil {
                try await Task.sleep(for: .milliseconds(25))
            }
            guard controller.folder == nil, controller.view.grid.urls.isEmpty else {
                throw BoxError("未识别离线目录")
            }
            try FileManager.default.moveItem(at: offline, to: original)
            let menu = controller.menu()
            guard let reconnect = menu.item(withTitle: "重新连接") else { throw BoxError("缺少重新连接入口") }
            menu.performActionForItem(at: menu.index(of: reconnect))
            guard controller.folder?.path == original.path, controller.view.grid.urls.count == 101
            else { throw BoxError("重新连接后没有恢复内容") }
            for _ in 0..<5 {
                weak var released: BoxController?
                try autoreleasepool {
                    let record = try storage.create()
                    let temporary = BoxController(box: record, app: self)
                    released = temporary
                    temporary.close()
                }
                await Task.yield()
                guard released == nil else { throw BoxError("关闭后仍然持有盒子控制器") }
            }
            print("PASS: external folder rename, offline recovery and release of five controllers")
        }
    #endif

    private func verifyImport(_ controller: BoxController) async throws {
        let testFile = scratch.appending(path: "导入测试.txt")
        try Data("DeskBox".utf8).write(to: testFile)
        controller.receive([testFile])
        let menu = controller.menu()
        guard let stop = menu.item(withTitle: "停止收纳") else { throw BoxError("缺少停止收纳操作") }
        menu.performActionForItem(at: menu.index(of: stop))
        for _ in 0..<80 where controller.busy { try await Task.sleep(for: .milliseconds(25)) }
        guard !controller.busy, FileManager.default.fileExists(atPath: testFile.path) else {
            throw BoxError("停止收纳后原件未保留")
        }
        controller.receive([testFile])
        for _ in 0..<80 where controller.busy { try await Task.sleep(for: .milliseconds(25)) }
        guard !controller.busy, !FileManager.default.fileExists(atPath: testFile.path),
            controller.view.grid.urls.count == 101,
            let original = controller.view.grid.urls.first
        else { throw BoxError("重新导入失败") }
        controller.saveOrder()
        let renamed = original.deletingLastPathComponent().appending(path: "ZZZ-renamed.txt")
        try FileManager.default.moveItem(at: original, to: renamed)
        for _ in 0..<80 where controller.view.grid.urls.first?.path != renamed.path {
            try await Task.sleep(for: .milliseconds(25))
        }
        guard controller.view.grid.urls.first?.path == renamed.path,
            try storage.load().first?.order.first == renamed.lastPathComponent
        else {
            throw BoxError("目录改名后未保留排序")
        }
        print("PASS: batch cancellation, retry and renamed file order")
    }

    private func verifyDesktopBehavior(_ panel: BoxPanel) throws {
        let behavior = panel.collectionBehavior
        guard behavior.contains([.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]),
            behavior.isDisjoint(with: [.transient, .managed, .moveToActiveSpace]),
            panel.level.rawValue == Int(CGWindowLevelForKey(.desktopIconWindow)) + 1
        else { throw BoxError("桌面盒子的调度中心行为或窗口层级异常") }
    }

    private func verifyStyleChange(_ first: BoxController) throws {
        // Model the reported case: a single application alias under a second, empty box.
        let alias = try storage.importItem(
            URL(fileURLWithPath: "/System/Applications/Calculator.app"), into: first.box)
        first.reload()
        first.view.layoutSubtreeIfNeeded()
        createBox()
        guard let second = boxes.last, second !== first else { throw BoxError("第二个盒子未创建") }
        second.window.makeFirstResponder(nil)
        second.view.layoutSubtreeIfNeeded()
        let initial = first.window.frame
        let other = second.window.frame
        guard !initial.intersects(other) else { throw BoxError("新建盒子遮挡了已有盒子") }
        guard let list = first.view.grid.scroll.documentView as? NSCollectionView,
            let cell = list.visibleItems().first,
            first.view.grid.urls.count == 1
        else { throw BoxError("替身未显示") }
        for style in [Material.clear, .glass, .blur, .clear, .glass] {
            let context = first.menu()
            guard let styles = context.item(withTitle: "外观")?.submenu,
                let action = styles.item(withTitle: style.rawValue)
            else { throw BoxError("外观菜单缺失") }
            styles.performActionForItem(at: styles.index(of: action))
            first.view.layoutSubtreeIfNeeded()
            first.window.displayIfNeeded()
            try verifyDesktopBehavior(first.window)
            guard first.box.style == style, first.window.isVisible, second.window.isVisible,
                first.window.frame == initial, second.window.frame == other, second.box.style == .clear,
                list.window === first.window, !list.isHiddenOrHasHiddenAncestor,
                !first.view.title.isHiddenOrHasHiddenAncestor, !second.view.hint.isHiddenOrHasHiddenAncestor,
                !list.visibleRect.isEmpty, list.visibleItems().count == 1,
                FileManager.default.fileExists(atPath: alias.path)
            else { throw BoxError("切换外观后面板或内容缺失") }
            let surface = first.view.subviews.first as? GlassSurface
            let mounted =
                surface.map { $0.glass.contentView === first.view.content && $0.glass.style == .regular }
                ?? (first.view.content.superview === first.view
                    && first.view.subviews.last === first.view.content)
            guard list.visibleItems().first === cell, mounted, first.view.content.window === first.window,
                !cell.view.isHiddenOrHasHiddenAncestor, cell.view.alphaValue == 1,
                !other.contains(
                    first.window.convertPoint(toScreen: list.convert(CGPoint(x: 50, y: 36), to: nil)))
            else { throw BoxError("切换外观改变了图标的层级、位置或可见性") }
        }
        setOverviewVisible(true)
        guard [first, second].allSatisfy({ $0.window.alphaValue == 0 && $0.window.ignoresMouseEvents })
        else { throw BoxError("调度中心未隐藏盒子") }
        setOverviewVisible(false)
        guard first.window.alphaValue == 1, second.window.alphaValue == 1,
            first.window.frame == initial, second.window.frame == other, list.visibleItems().first === cell,
            !cell.view.isHiddenOrHasHiddenAncestor
        else { throw BoxError("显示桌面后图标或位置异常") }
        print("PASS: stationary Show Desktop panels, overview hide/restore and icon retention")
        #if DEBUG
            try checkCustomization(first, second)
        #endif
        first.change(NSMenuItem(title: Material.clear.rawValue, action: nil, keyEquivalent: ""))
        second.toggleCollapse()
        guard second.view.hint.isHidden, second.view.symbol.isHidden,
            !first.box.isCollapsed, second.window.frame.height == Box.headerHeight
        else { throw BoxError("空盒收起后仍有提示，或影响了其他盒子") }
        second.toggleCollapse()
        second.window.setFrame(initial.offsetBy(dx: 24, dy: -24), display: true)
        let pinned = second.window.frame
        let menu = second.menu()
        guard let pin = menu.item(withTitle: "固定位置") else { throw BoxError("缺少固定位置选项") }
        menu.performActionForItem(at: menu.index(of: pin))
        first.window.orderOut(nil)
        second.window.orderOut(nil)
        revealBoxes()
        guard first.window.isVisible, second.window.isVisible,
            second.window.frame == pinned, !first.box.isPinned,
            !first.window.frame.intersects(second.window.frame), first.box.style == .clear,
            first.view.grid.urls.count == 1, second.view.grid.urls.isEmpty,
            try storage.load().count == 2
        else { throw BoxError("找回盒子失败") }
        print("PASS: two panels, stable foreground, desktop recovery")
        remove(second)
        try FileManager.default.removeItem(at: alias)
        first.reload()
    }

    private func verifyHeader(_ controller: BoxController) throws {
        let view = controller.view
        let panel = controller.window
        controller.savePosition()
        let original = panel.frame
        guard let list = view.grid.scroll.documentView as? NSCollectionView else { throw BoxError("缺少文件网格") }
        let selected = list.selectionIndexPaths
        let scroll = list.visibleRect.origin
        func toggle(_ label: String) throws {
            let menu = controller.menu()
            guard let item = menu.item(withTitle: label) else { throw BoxError("缺少菜单项 " + label) }
            menu.performActionForItem(at: menu.index(of: item))
            view.layoutSubtreeIfNeeded()
            guard controller.menu().item(withTitle: label)?.state != item.state else {
                throw BoxError("菜单状态未更新")
            }
        }
        guard view.title.alignment == .center, view.collapse.image?.isValid == true else {
            throw BoxError("默认标题或收起按钮异常")
        }
        try toggle("固定位置")
        view.collapse.performClick(nil)
        for style in [Material.glass, .blur, .clear] {
            controller.change(NSMenuItem(title: style.rawValue, action: nil, keyEquivalent: ""))
            view.layoutSubtreeIfNeeded()
            panel.displayIfNeeded()
            guard !panel.isMovable, view.grid.scroll.isHidden, view.hint.isHidden,
                panel.frame.height == Box.headerHeight, controller.expandedFrame == original,
                view.hitTest(CGPoint(x: 24, y: 20)) === view.collapse,
                view.hitTest(CGPoint(x: panel.frame.width - 24, y: 20)) === view.more,
                view.title.frame.midX == view.bounds.midX, !view.title.isHiddenOrHasHiddenAncestor
            else { throw BoxError("收起后标题或位置异常") }
        }
        try toggle("标题居中")
        guard let saved = try storage.load().first, saved.isPinned, saved.isCollapsed, !saved.centersTitle,
            view.title.alignment == .left
        else { throw BoxError("未保存标题栏设置") }
        let restored = BoxController(box: saved, app: self)
        defer { restored.close() }
        try verifyDesktopBehavior(restored.window)
        guard restored.window.frame == panel.frame, restored.view.grid.scroll.isHidden,
            !restored.window.isMovable, restored.view.title.alignment == .left
        else { throw BoxError("未能恢复收起状态") }
        restored.view.collapse.performClick(nil)
        restored.window.displayIfNeeded()
        guard restored.window.frame == original, !restored.view.grid.scroll.isHidden,
            restored.view.grid.urls.count == 100, !restored.view.grid.scroll.documentVisibleRect.isEmpty
        else { throw BoxError("重启后未能恢复完整尺寸或文件") }
        try toggle("标题居中")
        view.collapse.performClick(nil)
        try toggle("固定位置")
        guard panel.isMovable, panel.frame == original, !view.grid.scroll.isHidden,
            list.selectionIndexPaths == selected, list.visibleRect.origin == scroll,
            view.title.alignment == .center, !list.visibleItems().isEmpty
        else { throw BoxError("展开后尺寸、选择或滚动位置异常") }
        print("PASS: header controls, pinning, collapsed restore, selection and scrolling")
    }

    private func verifyGrid(_ controller: BoxController) throws {
        let view = controller.view
        guard view.grid.urls.count == 100 else { throw BoxError("目录监听失败") }
        for (style, width) in zip(Material.allCases, [360.0, 160.0, 460.0]) {
            controller.change(NSMenuItem(title: style.rawValue, action: nil, keyEquivalent: ""))
            controller.window.setContentSize(NSSize(width: width, height: 240))
            view.layoutSubtreeIfNeeded()
            controller.window.displayIfNeeded()
            guard view.hitTest(CGPoint(x: width - 24, y: 219)) === view.more,
                view.hitTest(CGPoint(x: 24, y: 219)) === view.collapse,
                view.title.frame.midX == view.bounds.midX, !view.title.isHidden,
                !view.title.frame.intersects(view.collapse.frame),
                !view.title.frame.intersects(view.more.frame),
                view.hitTest(CGPoint(x: 2, y: 100)) === view,
                let grid = view.grid.scroll.documentView as? NSCollectionView,
                grid.frame.height > view.bounds.height,
                grid.visibleItems().filter({ $0.view.frame.minY == 0 }).count == Layout.columns(width: width)
            else { throw BoxError("网格布局或按钮命中失败 · \(style)") }
        }
        guard let list = view.grid.scroll.documentView as? NSCollectionView else { throw BoxError("网格不存在") }
        list.scroll(NSPoint(x: 0, y: 320))
        let selected = IndexPath(item: 21, section: 0)
        list.selectionIndexPaths = [selected]
        let origin = list.visibleRect.origin
        guard origin.y > 0 else { throw BoxError("无法滚动网格") }
        for style in [Material.glass, .clear, .blur, .clear] {
            controller.change(NSMenuItem(title: style.rawValue, action: nil, keyEquivalent: ""))
            view.layoutSubtreeIfNeeded()
            guard list.visibleRect.origin == origin, list.selectionIndexPaths.contains(selected),
                !list.visibleItems().isEmpty
            else { throw BoxError("切换材质后滚动位置或选中项丢失") }
        }
        print("PASS: scroll position and selection retained")
    }
}
