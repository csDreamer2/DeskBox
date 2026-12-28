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
    private var clockTask: Task<Void, Never>?
    private var nextChange: Date?
    private static let settings = "com.apple.systempreferences"

    init(directory: URL) { self.directory = directory }

    func add(_ view: DesktopBackdrop) {
        if targets.allObjects.isEmpty {
            let workspace = NSWorkspace.shared
            for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
                NotificationCenter.default.addObserver(
                    self, selector: #selector(refreshAll), name: name, object: nil)
            }
            for name in [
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
        NotificationCenter.default.removeObserver(self)
        resetClock()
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
        scheduleReload()
    }

    @objc private func appChanged(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        guard app?.bundleIdentifier == Self.settings else { return }
        scheduleReload()
    }

    // A single wake-up for the earliest frame change across all displays.
    func scheduleChange(at date: Date?) {
        guard let date else { return }
        // The Mac may have slept through an already scheduled change.
        if let nextChange, nextChange > Date(), nextChange <= date { return }
        clockTask?.cancel()
        nextChange = date
        clockTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(1, date.timeIntervalSinceNow + 0.5))) } catch {
                return
            }
            self?.refreshAll()
        }
    }

    private func resetClock() {
        clockTask?.cancel()
        clockTask = nil
        nextChange = nil
    }

    @objc private func refreshAll() {
        resetClock()
        for target in targets.allObjects { target.refresh() }
    }

    private func scheduleReload() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard let self else { return }
            self.watch()
            self.thumbnails = WallpaperThumbnails()
            self.refreshAll()
        }
    }
}
