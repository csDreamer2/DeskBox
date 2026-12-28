import AppKit
import DeskBoxCore
import ImageIO

/// Give the glass its own opaque input before WindowServer starts a Spaces
/// transition. A did-change notification alone arrives too late for the first frame.
final class DesktopBackdrop: NSView {
    private var spaceChange: Task<Void, Never>?
    private var source: URL?
    private var image: CGImage?
    private var pending: Task<Void, Never>?
    private static let thumbnails = WallpaperThumbnails()

    #if DEBUG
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
            NotificationCenter.default.removeObserver(self, name: nil, object: window)
            NSWorkspace.shared.notificationCenter.removeObserver(self)
        }
        pending?.cancel()
        pending = nil
        spaceChange?.cancel()
        spaceChange = nil
        source = nil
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
        workspace.addObserver(
            self, selector: #selector(appChanged(_:)), name: NSWorkspace.didDeactivateApplicationNotification,
            object: nil)
        refresh()
    }

    @objc private func appChanged(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if app?.bundleIdentifier == "com.apple.systempreferences" { refresh() }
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

    @objc private func refresh() {
        guard let screen = window?.screen else { return }
        let url = NSWorkspace.shared.desktopImageURL(for: screen)
        // Keep the current layer intact while the new Space settles.
        if url == source && (image != nil || pending != nil) {
            updateLayer()
            return
        }
        pending?.cancel()
        pending = nil
        source = url
        if let url, url.isFileURL {
            pending = Task { [weak self] in
                let thumbnail = await Self.thumbnails.load(url)
                guard !Task.isCancelled, let self, self.source == url else { return }
                self.pending = nil
                self.image = thumbnail
                self.updateLayer()
            }
        } else {
            image = nil
        }
        updateLayer()
    }

    @objc private func reposition() { updateLayer() }

    override func updateLayer() {
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        // A neutral opaque undercoat also covers unavailable and transparent images.
        layer.backgroundColor = NSColor(white: 0.56, alpha: 1).cgColor
        layer.contents = image
        if let image, let window, let screen = window.screen {
            let rect = window.convertToScreen(convert(bounds, to: nil))
            layer.contentsRect = Layout.wallpaperCrop(
                panel: rect, screen: screen.frame, image: CGSize(width: image.width, height: image.height))
        }
    }
}

/// Decode once for all panels using this picture. Never capture the display or
/// keep full-resolution bitmaps. A small, purgeable cache covers repeated swipes.
private actor WallpaperThumbnails {
    private let cache = NSCache<NSURL, CGImage>()
    init() { cache.countLimit = 3 }

    func load(_ url: URL) -> CGImage? {
        if let cached = cache.object(forKey: url as NSURL) { return cached }
        guard !Task.isCancelled, url.isFileURL,
            let info = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [
                .isRegularFileKey, .volumeIsLocalKey, .isUbiquitousItemKey,
            ]),
            info.isRegularFile == true, info.volumeIsLocal == true, info.isUbiquitousItem != true,
            let source = CGImageSourceCreateWithURL(
                url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 512,
        ]
        guard
            let image = CGImageSourceCreateThumbnailAtIndex(
                source, CGImageSourceGetPrimaryImageIndex(source), options as CFDictionary)
        else { return nil }
        cache.setObject(image, forKey: url as NSURL)
        return image
    }
}
