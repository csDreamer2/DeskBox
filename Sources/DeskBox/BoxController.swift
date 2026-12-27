import AppKit
import DeskBoxCore

@MainActor
final class BoxController: NSObject {
    unowned let app: DeskBoxApp
    var box: Box
    let window: BoxPanel
    let view: BoxView
    private(set) var folder: URL?
    private var watcher: DispatchSourceFileSystemObject?
    private var pending: Task<Void, Never>?
    private var batch: Task<Void, Never>?
    private var transfer: Task<URL, Error>?
    var busy: Bool { batch != nil }

    init(box: Box, app: DeskBoxApp) {
        self.app = app
        self.box = box
        let screen = NSScreen.screens.first { $0.displayKey == box.display } ?? NSScreen.screens[0]
        window = BoxPanel(frame: box.visibleFrame(for: box.frame(in: screen.visibleFrame)))
        view = BoxView(frame: CGRect(origin: .zero, size: window.frame.size))
        super.init()
        view.owner = self
        view.grid.owner = self
        window.ignoresMouseEvents = app.isolated
        window.contentView = view
        view.apply(box.style)
        view.updateHeader()
        reload()
        window.orderFrontRegardless()
    }

    func close() {
        view.endDrag()
        pending?.cancel()
        watcher?.cancel()
        window.orderOut(nil)
        window.close()
    }

    var expandedFrame: CGRect {
        let screen = window.screen ?? NSScreen.underPointer
        return box.expandedFrame(for: window.frame, in: screen.visibleFrame)
    }

    func setExpandedFrame(_ frame: CGRect, display: Bool = true) {
        window.setFrame(box.visibleFrame(for: frame), display: display)
    }

    func toggleCollapse() {
        window.makeFirstResponder(nil)
        let frame = expandedFrame
        box.isCollapsed.toggle()
        view.updateHeader()
        setExpandedFrame(frame)
        view.layoutSubtreeIfNeeded()
        window.invalidateCursorRects(for: view)
        app.save()
    }

    @objc private func togglePin() {
        box.isPinned.toggle()
        view.updateHeader()
        app.save()
    }

    @objc private func toggleCentering() {
        box.centersTitle.toggle()
        view.updateHeader()
        app.save()
    }

    func savePosition() {
        guard let screen = window.screen else { return }
        let resized = box.relativeFrame.size != expandedFrame.size
        box.record(frame: expandedFrame, in: screen.visibleFrame, display: screen.displayKey)
        if resized { app.remember(box) } else { app.save() }
    }

    func saveOrder() {
        box.rememberOrder(view.grid.urls)
        app.save()
    }

