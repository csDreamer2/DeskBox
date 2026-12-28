import AppKit
import DeskBoxCore

/// One event source regardless of box count. Observe the directory because
/// WallpaperAgent replaces its index atomically. Never read the index contents.
@MainActor
final class WallpaperUpdates {
    static let shared = WallpaperUpdates(
        directory: URL.applicationSupportDirectory.appending(path: "com.apple.wallpaper/Store"))
    private let directory: URL
    private let targets = NSHashTable<DesktopBackdrop>.weakObjects()
    private var watcher: DispatchSourceFileSystemObject?
    private var refreshTask: Task<Void, Never>?
    private(set) var thumbnails = WallpaperThumbnails()
    private(set) var previewing = false
    private static let settings = "com.apple.systempreferences"

    init(directory: URL) { self.directory = directory }

    func add(_ view: DesktopBackdrop) {
        if targets.allObjects.isEmpty {
            let workspace = NSWorkspace.shared
            previewing = workspace.frontmostApplication?.bundleIdentifier == Self.settings
            for name in [
                NSWorkspace.didActivateApplicationNotification,
                NSWorkspace.didDeactivateApplicationNotification,
                NSWorkspace.didTerminateApplicationNotification,
            ] {
                workspace.notificationCenter.addObserver(
                    self, selector: #selector(appChanged(_:)), name: name, object: nil)
            }
            watch()
        }
        targets.add(view)
    }

    func remove(_ view: DesktopBackdrop) {
        targets.remove(view)
        guard targets.allObjects.isEmpty else { return }
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        watcher?.cancel()
        watcher = nil
        refreshTask?.cancel()
        refreshTask = nil
        thumbnails = WallpaperThumbnails()
    }

    private func watch() {
        guard watcher == nil else { return }
        let fd = Darwin.open(directory.path, O_EVTONLY | O_CLOEXEC)
        guard fd >= 0 else { return }
        let events = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .delete, .rename, .revoke], queue: .main)
        events.setCancelHandler { Darwin.close(fd) }
        events.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.storeChanged() }
        }
        watcher = events
        events.resume()
    }

    private func storeChanged() {
        guard let watcher else { return }
        if !watcher.data.isDisjoint(with: [.delete, .rename, .revoke]) {
            watcher.cancel()
            self.watcher = nil
        }
        if !previewing { scheduleReload() }
    }

    @objc private func appChanged(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        guard app?.bundleIdentifier == Self.settings else { return }
        preview(notification.name == NSWorkspace.didActivateApplicationNotification)
    }

    func preview(_ enabled: Bool) {
        // Display changes as the user clicks through wallpapers in Settings.
        previewing = enabled
        if enabled {
            refreshTask?.cancel()
            for target in targets.allObjects { target.refresh() }
        } else {
            scheduleReload()
        }
    }

    private func scheduleReload() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard let self, !self.previewing else { return }
            self.watch()
            self.thumbnails = WallpaperThumbnails()
            for target in self.targets.allObjects { target.refresh() }
        }
    }
}
