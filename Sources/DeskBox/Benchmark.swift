#if DESKBOX_BENCHMARK
    import AppKit
    import DeskBoxCore
    import Darwin

    /// Compiled only into the isolated benchmark build. Never samples a user's own folders.
    @MainActor
    enum Benchmark {
        static let env = ProcessInfo.processInfo.environment
        static let warm = max(1, Int(env["DESKBOX_WARMUP"] ?? "") ?? 60)
        static let duration = max(1, Int(env["DESKBOX_DURATION"] ?? "") ?? 300)
        static let style: Material =
            switch env["DESKBOX_STYLE"] {
            case "blur": .blur
            case "clear": .clear
            default: .glass
            }
        static var start: UInt64 = 0

        static func prepare(_ storage: Storage) throws {
            let screen = NSScreen.screens[0]
            let bounds = screen.visibleFrame
            let width = min(360, floor((bounds.width - 32) / 3))
            let height = min(456, floor((bounds.height - 16) / 2))
            var boxes = [Box]()
            for i in 0..<5 {
                var box = try storage.create()
                box.style = style
                let frame = CGRect(
                    x: bounds.midX - width / 2 + CGFloat(i % 3 - 1) * (width + 16),
                    y: bounds.midY + (i < 3 ? 8 : -height - 8), width: width, height: height)
                box.record(frame: frame, in: bounds, display: screen.displayKey)
                let folder = try storage.resolve(box)
                for j in 0..<20 {
                    let ext = ["txt", "md", "csv", "json", "swift"][j % 5]
                    try Data("DeskBox".utf8).write(to: folder.appending(path: "示例 \(j).\(ext)"))
                }
                boxes.append(box)
            }
            try storage.save(boxes)
            start = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
        }

        static func measure(_ boxes: [BoxController]) async {
            defer { NSApp.terminate(nil) }
            guard boxes.count == 5, boxes.allSatisfy({ $0.folder != nil && $0.view.grid.urls.count == 20 })
            else {
                print("FAIL: incomplete fixture")
                return
            }
            for box in boxes {
                box.view.layoutSubtreeIfNeeded()
                box.window.displayIfNeeded()
            }
            let screen = NSScreen.screens[0]
            let elapsed = Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - start) / 1e6
            let cells = boxes.compactMap { $0.view.grid.scroll.documentView as? NSCollectionView }
                .reduce(0) { $0 + $1.visibleItems().count }
            print(
                "SETUP style=\(style) screen=\(screen.frame.size) scale=\(screen.backingScaleFactor) maxHz=\(screen.maximumFramesPerSecond) reduced=\(NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency) cells=\(cells) restoreMs=\(Int(elapsed))"
            )
            fflush(nil)
            try? await Task.sleep(for: .seconds(warm))
            let began = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
            let cpu = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
            var samples = [Double]()
            var onSpace = 0
            var visible = 0
            var seconds = 0
            while seconds < duration {
                let step = min(5, duration - seconds)
                try? await Task.sleep(for: .seconds(step))
                seconds += step
                var info = rusage_info_v4()
                let status = withUnsafeMutablePointer(to: &info) { ptr in
                    ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                        proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
                    }
                }
                guard status == 0 else {
                    print("FAIL: proc_pid_rusage")
                    return
                }
                samples.append(Double(info.ri_phys_footprint) / 1_048_576)
                if boxes.allSatisfy({ $0.window.isOnActiveSpace }) { onSpace += 1 }
                if boxes.allSatisfy({
                    $0.window.isOnActiveSpace && $0.window.occlusionState.contains(.visible)
                }) {
                    visible += 1
                }
                if seconds % 60 == 0 {
                    print("SAMPLE seconds=\(seconds) footprintMiB=\(samples.last!)")
                    fflush(nil)
                }
            }
            let cpuElapsed = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - cpu
            let total = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - began
            let percent = 100 * Double(cpuElapsed) / Double(total)
            let measured = Double(total) / 1e9
            let average = samples.reduce(0, +) / Double(samples.count)
            print(
                "RESULT style=\(style) warm=\(warm) seconds=\(seconds) elapsed=\(measured) samples=\(samples.count) onSpace=\(onSpace) visible=\(visible) cpuPercent=\(percent) meanMiB=\(average) peakMiB=\(samples.max()!)"
            )
        }
    }
#endif
