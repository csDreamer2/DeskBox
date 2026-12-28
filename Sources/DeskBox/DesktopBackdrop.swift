import AppKit
import DeskBoxCore

/// Static wallpapers get a stable in-window underlay. When macOS cannot supply
/// the current image, keep the desktop visible through the native glass.
final class DesktopBackdrop: NSView {
    private var spaceChange: Task<Void, Never>?
    private var image: CGImage?
    private var pending: Task<Void, Never>?
    private let updates: WallpaperUpdates
    private let desktopURL: (NSScreen) -> URL?

    init(
        frame: CGRect, updates: WallpaperUpdates = .shared,
        desktopURL: @escaping (NSScreen) -> URL? = { NSWorkspace.shared.desktopImageURL(for: $0) }
    ) {
        self.updates = updates
        self.desktopURL = desktopURL
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { fatalError() }

    #if DEBUG
        var pictureWidth: Int? { image?.width }

        func waitForPicture() async {
            await spaceChange?.value
            await pending?.value
        }
    #endif

    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if let window {
            updates.remove(self)
            NotificationCenter.default.removeObserver(self, name: nil, object: window)
            NSWorkspace.shared.notificationCenter.removeObserver(self)
        }
        pending?.cancel()
        pending = nil
        spaceChange?.cancel()
        spaceChange = nil
        image = nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(reposition), name: name, object: window)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(refresh), name: NSWindow.didChangeScreenNotification, object: window)
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didWakeNotification] {
            workspace.addObserver(self, selector: #selector(spaceChanged), name: name, object: nil)
        }
        updates.add(self)
        refresh()
    }

    @objc private func spaceChanged() {
        // Rapid swipes may briefly have no desktop URL. Leave the installed
        // image alone and check only the final Space, with no idle polling.
        spaceChange?.cancel()
        spaceChange = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            self?.refresh()
        }
    }

    @objc func refresh() {
        pending?.cancel()
        pending = nil
        guard !updates.previewing, let screen = window?.screen, let url = desktopURL(screen),
            !WallpaperThumbnails.isPlaceholder(url)
        else {
            image = nil
            updateLayer()
            return
        }

        // Retain the current frame while decoding. A slower previous request
        // cannot replace a newer wallpaper or a live preview.
        let cache = updates.thumbnails
        pending = Task { [weak self] in
            let thumbnail = await cache.load(url)
            guard !Task.isCancelled, let self else { return }
            self.pending = nil
            self.image = thumbnail
            self.updateLayer()
        }
        updateLayer()
    }

    @objc private func reposition() { updateLayer() }

    override func updateLayer() {
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        // Give live glass a light translucent base instead of an opaque stale picture.
        layer.backgroundColor = NSColor(white: 0.56, alpha: image == nil ? 0.12 : 1).cgColor
        layer.contents = image
        if image == nil { layer.contentsRect = CGRect(x: 0, y: 0, width: 1, height: 1) }
        if let image, let window, let screen = window.screen {
            let rect = window.convertToScreen(convert(bounds, to: nil))
            layer.contentsRect = Layout.wallpaperCrop(
                panel: rect, screen: screen.frame, image: CGSize(width: image.width, height: image.height))
        }
    }
}
