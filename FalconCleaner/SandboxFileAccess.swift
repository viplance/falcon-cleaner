import AppKit
import Darwin

#if APPSTORE
/// Persist user-selected folder grants and keep their security scopes alive while running.
@MainActor
final class SandboxFileAccess {
    static let shared = SandboxFileAccess()
    private var directories: [URL] = []
    private let defaults: UserDefaults
    private static let bookmarksKey = "AuthorizedDirectoryBookmarks"
    private static let homebrewPathKey = "AuthorizedHomebrewPath"

    var homebrewURL: URL? {
        guard let path = defaults.string(forKey: Self.homebrewPathKey) else { return nil }
        return directories.first { $0.standardizedFileURL.path == path }
    }

    private init() {
        defaults = .standard
        let bookmarks = defaults.dictionary(forKey: Self.bookmarksKey) as? [String: Data] ?? [:]
        var restored: [String: Data] = [:]
        for (path, data) in bookmarks {
            do {
                var stale = false
                let url = try URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
                                  relativeTo: nil, bookmarkDataIsStale: &stale)
                guard url.startAccessingSecurityScopedResource() else { continue }
                do {
                    let refreshed = stale ? try url.bookmarkData(options: .withSecurityScope,
                        includingResourceValuesForKeys: nil, relativeTo: nil) : data
                    directories.append(url)
                    restored[url.standardizedFileURL.path] = refreshed
                    if defaults.string(forKey: Self.homebrewPathKey) == path {
                        defaults.set(url.standardizedFileURL.path, forKey: Self.homebrewPathKey)
                    }
                } catch {
                    url.stopAccessingSecurityScopedResource()
                }
            } catch {
                // Invalid or revoked grants will be requested again when needed.
                continue
            }
        }
        defaults.set(restored, forKey: Self.bookmarksKey)
    }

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
            message: "Select \(directory.path) or another folder you want to browse. Falcon Cleaner will remember this folder for future launches.",
            startingAt: directory.deletingLastPathComponent()
        )
        try retainAccess(to: chosen)
        return chosen
    }

    @discardableResult
    func authorize(directory: URL, choosingHomebrew: Bool = false) async throws -> URL {
        if choosingHomebrew, let saved = homebrewURL { return saved }
        if !choosingHomebrew, hasAccess(to: directory) { return directory }
        let chosen = try await selectDirectory(
            title: choosingHomebrew ? "Allow Access to Homebrew" : "Allow Access to \(directory.lastPathComponent)",
            message: choosingHomebrew
                ? "Select your Homebrew installation folder (usually \(directory.path)) to list installed packages. Falcon Cleaner will remember this folder for future launches."
                : "Select \(directory.path) and click Allow Access. Falcon Cleaner will remember this folder for future launches.",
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
        try retainAccess(to: chosen)
        if choosingHomebrew {
            defaults.set(chosen.standardizedFileURL.path, forKey: Self.homebrewPathKey)
        }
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

    private func retainAccess(to chosen: URL) throws {
        // The panel grants access even when a separate scope need not be started.
        // Retain the exact returned URL rather than reconstructing it from its path.
        let started = chosen.startAccessingSecurityScopedResource()
        do {
            let data = try chosen.bookmarkData(options: .withSecurityScope,
                                              includingResourceValuesForKeys: nil, relativeTo: nil)
            var bookmarks = defaults.dictionary(forKey: Self.bookmarksKey) as? [String: Data] ?? [:]
            bookmarks[chosen.standardizedFileURL.path] = data
            defaults.set(bookmarks, forKey: Self.bookmarksKey)
            directories.append(chosen)
        } catch {
            if started { chosen.stopAccessingSecurityScopedResource() }
            throw error
        }
    }

    nonisolated static func contains(_ url: URL, in directory: URL) -> Bool {
        let path = url.standardizedFileURL.path
        let root = directory.standardizedFileURL.path
        return path == root || path.hasPrefix(root == "/" ? root : root + "/")
    }
}
#endif
