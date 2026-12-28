import AppKit
import DeskBoxCore

/// Static images and dynamic HEIC wallpapers get a stable in-window underlay. When macOS cannot supply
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
        private(set) var pictureIndex: Int?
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
        pending?.cancel()
        spaceChange?.cancel()
        spaceChange = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            self?.refresh()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if window != nil { refresh() }
    }

    @objc func refresh() {
        pending?.cancel()
        pending = nil
        guard let screen = window?.screen else { return }
        let url = desktopURL(screen)
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let cache = updates.thumbnails
        let hasPicture = image != nil
        pending = Task { [weak self] in
            var frame: WallpaperThumbnails.Frame?
            if let url { frame = await cache.frame(url, darkAppearance: dark) }
            // The desktop service can briefly return nil or its factory image
            // during a swipe. Only discard the last good frame after a retry.
            if frame == nil && hasPicture {
                do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
                guard let screen = self?.window?.screen else { return }
                if let retry = self?.desktopURL(screen) {
                    frame = await cache.frame(retry, darkAppearance: dark)
                }
            }
            guard !Task.isCancelled, let self, self.window?.screen != nil else { return }
            self.pending = nil
            self.image = frame?.image
            #if DEBUG
                self.pictureIndex = frame?.index
            #endif
            self.updates.scheduleChange(at: frame?.nextChange)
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
