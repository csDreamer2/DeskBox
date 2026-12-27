import AppKit
import DeskBoxCore

final class SettingsPanel: NSPanel {
    private unowned let app: DeskBoxApp
    private let value = NSTextField(labelWithString: "")
    let slider = NSSlider(value: 65, minValue: 0, maxValue: 100, target: nil, action: nil)
    private let preview = GlassSurface(frame: NSRect(x: 18, y: 15, width: 276, height: 60))
    private let note = NSTextField(labelWithString: "")
    private var pendingSave: Task<Void, Never>?

    init(app: DeskBoxApp) {
        self.app = app
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 268),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        title = "DeskBox 设置"
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .floating
        let color = CAGradientLayer()
        color.colors = [NSColor.systemIndigo.cgColor, NSColor.systemBlue.cgColor, NSColor.systemMint.cgColor]
        color.startPoint = .zero
        color.endPoint = CGPoint(x: 1, y: 0.65)
        let sample = NSView(frame: CGRect(x: 24, y: 158, width: 312, height: 90))
        sample.wantsLayer = true
        color.frame = sample.bounds
        sample.layer?.addSublayer(color)
        sample.layer?.cornerRadius = 16
        sample.layer?.masksToBounds = true
        sample.addSubview(preview)
        let label = NSTextField(labelWithString: "液态玻璃")
        label.font = .systemFont(ofSize: 15, weight: .semibold)
        label.textColor = .white
        label.alignment = .center
        label.frame = CGRect(x: 20, y: 35, width: 272, height: 21)
        sample.addSubview(label)
        let caption = NSTextField(labelWithString: "液态玻璃透明度")
        caption.font = .systemFont(ofSize: 13, weight: .semibold)
        caption.frame = CGRect(x: 24, y: 119, width: 210, height: 20)
        value.frame = CGRect(x: 250, y: 119, width: 86, height: 20)
        value.alignment = .right
        value.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        slider.frame = CGRect(x: 22, y: 88, width: 316, height: 24)
        slider.setAccessibilityLabel(caption.stringValue)
        slider.target = self
        slider.action = #selector(changed)
        slider.isContinuous = true
        note.frame = CGRect(x: 24, y: 57, width: 312, height: 20)
        note.font = .systemFont(ofSize: 12)
        note.textColor = .secondaryLabelColor
        let reset = NSButton(title: "恢复默认", target: self, action: #selector(resetValue))
        reset.frame = CGRect(x: 16, y: 13, width: 99, height: 32)
        let done = NSButton(title: "完成", target: self, action: #selector(performClose(_:)))
        done.keyEquivalent = "\r"
        done.frame = CGRect(x: 254, y: 13, width: 90, height: 32)
        for view in [sample, caption, value, slider, note, reset, done] { contentView?.addSubview(view) }
    }

    func present() {
        slider.integerValue = app.preferences.glassTransparency
        updatePreview()
        if !isVisible { center() }
        makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func updatePreview() {
        value.stringValue = "\(slider.integerValue)%"
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        preview.setTransparency(reduced ? 0 : slider.integerValue)
        note.stringValue = reduced ? "系统已开启「降低透明度」，关闭后应用此设置。" : "应用于所有液态玻璃盒子，图标和标题保持清晰。"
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
        saveIfNeeded()
        super.close()
    }
}
