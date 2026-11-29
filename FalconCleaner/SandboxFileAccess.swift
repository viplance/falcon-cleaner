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

    @discardableResult
    func authorize(directory: URL, choosingHomebrew: Bool = false) async throws -> URL {
        if !choosingHomebrew, directories.contains(where: { Self.contains(directory, in: $0) }) { return directory }
        let panel = NSOpenPanel()
        panel.title = "Allow Access to \(directory.lastPathComponent)"
        panel.message = "Select \(directory.path) and click Allow Access. Access lasts until you quit Falcon Cleaner."
        if choosingHomebrew {
            panel.title = "Allow Access to Homebrew"
            panel.message = "Select your Homebrew installation folder, usually /opt/homebrew or /usr/local, to list installed packages."
        }
        panel.prompt = "Allow Access"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.showsHiddenFiles = true
        panel.directoryURL = directory.deletingLastPathComponent()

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
        guard choosingHomebrew || chosen.standardizedFileURL.path == directory.standardizedFileURL.path else {
            throw NSError(domain: "FalconCleaner", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "Access was not granted. Choose the folder \(directory.path) and try again."
            ])
        }
        if choosingHomebrew {
            let hasPackages = ["Cellar", "Caskroom"].contains { folder in
                var isDirectory: ObjCBool = false
                return FileManager.default.fileExists(atPath: chosen.appendingPathComponent(folder).path,
                                                      isDirectory: &isDirectory) && isDirectory.boolValue
            }
            guard hasPackages else {
                throw NSError(domain: "FalconCleaner", code: 3, userInfo: [
                    NSLocalizedDescriptionKey: "Choose a Homebrew installation folder containing Cellar or Caskroom."
                ])
            }
        }
        // The panel grants access even when a separate scope need not be started.
        // Retain the exact returned URL rather than reconstructing it from its path.
        _ = chosen.startAccessingSecurityScopedResource()
        directories.append(chosen)
        return chosen
    }

    nonisolated static func contains(_ url: URL, in directory: URL) -> Bool {
        let path = url.standardizedFileURL.path
        let root = directory.standardizedFileURL.path
        return path == root || path.hasPrefix(root == "/" ? root : root + "/")
    }
}
#endif
