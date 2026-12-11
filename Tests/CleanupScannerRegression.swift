import Foundation

/// Run with:
/// xcrun swiftc -module-cache-path /tmp/swift-module-cache FalconCleaner/CleanupFiles.swift FalconCleaner/CleanupItem.swift FalconCleaner/CleanupScanner.swift Tests/CleanupScannerRegression.swift -o /tmp/falcon-scanner-tests && /tmp/falcon-scanner-tests
@main
struct CleanupScannerRegression {
    static func main() throws {
        func check(_ condition: Bool, _ message: String = "", line: UInt = #line) {
            if !condition {
                fputs("FAIL line \(line): \(message)\n", stderr)
                exit(1)
            }
        }

        // 1. parseSimctlRuntimes
        let now = ISO8601DateFormatter().date(from: "2026-12-11T12:00:00Z")!
        let runtimesJSON = """
        {
          "EC595999-E322-4ADB-B012-2A18ADFDDD88": {
            "identifier": "EC595999-E322-4ADB-B012-2A18ADFDDD88",
            "platformIdentifier": "com.apple.platform.iphonesimulator",
            "runtimeIdentifier": "com.apple.CoreSimulator.SimRuntime.iOS-27-0",
            "version": "27.0",
            "build": "24A434",
            "sizeBytes": 7500000000
          },
          "9DEC49F5-F47F-44F5-BCA4-AE85601DF2D0": {
            "identifier": "9DEC49F5-F47F-44F5-BCA4-AE85601DF2D0",
            "platformIdentifier": "com.apple.platform.watchsimulator",
            "runtimeIdentifier": "com.apple.CoreSimulator.SimRuntime.watchOS-26-1",
            "version": "26.1",
            "build": "23S36",
            "sizeBytes": 3600000000,
            "lastUsedAt": "2026-02-27T10:00:00.000Z"
          },
          "58B3613D-A1D1-4CBC-8911-D5CEB2E9D675": {
            "identifier": "58B3613D-A1D1-4CBC-8911-D5CEB2E9D675",
            "platformIdentifier": "com.apple.platform.iphonesimulator",
            "runtimeIdentifier": "com.apple.CoreSimulator.SimRuntime.iOS-27-1",
            "version": "27.1",
            "build": "24A94425",
            "sizeBytes": 7300000000,
            "lastUsedAt": "2026-12-02T10:00:00Z"
          }
        }
        """.data(using: .utf8)!

        let runtimes = CleanupScanner.parseSimctlRuntimes(from: runtimesJSON, now: now)
        check(runtimes.count == 3, "Expected 3 runtimes")
        check(runtimes[0].name == "iOS 27.0 Simulator")
        check(runtimes[0].badgeText == "Never Used")
        check(runtimes[0].badgeTone == .orange)
        check(runtimes[1].name == "iOS 27.1 Simulator")
        check(runtimes[1].badgeText == nil)
        check(runtimes[2].name == "watchOS 26.1 Simulator")
        check((runtimes[2].badgeText ?? "").hasPrefix("Unused "))
        check(runtimes[2].badgeTone == .orange)

        // 2. parseSimctlDevices
        let devicesJSON = """
        {
          "devices": {
            "com.apple.CoreSimulator.SimRuntime.iOS-18-5": [
              {
                "udid": "UNAVAIL-1",
                "name": "iPhone 16",
                "isAvailable": false,
                "dataPathSize": 1200000000
              },
              {
                "udid": "UNAVAIL-2",
                "name": "iPhone 16 Pro",
                "isAvailable": false,
                "dataPathSize": 0
              }
            ],
            "com.apple.CoreSimulator.SimRuntime.iOS-26-5": [
              {
                "udid": "SMALL-AVAIL",
                "name": "iPhone 17",
                "isAvailable": true,
                "dataPathSize": 200000000
              },
              {
                "udid": "LARGE-AVAIL",
                "name": "iPhone 17 Pro",
                "isAvailable": true,
                "dataPathSize": 3100000000,
                "state": "Shutdown"
              }
            ]
          }
        }
        """.data(using: .utf8)!

        let devicesRoot = URL(fileURLWithPath: "/tmp/Devices", isDirectory: true)
        let devices = CleanupScanner.parseSimctlDevices(from: devicesJSON, devicesRootURL: devicesRoot) { url in
            url.lastPathComponent == "UNAVAIL-2" ? 800_000_000 : 0
        }
        check(devices.count == 2, "Expected 1 unavailable group + 1 large available device")
        check(devices[0].id == "simctl:devices:unavailable")
        check(devices[0].name == "Unavailable Simulators (2 devices)")
        check(devices[0].size == 2_000_000_000)
        check(devices[0].action == .deleteUnavailableSimDevices)
        check(devices[1].id == "simctl:device:LARGE-AVAIL")
        check(devices[1].name == "iPhone 17 Pro (iOS 26.5)")
        check(devices[1].size == 3_100_000_000)

        // 3. parseAerialManifest
        let manifestJSON = """
        {
          "assets": [
            { "id": "A1B2-C3D4", "accessibilityLabel": "Sonoma Horizon" },
            { "id": "EMPTY-LABEL", "accessibilityLabel": "   " }
          ]
        }
        """.data(using: .utf8)!
        let titles = CleanupScanner.parseAerialManifest(from: manifestJSON)
        check(titles["A1B2-C3D4"] == "Sonoma Horizon")
        check(titles["EMPTY-LABEL"] == nil)

        // 4. Leftover classification & protection
        check(CleanupScanner.isReverseDNSIdentifier("com.docker.docker"))
        check(CleanupScanner.isReverseDNSIdentifier("io.supabase.cli"))
        check(!CleanupScanner.isReverseDNSIdentifier("Claude"))
        check(!CleanupScanner.isReverseDNSIdentifier("com.single"))

        let installedBundleIDs: Set<String> = ["com.google.chrome", "com.openai.chat"]
        let installedAppNames: Set<String> = ["google chrome", "chatgpt", "antigravity"]

        check(!CleanupScanner.isOrphanedBundleID("com.apple.Safari", installedBundleIDs: installedBundleIDs, workspaceAppExists: { _ in false }))
        check(!CleanupScanner.isOrphanedBundleID("com.google.Chrome", installedBundleIDs: installedBundleIDs, workspaceAppExists: { _ in false }))
        check(!CleanupScanner.isOrphanedBundleID("com.google.Chrome.helper", installedBundleIDs: installedBundleIDs, workspaceAppExists: { _ in false }))
        check(!CleanupScanner.isOrphanedBundleID("com.installed.via.ls", installedBundleIDs: installedBundleIDs, workspaceAppExists: { $0 == "com.installed.via.ls" }))
        check(CleanupScanner.isOrphanedBundleID("com.docker.docker", installedBundleIDs: installedBundleIDs, workspaceAppExists: { _ in false }))

        check(CleanupScanner.isOrphanedUpdaterCache("lens-desktop-updater", installedBundleIDs: installedBundleIDs, installedAppNames: installedAppNames, workspaceAppExists: { _ in false }))
        check(CleanupScanner.isOrphanedUpdaterCache("loom-updater", installedBundleIDs: installedBundleIDs, installedAppNames: installedAppNames, workspaceAppExists: { _ in false }))
        check(!CleanupScanner.isOrphanedUpdaterCache("com.google.antigravity.ShipIt", installedBundleIDs: installedBundleIDs, installedAppNames: installedAppNames, workspaceAppExists: { _ in false }))
        check(!CleanupScanner.isOrphanedUpdaterCache("com.apple.dt.Xcode-updater", installedBundleIDs: installedBundleIDs, installedAppNames: installedAppNames, workspaceAppExists: { _ in false }))

        // 5. scanProjectArtifacts on temp fixture tree
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("fc-proj-test-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // Valid Node project with nested node_modules (nested must NOT be double-reported)
        let webProj = tempRoot.appendingPathComponent("my-web-app", isDirectory: true)
        try fm.createDirectory(at: webProj.appendingPathComponent("node_modules/pkg/node_modules", isDirectory: true), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: webProj.appendingPathComponent("package.json"))

        // Valid SwiftPM project
        let swiftProj = tempRoot.appendingPathComponent("my-swift-pkg", isDirectory: true)
        try fm.createDirectory(at: swiftProj.appendingPathComponent(".build", isDirectory: true), withIntermediateDirectories: true)
        try Data("// swift-tools-version:6.0".utf8).write(to: swiftProj.appendingPathComponent("Package.swift"))

        // Invalid node_modules without package.json marker (must NOT be reported)
        let fakeProj = tempRoot.appendingPathComponent("not-a-project", isDirectory: true)
        try fm.createDirectory(at: fakeProj.appendingPathComponent("node_modules", isDirectory: true), withIntermediateDirectories: true)

        // Small node_modules below threshold (must NOT be reported)
        let tinyProj = tempRoot.appendingPathComponent("tiny-app", isDirectory: true)
        try fm.createDirectory(at: tinyProj.appendingPathComponent("node_modules", isDirectory: true), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: tinyProj.appendingPathComponent("package.json"))

        // .git directory containing node_modules (must be skipped)
        let gitProj = tempRoot.appendingPathComponent("git-hidden", isDirectory: true)
        try fm.createDirectory(at: gitProj.appendingPathComponent(".git/node_modules", isDirectory: true), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: gitProj.appendingPathComponent(".git/package.json"))

        let artifacts = CleanupScanner.scanProjectArtifacts(
            in: [tempRoot],
            maxDepth: 5,
            minBytes: 10_000_000,
            sizeProvider: { url in
                if url.path.contains("/my-web-app/node_modules") { return 250_000_000 }
                if url.path.contains("/my-swift-pkg/.build") { return 120_000_000 }
                if url.path.contains("/not-a-project/node_modules") { return 300_000_000 }
                if url.path.contains("/tiny-app/node_modules") { return 5_000_000 }
                return 100_000_000
            },
            now: now
        )

        check(artifacts.count == 2, "Expected exactly 2 project artifacts, got \(artifacts.count)")
        check(artifacts[0].name == "my-web-app / node_modules")
        check(artifacts[0].size == 250_000_000)
        check(artifacts[1].name == "my-swift-pkg / .build")
        check(artifacts[1].size == 120_000_000)

        print("Cleanup scanner regression checks passed")
    }
}
