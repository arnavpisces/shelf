// Measure new processes, never close an existing instance. Run from an idle
// desktop. This measures main window registration, not when artwork or video is ready.
import AppKit

@main struct Launch {
    @MainActor static func main() async throws {
        let paths = Array(CommandLine.arguments.dropFirst())
        let runs = Int(ProcessInfo.processInfo.environment["RUNS"] ?? "5")!
        guard !paths.isEmpty else { print("Pass absolute paths to the two .app bundles"); return }
        for i in 0..<runs {
            let order = i % 2 == 0 ? paths : Array(paths.reversed())
            for path in order {
                let url = URL(fileURLWithPath:path)
                let prior = Set(NSWorkspace.shared.runningApplications.map(\.processIdentifier))
                let config = NSWorkspace.OpenConfiguration()
                config.createsNewApplicationInstance = true
                config.activates = false
                let start = ContinuousClock.now
                let app = try await NSWorkspace.shared.openApplication(at:url, configuration:config)
                let launch = Int(start.duration(to:.now) / .milliseconds(1))
                let pid = app.processIdentifier
                guard !prior.contains(pid) else { print("Existing process reused, skipping"); return }
                var ms = -1
                while !app.isTerminated && start.duration(to:.now) < .seconds(12) {
                    let windows = CGWindowListCopyWindowInfo([.optionAll,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
                    if windows.contains(where:{ item in
                        guard item["kCGWindowOwnerPID"] as? Int == Int(pid), item["kCGWindowLayer"] as? Int == 0,
                              let rect = item["kCGWindowBounds"] as? [String:Double] else { return false }
                        return (rect["Width"] ?? 0) >= 600 && (rect["Height"] ?? 0) >= 400
                    }) {
                        ms = Int(start.duration(to:.now) / .milliseconds(1))
                        break
                    }
                    try await Task.sleep(for:.milliseconds(10))
                }
                print(url.lastPathComponent, i+1, ms, "ms", "workspace",launch)
                fflush(stdout)
                try await Task.sleep(for:.seconds(2))
                if !app.isTerminated { app.terminate() }
                for _ in 0..<40 where !app.isTerminated { try await Task.sleep(for:.milliseconds(100)) }
                if !app.isTerminated || ms < 0 { print("No usable sample. Stop."); return }
                try await Task.sleep(for:.seconds(1))
            }
        }
    }
}
