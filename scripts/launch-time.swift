// Run from the project root after scripts/package.sh. Each launch uses disposable test data.
import AppKit
import Darwin

let executable = URL(fileURLWithPath: "dist/DeskBox.app/Contents/MacOS/DeskBox")
var times = [Double]()
for _ in 1...5 {
    let app = Process()
    app.executableURL = executable
    app.arguments = ["--smoke-test"]
    app.standardOutput = FileHandle.nullDevice
    let start = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
    try app.run()
    var elapsed: Double?
    while app.isRunning && clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - start < 3_000_000_000 {
        if NSRunningApplication(processIdentifier: app.processIdentifier)?.isFinishedLaunching == true {
            elapsed = Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - start) / 1e6
            break
        }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.002))
    }
    app.waitUntilExit()
    guard let elapsed, app.terminationStatus == 0 else {
        print("FAIL: app did not finish launching or the isolated smoke test failed")
        exit(1)
    }
    times.append(elapsed)
    print(String(format: "Launch %d  %.2f ms", times.count, elapsed))
}
print(String(format: "Median  %.2f ms", times.sorted()[times.count / 2]))
