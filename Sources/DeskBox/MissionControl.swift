import AppKit

/// Show Desktop and Mission Control both move transient panels out of the way.
/// Keep the desktop fixed; suppress boxes only while the Dock shows its overview.
@MainActor
final class MissionControl {
    private var timer: Timer?
    private var samples: [(point: CGPoint, number: Int)] = []
    private var occlusionPending = false
    private var confirmAt: TimeInterval?
    private(set) var active = false
    private let changed: (Bool) -> Void

    init(changed: @escaping (Bool) -> Void) { self.changed = changed }

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
        timer.tolerance = 0.025
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidWakeNotification,
        ] {
            workspace.addObserver(self, selector: #selector(reset), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(reset),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(occlusionChanged(_:)),
            name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        reset()
    }

    @objc private func occlusionChanged(_ notification: Notification) {
        guard notification.object is BoxPanel, !occlusionPending else { return }
        occlusionPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self, self.timer != nil else { return }
            self.occlusionPending = false
            self.reset()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        occlusionPending = false
        samples.removeAll()
        confirmAt = nil
        active = false
    }

    @objc private func reset() {
        samples = NSScreen.screens.map {
            (CGPoint(x: $0.visibleFrame.minX + 2, y: $0.visibleFrame.maxY - 3), -1)
        }
        sample()
        updateTimer()
    }

    // No wakeups behind opaque apps. WindowServer reports the panels becoming
    // visible again when it moves those apps aside, including for Show Desktop.
    private func updateTimer() {
        let needed =
            active
            || NSApp.windows.contains {
                $0 is BoxPanel && $0.isVisible && $0.occlusionState.contains(.visible)
            }
        timer?.fireDate = needed ? Date(timeIntervalSinceNow: 0.12) : .distantFuture
    }

    // A single hit-test per screen keeps idle ticks independent of box count.
    // Only inspect window metadata after a change or to confirm overview exit.
    private func sample() {
        var moved = false
        for index in samples.indices {
            let number = NSWindow.windowNumber(at: samples[index].point, belowWindowWithWindowNumber: 0)
            if samples[index].number != number {
                samples[index].number = number
                moved = true
            }
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard moved || now >= (confirmAt ?? .infinity) else { return }
        let overview = Self.overviewVisible()
        confirmAt = moved ? now + 0.1 : (overview ? now + 0.32 : nil)
        guard active != overview else { return }
        active = overview
        changed(overview)
        updateTimer()
    }

    static func overviewVisible() -> Bool {
        guard
            let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first,
            let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
        else { return false }
        let dockLevel = Int(CGWindowLevelForKey(.dockWindow))
        var overlay = false
        var spaces = false
        for info in windows where info[kCGWindowOwnerPID as String] as? pid_t == dock.processIdentifier {
            guard let level = info[kCGWindowLayer as String] as? Int,
                let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                let rect = CGRect(dictionaryRepresentation: bounds)
            else { continue }
            // On Tahoe both modes use an overlay at Dock - 2. Only Mission
            // Control also shows a strip of Space thumbnails at Dock - 3.
            if level == dockLevel - 2, rect.width >= 300, rect.height >= 200 { overlay = true }
            if level == dockLevel - 3, rect.width > 0, rect.height > 0 { spaces = true }
            if overlay && spaces { return true }
        }
        return false
    }
}