    private func watch(_ url: URL?) {
        watcher?.cancel()
        watcher = nil
        guard let url else { return }
        let fd = Darwin.open(url.path, O_EVTONLY | O_CLOEXEC)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .revoke], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scheduleReload() }
        }
        source.setCancelHandler { Darwin.close(fd) }
        source.resume()
        watcher = source
    }

    private func scheduleReload() {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            if !Task.isCancelled { self?.reload() }
        }
    }

    func reload() {
        let url = try? app.storage.resolve(box)
        if folder != url || watcher == nil { watch(url) }
        folder = url
        if let url, url.lastPathComponent != box.name {
            box.name = url.lastPathComponent
            if let data = try? url.bookmarkData() { box.bookmark = data }
            app.save()
        }
        window.title = box.name
        if !view.title.isEditable { view.title.stringValue = box.name }
        view.title.toolTip = box.name
        view.needsLayout = true
        guard let url,
            let items = try? FileManager.default.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: box.order.isEmpty
                    ? [] : [.fileIdentifierKey, .volumeUUIDStringKey], options: .skipsHiddenFiles
            )
        else {
            folder = nil
            view.grid.setItems([])
            return
        }
        let sorted = box.sortedItems(items)
        view.grid.setItems(sorted)
        if !box.order.isEmpty {
            let names = box.order
            let keys = box.orderKeys
            box.rememberOrder(sorted)
            if names != box.order || keys != box.orderKeys { app.save() }
        }
    }

    func rename(_ name: String) {
        guard name != box.name else { return }
        do {
            box = try app.storage.rename(box, to: name)
            reload()
            app.save()
        } catch {
            view.title.stringValue = box.name
            alert(error)
        }
    }

    func alert(_ error: Error) {
        let dialog = NSAlert(error: error)
        dialog.runModal()
    }

    private func importOne(_ source: URL, keepBoth: Bool = false) async throws {
        try Task.checkCancellation()
        let storage = app.storage
        let current = box
        let job = Task.detached(priority: .userInitiated) {
            try storage.importItem(source, into: current, keepBoth: keepBoth)
        }
        transfer = job
        defer { transfer = nil }
        _ = try await job.value
    }

    @objc private func cancelImport() {
        batch?.cancel()
        transfer?.cancel()
        view.showProgress("正在取消…")
    }

    func receive(_ urls: [URL]) {
        guard !busy, !urls.isEmpty else { return }
        batch = Task {
            defer {
                batch = nil
                view.showProgress(nil)
                reload()
            }
            var failures = [String]()
            for (index, source) in urls.enumerated() {
                if Task.isCancelled { break }
                view.showProgress("收纳 \(index + 1)/\(urls.count)")
                do {
                    do { try await importOne(source) } catch CocoaError.fileWriteFileExists {
                        if Task.isCancelled { break }
                        let dialog = NSAlert()
                        dialog.messageText = "已有同名项目"
                        dialog.informativeText = source.lastPathComponent
                        dialog.addButton(withTitle: "跳过")
                        dialog.addButton(withTitle: "保留两者")
                        dialog.addButton(withTitle: "停止收纳").keyEquivalent = "\u{1b}"
                        let choice = dialog.runModal()
                        if choice == .alertThirdButtonReturn { break }
                        if choice == .alertSecondButtonReturn { try await importOne(source, keepBoth: true) }
                    }
                } catch is CancellationError {
                    break
                } catch { failures.append("\(source.lastPathComponent) · \(error.localizedDescription)") }
            }
            if !failures.isEmpty { alert(BoxError(failures.joined(separator: "\n"))) }
        }
    }

    func menu(item: URL? = nil) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        @discardableResult
        func add(_ title: String, _ action: Selector, enabled: Bool = true) -> NSMenuItem {
            let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.isEnabled = enabled
            return entry
        }
        if busy {
            add("停止收纳", #selector(cancelImport), enabled: batch?.isCancelled != true)
            menu.addItem(.separator())
        }
        if let item {
            add("在 Finder 中显示此项目", #selector(revealItem(_:))).representedObject = item
            menu.addItem(.separator())
        }
        add("新建盒子", #selector(newBox))
        add("重命名", #selector(edit), enabled: folder != nil && !busy)
        add("标题居中", #selector(toggleCentering)).state = box.centersTitle ? .on : .off
        let pin = add("固定位置", #selector(togglePin))
        pin.state = box.isPinned ? .on : .off
        pin.toolTip = "固定左上角，仍可从右侧和下方调整尺寸。"
        let styles = NSMenu()
        for material in Material.allCases {
            let choice = styles.addItem(
                withTitle: material.rawValue, action: #selector(change(_:)), keyEquivalent: "")
            choice.target = self
            choice.state = box.style == material ? .on : .off
        }
        styles.addItem(.separator())
        styles.addItem(withTitle: "液态玻璃设置…", action: #selector(DeskBoxApp.showSettings), keyEquivalent: "")
            .target = app
        menu.addItem(withTitle: "外观", action: nil, keyEquivalent: "").submenu = styles
        let icons = NSMenu()
        for size in IconSize.allCases {
            let choice = icons.addItem(
                withTitle: size.rawValue, action: #selector(changeIcons(_:)), keyEquivalent: "")
            choice.target = self
            choice.state = box.iconSize == size ? .on : .off
        }
        menu.addItem(withTitle: "图标大小", action: nil, keyEquivalent: "").submenu = icons
        menu.addItem(.separator())
        add("在 Finder 中打开文件夹", #selector(reveal), enabled: folder != nil)
        if folder == nil { add("重新连接", #selector(reconnect)) }
        add("移除盒子…", #selector(removeBox), enabled: !busy)
        return menu
    }

    @objc private func newBox() { app.createBox() }
    @objc private func edit() { view.editTitle() }
    @objc private func reconnect() { reload() }
    @objc private func reveal() { if let folder { NSWorkspace.shared.open(folder) } }
    @objc private func revealItem(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
    @objc private func changeIcons(_ sender: NSMenuItem) {
        guard let size = IconSize(rawValue: sender.title) else { return }
        box.iconSize = size
        view.grid.refreshIcons()
        app.remember(box)
    }

    @objc func change(_ sender: NSMenuItem) {
        guard let material = Material(rawValue: sender.title) else { return }
        box.style = material
        view.apply(material)
        window.orderFrontRegardless()
        app.remember(box)
    }
    @objc private func removeBox() {
        let dialog = NSAlert()
        dialog.messageText = "移除「\(box.name)」？"
        dialog.informativeText = "文件夹和里面的内容都会保留。只从桌面移除此盒子。"
        dialog.addButton(withTitle: "移除盒子")
        dialog.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        if dialog.runModal() == .alertFirstButtonReturn {
            let url = folder
            app.remove(self)
            if let url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
    }
}
