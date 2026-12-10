import Foundation

/// A denied metadata lookup must never be mistaken for an already deleted file.
nonisolated enum CleanupFiles {
    static let finderURLsKey = "FalconCleanerFinderURLs"

    static func uniqueTargets(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        let unique = urls.filter { seen.insert($0.standardizedFileURL.path).inserted }
        return unique.filter { url in
            !unique.contains { other in
                url.standardizedFileURL.path.hasPrefix(other.standardizedFileURL.path + "/")
            }
        }
    }

    static func exists(_ url: URL) throws -> Bool {
        do {
            _ = try FileManager.default.attributesOfItem(atPath: url.path)
            return true
        } catch let error as NSError {
            if error.domain == NSCocoaErrorDomain, error.code == NSFileReadNoSuchFileError { return false }
            throw error
        }
    }

    @discardableResult
    static func moveToTrash(_ targets: [URL], stopOnFailureOf primaryTarget: URL? = nil, using trash: (URL) throws -> Void) throws -> Bool {
        var movedAny = false
        var failures: [String] = []
        var finderURLs: [URL] = []
        for url in targets {
            do {
                guard try exists(url) else { continue }
                try trash(url)
                if try exists(url) {
                    throw NSError(domain: "FalconCleaner", code: 1, userInfo: [
                        NSLocalizedDescriptionKey: "The item is still in its original location."
                    ])
                }
                movedAny = true
            } catch {
                var message = "\(url.path): \(error.localizedDescription)"
                if url.pathExtension.caseInsensitiveCompare("app") == .orderedSame,
                   isPermissionError(error as NSError) {
                    finderURLs.append(url)
                    let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
                    if attributes?[.type] as? FileAttributeType == .typeDirectory,
                       !FileManager.default.isWritableFile(atPath: url.path) {
                        message += "\nThis app bundle is not writable by your account. Allowing access to Applications does not change its file permissions. Move the app to the Trash in Finder; macOS may request administrator approval."
                    } else {
                        message += "\nFolder access does not override macOS file permissions or app protection. Try moving this app to the Trash in Finder. If macOS blocked Falcon Cleaner, check App Management in System Settings → Privacy & Security."
                    }
                }
                if url == primaryTarget {
                    message += "\nCleanup stopped for this app. Its remaining related files were left untouched."
                }
                failures.append(message)
                if url == primaryTarget { break }
            }
        }
        if !failures.isEmpty {
            throw NSError(domain: "FalconCleaner", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Some items could not be moved to the Trash. Items already moved can be restored from the Trash.\n\n" + failures.joined(separator: "\n\n"),
                finderURLsKey: finderURLs
            ])
        }
        return movedAny
    }

    private static func isPermissionError(_ error: NSError) -> Bool {
        switch (error.domain, error.code) {
        case (NSCocoaErrorDomain, NSFileReadNoPermissionError),
             (NSCocoaErrorDomain, NSFileWriteNoPermissionError),
             (NSPOSIXErrorDomain, Int(EACCES)),
             (NSPOSIXErrorDomain, Int(EPERM)):
            return true
        default:
            guard let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError else { return false }
            return isPermissionError(underlying)
        }
    }
}
