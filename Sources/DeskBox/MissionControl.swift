import AppKit

/// Show Desktop and Mission Control both move transient panels out of the way.
/// Keep the desktop fixed; suppress boxes only while the Dock shows its overview.
@MainActor
final class MissionControl {
    private var timer: Timer?
    private var samples: [(point: CGPoint, number: Int)] = []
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
        workspace.addObserver(
            self, selector: #selector(suspend), name: NSWorkspace.screensDidSleepNotification, object: nil)
        reset()
    }

    @objc private func suspend() { timer?.fireDate = .distantFuture }

    func stop() {
        timer?.invalidate()
        timer = nil
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        samples.removeAll()
        confirmAt = nil
        active = false
    }

    @objc private func reset() {
        samples = NSScreen.screens.map {
            (CGPoint(x: $0.visibleFrame.minX + 2, y: $0.visibleFrame.maxY - 3), -1)
        }
        // A covered window may never receive an occlusion change when Mission
        // Control opens. Keep observing until display sleep or the last box closes.
        timer?.fireDate = Date(timeIntervalSinceNow: 0.12)
        sample()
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
    }

    static func overviewVisible() -> Bool {
        guard
            let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first,
            let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
        else { return false }
        let dockLevel = Int(CGWindowLevelForKey(.dockWindow))
        var overlays = Set<CGRect>()
        var overviewFrames = Set<CGRect>()
        var spaces = false
        for info in windows where info[kCGWindowOwnerPID as String] as? pid_t == dock.processIdentifier {
            guard let level = info[kCGWindowLayer as String] as? Int,
                let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                let rect = CGRect(dictionaryRepresentation: bounds)
            else { continue }
            // Both gestures have a Dock - 2 overlay. In Mission Control a
            // matching Dock-level surface remains even when no Space thumbnails
            // are shown (for instance on an empty desktop).
            if level == dockLevel - 3, !rect.isEmpty { spaces = true }
            if level == dockLevel - 2, !rect.isEmpty { overlays.insert(rect) }
            if level == dockLevel, !rect.isEmpty { overviewFrames.insert(rect) }
        }
        return !overlays.isEmpty && (spaces || !overlays.isDisjoint(with: overviewFrames))
    }
}
