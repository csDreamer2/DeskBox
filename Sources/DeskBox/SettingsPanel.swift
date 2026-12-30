import AppKit
import DeskBoxCore

final class SettingsPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    private unowned let app: DeskBoxApp
    private let value = NSTextField(labelWithString: "")
    let menuBarIcon = NSButton(checkboxWithTitle: "在菜单栏显示 DeskBox 图标", target: nil, action: nil)
    let stabilize = NSButton(checkboxWithTitle: "稳定桌面切换", target: nil, action: nil)
    let slider = NSSlider(value: 100, minValue: 0, maxValue: 100, target: nil, action: nil)
    private let preview = GlassSurface(frame: NSRect(x: 18, y: 15, width: 276, height: 60), content: NSView())
    private let note = NSTextField(labelWithString: "")
    private(set) var recording = false
    let recordButton = NSButton(title: "录制快捷键", target: nil, action: nil)
    let clearButton = NSButton(title: "清除", target: nil, action: nil)
    private let shortcutHelp = NSTextField(wrappingLabelWithString: "")
    private var pendingSave: Task<Void, Never>?

    init(app: DeskBoxApp) {
        self.app = app
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 492),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        title = "DeskBox 设置"
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .floating
        let color = CAGradientLayer()
        color.colors = [NSColor.systemIndigo.cgColor, NSColor.systemBlue.cgColor, NSColor.systemMint.cgColor]
        color.startPoint = .zero
        color.endPoint = CGPoint(x: 1, y: 0.65)
        let sample = NSView(frame: CGRect(x: 24, y: 382, width: 312, height: 90))
        sample.wantsLayer = true
        color.frame = sample.bounds
        sample.layer?.addSublayer(color)
        sample.layer?.cornerRadius = 16
        sample.layer?.masksToBounds = true
        sample.addSubview(preview)
        let label = NSTextField(labelWithString: "液态玻璃")
        label.font = .systemFont(ofSize: 15, weight: .semibold)
        label.textColor = .labelColor
        label.alignment = .center
        label.frame = CGRect(x: 0, y: 20, width: 276, height: 21)
        preview.glass.contentView?.addSubview(label)
        let caption = NSTextField(labelWithString: "液态玻璃透明度")
        caption.font = .systemFont(ofSize: 13, weight: .semibold)
        caption.frame = CGRect(x: 24, y: 343, width: 210, height: 20)
        value.frame = CGRect(x: 250, y: 343, width: 86, height: 20)
        value.alignment = .right
        value.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        slider.frame = CGRect(x: 22, y: 312, width: 316, height: 24)
        slider.setAccessibilityLabel(caption.stringValue)
        slider.target = self
        slider.action = #selector(changed)
        slider.isContinuous = true
        note.frame = CGRect(x: 24, y: 281, width: 312, height: 20)
        note.font = .systemFont(ofSize: 12)
        note.textColor = .secondaryLabelColor
        stabilize.frame = CGRect(x: 22, y: 253, width: 312, height: 22)
        stabilize.target = self
        stabilize.action = #selector(stabilityChanged)
        stabilize.state = app.preferences.stabilizesGlass ? .on : .off
        let detail = NSTextField(labelWithString: "静态图片和动态 HEIC 保留底图，减少横滑时闪黑。")
        detail.frame = CGRect(x: 24, y: 229, width: 312, height: 20)
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = .secondaryLabelColor
        let separator = NSBox(frame: NSRect(x: 24, y: 212, width: 312, height: 1))
        separator.boxType = .separator
        menuBarIcon.frame = CGRect(x: 22, y: 177, width: 312, height: 22)
        menuBarIcon.target = self
        menuBarIcon.action = #selector(menuBarChanged)
        menuBarIcon.state = app.preferences.showsMenuBarIcon ? .on : .off
        let recovery = NSTextField(labelWithString: "隐藏后，右键盒子或重新打开 DeskBox 可进入设置。")
        recovery.frame = CGRect(x: 24, y: 154, width: 312, height: 20)
        recovery.font = .systemFont(ofSize: 12)
        recovery.textColor = .secondaryLabelColor
        let shortcutSeparator = NSBox(frame: NSRect(x: 24, y: 142, width: 312, height: 1))
        shortcutSeparator.boxType = .separator
        let shortcutLabel = NSTextField(labelWithString: "新建盒子")
        shortcutLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        shortcutLabel.frame = NSRect(x: 24, y: 100, width: 105, height: 20)
        recordButton.frame = NSRect(x: 126, y: 94, width: 142, height: 32)
        recordButton.target = self
        recordButton.action = #selector(toggleRecording)
        recordButton.setAccessibilityLabel("录制新建盒子快捷键")
        clearButton.frame = NSRect(x: 266, y: 94, width: 78, height: 32)
        clearButton.target = self
        clearButton.action = #selector(clearShortcut)
        shortcutHelp.frame = NSRect(x: 24, y: 48, width: 312, height: 40)
        shortcutHelp.font = .systemFont(ofSize: 12)
        refreshShortcut()
        let reset = NSButton(title: "重置玻璃", target: self, action: #selector(resetValue))
        reset.frame = CGRect(x: 16, y: 13, width: 99, height: 32)
        let done = NSButton(title: "完成", target: self, action: #selector(performClose(_:)))
        done.keyEquivalent = "\r"
        done.frame = CGRect(x: 254, y: 13, width: 90, height: 32)
        for view in [
            sample, caption, value, slider, note, stabilize, detail, separator, menuBarIcon, recovery,
            shortcutSeparator, shortcutLabel, recordButton,
            clearButton,
            shortcutHelp, reset, done,
        ] { contentView?.addSubview(view) }
    }

    @objc private func menuBarChanged() {
        app.setMenuBarIconVisible(menuBarIcon.state == .on)
    }

    func present() {
        menuBarIcon.state = app.preferences.showsMenuBarIcon ? .on : .off
        slider.integerValue = app.preferences.glassTransparency
        updatePreview()
        refreshShortcut()
        if !isVisible { center() }
        makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private func refreshShortcut(error: String? = nil) {
        let shortcut = app.preferences.createShortcut
        recordButton.title = recording ? "按下组合键…" : (shortcut?.display ?? "录制快捷键")
        clearButton.isEnabled = shortcut != nil
        let problem = error ?? (recording ? nil : app.shortcutError)
        shortcutHelp.textColor = problem == nil ? .secondaryLabelColor : .systemOrange
        shortcutHelp.stringValue =
            problem
            ?? (recording
                ? "请按组合键，例如 ⌃⌥N。按 Esc 取消。"
                : "此快捷键在所有应用中生效。建议使用 ⌃⌥N，避免与常用操作冲突。")
    }

    @objc private func toggleRecording() {
        if isVisible && !isKeyWindow { makeKey() }
        recording.toggle()
        refreshShortcut()
    }

    @objc private func clearShortcut() {
        recording = false
        do {
            try app.setCreateShortcut(nil)
            refreshShortcut()
        } catch { refreshShortcut(error: error.localizedDescription) }
    }

    private func record(_ event: NSEvent) {
        guard !event.isARepeat else { return }
        if event.keyCode == 53 {
            stopRecording()
            return
        }
        do {
            try app.setCreateShortcut(CreateShortcut(event: event))
            recording = false
            refreshShortcut()
        } catch {
            refreshShortcut(error: error.localizedDescription)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard recording, event.type == .keyDown else { return super.performKeyEquivalent(with: event) }
        record(event)
        return true
    }

    override func sendEvent(_ event: NSEvent) {
        if recording && event.type == .keyDown {
            record(event)
            return
        }
        super.sendEvent(event)
    }

    func stopRecording() {
        recording = false
        refreshShortcut()
    }

    override func resignKey() {
        stopRecording()
        super.resignKey()
    }

    func updatePreview() {
        value.stringValue = "\(slider.integerValue)%"
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        preview.setTransparency(reduced ? 0 : slider.integerValue)
        note.stringValue = reduced ? "系统已开启「降低透明度」，关闭后应用此设置。" : "100% 使用系统原生玻璃，向左拖动可加深底色。"
    }

    @objc private func stabilityChanged() {
        app.setStableGlass(stabilize.state == .on)
    }

    @objc private func resetValue() {
        slider.integerValue = Preferences().glassTransparency
        changed()
    }

    @objc private func changed() {
        updatePreview()
        app.setGlassTransparency(slider.integerValue)
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled, let self else { return }
            self.saveIfNeeded()
        }
    }

    func saveIfNeeded() {
        guard pendingSave != nil else { return }
        pendingSave?.cancel()
        pendingSave = nil
        app.save()
    }
    override func close() {
        recording = false
        saveIfNeeded()
        super.close()
    }
}
