import Foundation
import AppKit

nonisolated struct CleanupOutcome: Sendable {
    let movedToTrash: Bool
    let removedDirectly: Bool
    let shouldRescan: Bool
}

nonisolated final class CleanupManager: Sendable {
    static let shared = CleanupManager()

    private init() {}

    func clean(item: CleanupItem) async throws -> CleanupOutcome {
#if APPSTORE
        throw cleanupError("This cleanup action is not available in the App Store build.")
#else
        switch item.action {
        case .trash(let urls):
            let moved = try trashTargets(urls)
            return CleanupOutcome(movedToTrash: moved, removedDirectly: false, shouldRescan: false)

        case .deleteSimRuntime(let uuid):
            try runSimctl(arguments: ["runtime", "delete", uuid], itemName: item.name)
            return CleanupOutcome(movedToTrash: false, removedDirectly: true, shouldRescan: false)

        case .deleteSimDevice(let udid):
            try runSimctl(arguments: ["delete", udid], itemName: item.name)
            return CleanupOutcome(movedToTrash: false, removedDirectly: true, shouldRescan: false)

        case .deleteUnavailableSimDevices:
            try runSimctl(arguments: ["delete", "unavailable"], itemName: item.name)
            return CleanupOutcome(movedToTrash: false, removedDirectly: true, shouldRescan: false)

        case .deletePreviewSimDevices:
            if (try? runSimctl(arguments: ["--set", "previews", "delete", "all"], itemName: item.name)) != nil {
                return CleanupOutcome(movedToTrash: false, removedDirectly: true, shouldRescan: false)
            }
            let previewsDir = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Developer/Xcode/UserData/Previews/Simulator Devices", isDirectory: true)
            let moved = try trashTargets([previewsDir])
            return CleanupOutcome(movedToTrash: moved, removedDirectly: false, shouldRescan: false)

        case .deleteSimDyldCache(let runtimeIdentifier, let fallbackURL):
            _ = try? runSimctl(arguments: ["runtime", "dyld_shared_cache", "remove", runtimeIdentifier], itemName: item.name)
            if (try? CleanupFiles.exists(fallbackURL)) == true {
                let moved = try trashTargets([fallbackURL])
                return CleanupOutcome(movedToTrash: moved, removedDirectly: false, shouldRescan: false)
            }
            return CleanupOutcome(movedToTrash: false, removedDirectly: true, shouldRescan: false)

        case .prunePnpmStore(let pnpmPath):
            try runTool(executable: pnpmPath, arguments: ["store", "prune"], itemName: item.name)
            return CleanupOutcome(movedToTrash: false, removedDirectly: true, shouldRescan: true)

        case .cleanNpmCache(let npmPath, let fallbackURL):
            do {
                try runTool(executable: npmPath, arguments: ["cache", "clean", "--force"], itemName: item.name)
                return CleanupOutcome(movedToTrash: false, removedDirectly: true, shouldRescan: true)
            } catch {
                if (try? CleanupFiles.exists(fallbackURL)) == true {
                    let moved = try trashTargets([fallbackURL])
                    return CleanupOutcome(movedToTrash: moved, removedDirectly: false, shouldRescan: true)
                }
                throw error
            }
        }
#endif
    }

#if !APPSTORE
    private func trashTargets(_ urls: [URL]) throws -> Bool {
        let targets = CleanupFiles.uniqueTargets(urls)
        let fm = FileManager.default
        var movedAny = false
        var failedURLs: [URL] = []
        var failureMessages: [String] = []

        for url in targets {
            guard (try? CleanupFiles.exists(url)) == true else { continue }
            unlockPath(url)
            do {
                try fm.trashItem(at: url, resultingItemURL: nil)
                if (try? CleanupFiles.exists(url)) == true {
                    failedURLs.append(url)
                } else {
                    movedAny = true
                }
            } catch {
                failedURLs.append(url)
                failureMessages.append("\(url.path): \(error.localizedDescription)")
            }
        }

        if !failedURLs.isEmpty {
            _ = moveWithAppleScript(urls: failedURLs)
            var remainingURLs: [URL] = []
            for url in failedURLs {
                if (try? CleanupFiles.exists(url)) == true {
                    remainingURLs.append(url)
                } else {
                    movedAny = true
                }
            }
            if !remainingURLs.isEmpty {
                let detail = failureMessages.isEmpty
                    ? remainingURLs.map { $0.path }.joined(separator: "\n")
                    : failureMessages.joined(separator: "\n")
                throw NSError(domain: "FalconCleaner", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "Some items could not be moved to the Trash.\n\n\(detail)",
                    CleanupFiles.finderURLsKey: remainingURLs
                ])
            }
        }

        return movedAny
    }

    private func runSimctl(arguments: [String], itemName: String) throws {
        guard let simctl = CleanupScanner.resolveSimctlPath() else {
            throw cleanupError("Xcode simctl tool was not found on this Mac.")
        }
        try runTool(executable: simctl, arguments: arguments, itemName: itemName)
    }

    private func runTool(executable: String, arguments: [String], itemName: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        var env = ProcessInfo.processInfo.environment
        if env["HOME"] == nil { env["HOME"] = NSHomeDirectory() }
        let extraPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        if let currentPath = env["PATH"], !currentPath.isEmpty {
            env["PATH"] = "\(extraPath):\(currentPath)"
        } else {
            env["PATH"] = extraPath
        }
        process.environment = env

        let combinedPipe = Pipe()
        process.standardOutput = combinedPipe
        process.standardError = combinedPipe

        do {
            try process.run()
        } catch {
            throw cleanupError("Could not run cleanup command for \(itemName): \(error.localizedDescription)")
        }

        let outputData = combinedPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            let outputText = String(data: outputData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let detail = (outputText?.isEmpty == false)
                ? outputText!
                : "Command exited with status \(process.terminationStatus)."
            throw cleanupError("\(itemName): \(detail)")
        }
    }

    private func unlockPath(_ url: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/chflags")
        process.arguments = ["-R", "nouchg,nouappnd", url.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
    }

    private func moveWithAppleScript(urls: [URL]) -> Bool {
        let pathStrings = urls.map { "\"\($0.path.replacingOccurrences(of: "\"", with: "\\\""))\"" }.joined(separator: ", ")
        let scriptSource = """
        set posixPaths to {\(pathStrings)}
        tell application "Finder"
            if not running then
                launch
                delay 1
            end if
            set itemAliases to {}
            repeat with aPath in posixPaths
                try
                    set theItem to POSIX file aPath as alias
                    set end of itemAliases to theItem
                on error
                    try
                        set theItem to (aPath as POSIX file)
                        set end of itemAliases to theItem
                    end try
                end error
            end repeat

            if (count of itemAliases) is 0 then return false

            try
                delete itemAliases
                return true
            on error
                return false
            end try
        end tell
        """

        guard let script = NSAppleScript(source: scriptSource) else { return false }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        return error == nil && result.booleanValue
    }
#endif

    private func cleanupError(_ message: String) -> NSError {
        NSError(domain: "FalconCleaner", code: 1, userInfo: [
            NSLocalizedDescriptionKey: message
        ])
    }
}
