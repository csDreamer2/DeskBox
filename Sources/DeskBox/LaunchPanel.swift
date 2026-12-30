import AppKit
import DeskBoxCore

/// A visible entry point even when the menu bar is hidden or another app is full screen.
final class LaunchPanel: NSPanel {
    let more = NSButton(title: "···", target: nil, action: nil)
    let create = NSButton(title: "新建盒子", target: nil, action: nil)
    private let reveal = NSButton(title: "找回盒子", target: nil, action: nil)
    private let detail = NSTextField(wrappingLabelWithString: "")

    init(app: DeskBoxApp) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 238),
            styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered, defer: false)
        title = "DeskBox"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [
            .canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications, .ignoresCycle,
        ]
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "shippingbox", accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: 34, weight: .medium)
        icon.contentTintColor = .controlAccentColor
        let name = NSTextField(labelWithString: "DeskBox")
        name.font = .systemFont(ofSize: 21, weight: .semibold)
        detail.alignment = .center
        detail.font = .systemFont(ofSize: 13)
        detail.textColor = .secondaryLabelColor

        create.target = app
        create.action = #selector(DeskBoxApp.createBox)
        create.bezelStyle = .rounded
        create.controlSize = .large
        create.keyEquivalent = "\r"
        reveal.target = app
        reveal.action = #selector(DeskBoxApp.revealBoxes)
        reveal.bezelStyle = .rounded
        reveal.controlSize = .large
        let actions = NSStackView(views: [reveal, create])
        actions.orientation = .horizontal
        actions.spacing = 10
        let stack = NSStackView(views: [icon, name, detail, actions])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.setCustomSpacing(18, after: detail)
        stack.translatesAutoresizingMaskIntoConstraints = false
        guard let contentView else { return }
        if let symbol = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "DeskBox 菜单") {
            more.image = symbol
            more.imagePosition = .imageOnly
            more.symbolConfiguration = .init(pointSize: 16, weight: .regular)
        }
        more.setAccessibilityLabel("DeskBox 菜单")
        more.isBordered = false
        more.toolTip = "DeskBox 菜单"
        more.target = app
        more.action = #selector(DeskBoxApp.showAppMenu(_:))
        more.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(more)
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            more.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 26),
            more.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -10),
            more.widthAnchor.constraint(equalToConstant: 28),
            more.heightAnchor.constraint(equalToConstant: 28),
            stack.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor, constant: 3),
            detail.widthAnchor.constraint(equalToConstant: 320),
            create.widthAnchor.constraint(equalToConstant: 160),
        ])
    }

    func present(count: Int, avoiding frames: [CGRect]) {
        reveal.isHidden = count == 0
        let message = count == 0 ? "创建第一个桌面盒子，拖入应用或文件。" : "已有 \(count) 个盒子，切回普通桌面即可查看。"
        detail.stringValue = message + "\n点击右上角「···」可打开设置或退出。"
        let screen = NSScreen.underPointer.visibleFrame
        let proposed = NSRect(
            x: screen.midX - frame.width / 2, y: screen.midY - frame.height / 2,
            width: frame.width, height: frame.height)
        setFrameOrigin(Layout.place(proposed, in: screen, avoiding: frames).origin)
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()
    }
}
