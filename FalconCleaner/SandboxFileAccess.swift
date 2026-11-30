import AppKit
import Darwin

#if APPSTORE
/// Keep Powerbox grants alive for this session. No access is assumed on the next launch.
@MainActor
final class SandboxFileAccess {
    static let shared = SandboxFileAccess()
    private var directories: [URL] = []

    nonisolated static var userHomeURL: URL {
        // NSHomeDirectory() points at our container in a sandboxed process.
        guard let path = getpwuid(getuid())?.pointee.pw_dir else {
            return FileManager.default.homeDirectoryForCurrentUser
        }
        return URL(fileURLWithPath: String(cString: path), isDirectory: true)
    }

    static var userLibraryURL: URL { userHomeURL.appendingPathComponent("Library", isDirectory: true) }

    func hasAccess(to directory: URL) -> Bool {
        directories.contains { Self.contains(directory, in: $0) }
    }

    func chooseDirectory(startingAt directory: URL) async throws -> URL {
        let chosen = try await selectDirectory(
            title: "Choose a Folder for Disk",
            message: "Select \(directory.path) or another folder you want to browse. Access lasts until you quit Falcon Cleaner.",
            startingAt: directory.deletingLastPathComponent()
        )
        retainAccess(to: chosen)
        return chosen
    }

    @discardableResult
    func authorize(directory: URL, choosingHomebrew: Bool = false) async throws -> URL {
        if !choosingHomebrew, hasAccess(to: directory) { return directory }
        let chosen = try await selectDirectory(
            title: choosingHomebrew ? "Allow Access to Homebrew" : "Allow Access to \(directory.lastPathComponent)",
            message: choosingHomebrew
                ? "Select your Homebrew installation folder (usually \(directory.path)) to list installed packages. Access lasts until you quit Falcon Cleaner."
                : "Select \(directory.path) and click Allow Access. Access lasts until you quit Falcon Cleaner.",
            startingAt: directory.deletingLastPathComponent()
        )
        guard choosingHomebrew || chosen.standardizedFileURL.path == directory.standardizedFileURL.path else {
            throw NSError(domain: "FalconCleaner", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "Access was not granted. Choose the folder \(directory.path) and try again."
            ])
        }
        if choosingHomebrew {
            let hasBrew = FileManager.default.fileExists(atPath: chosen.appendingPathComponent("bin/brew").path)
            let hasPackages = ["Cellar", "Caskroom"].contains { folder in
                var isDirectory: ObjCBool = false
                return FileManager.default.fileExists(atPath: chosen.appendingPathComponent(folder).path,
                                                      isDirectory: &isDirectory) && isDirectory.boolValue
            }
            guard hasBrew || hasPackages else {
                throw NSError(domain: "FalconCleaner", code: 3, userInfo: [
                    NSLocalizedDescriptionKey: "Choose a Homebrew installation folder containing bin/brew, Cellar, or Caskroom."
                ])
            }
        }
        retainAccess(to: chosen)
        return chosen
    }

    private func selectDirectory(title: String, message: String, startingAt directory: URL) async throws -> URL {
        let panel = NSOpenPanel()
        panel.title = title
        panel.message = message
        panel.prompt = "Allow Access"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.showsHiddenFiles = true
        panel.directoryURL = directory

        let response = await withCheckedContinuation { continuation in
            let complete: (NSApplication.ModalResponse) -> Void = {
                continuation.resume(returning: $0)
            }
            if let window = NSApp.keyWindow ?? NSApp.mainWindow, window.attachedSheet == nil {
                panel.beginSheetModal(for: window, completionHandler: complete)
            } else {
                panel.begin(completionHandler: complete)
            }
        }
        guard response == .OK, let chosen = panel.url else { throw CancellationError() }
        return chosen
    }

    private func retainAccess(to chosen: URL) {
        // The panel grants access even when a separate scope need not be started.
        // Retain the exact returned URL rather than reconstructing it from its path.
        _ = chosen.startAccessingSecurityScopedResource()
        directories.append(chosen)
    }

    nonisolated static func contains(_ url: URL, in directory: URL) -> Bool {
        let path = url.standardizedFileURL.path
        let root = directory.standardizedFileURL.path
        return path == root || path.hasPrefix(root == "/" ? root : root + "/")
    }
}
#endif
