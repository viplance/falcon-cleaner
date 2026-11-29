import Foundation

/// A denied metadata lookup must never be mistaken for an already deleted file.
nonisolated enum CleanupFiles {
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
    static func moveToTrash(_ targets: [URL], using trash: (URL) throws -> Void) throws -> Bool {
        var movedAny = false
        var failures: [String] = []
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
                    message += "\nCheck that your account can move this app to the Trash. If macOS blocked Falcon Cleaner, check App Management in System Settings → Privacy & Security."
                }
                failures.append(message)
            }
        }
        if !failures.isEmpty {
            throw NSError(domain: "FalconCleaner", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Some items could not be moved to the Trash. Items already moved can be restored from the Trash.\n\n" + failures.joined(separator: "\n\n")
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
