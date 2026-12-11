import Foundation

/// Lists directory contents for the Disk browser — current level only, no recursion.
nonisolated final class DiskScanner: Sendable {
    static let shared = DiskScanner()
    private var fileManager: FileManager { .default }

    /// Immediate contents of a directory (hidden files skipped), folders first then alphabetical.
    /// Files carry their byte size; folders carry the count of their immediate items. Nothing is
    /// traversed recursively, so this is fast and bounded regardless of how large the tree is.
    func listDirectory(_ url: URL) throws -> [DiskEntry] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .totalFileAllocatedSizeKey, .contentModificationDateKey]
        let contents = try fileManager.contentsOfDirectory(
            at: url, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        )

        var entries: [DiskEntry] = []
        for itemURL in contents {
            let values = try? itemURL.resourceValues(forKeys: Set(keys))
            let isDirectory = values?.isDirectory ?? itemURL.hasDirectoryPath

            if isDirectory {
                // Immediate item count (shown in its own column) + a cached recursive size if
                // the folder's mod date is unchanged.
                let modDate = values?.contentModificationDate
                let count = (try? fileManager.contentsOfDirectory(
                    at: itemURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
                ))?.count
                let cachedSize = count.flatMap { _ in
                    FolderSizeCache.shared.cachedSize(for: itemURL.path, modDate: modDate)
                }
                entries.append(DiskEntry(url: itemURL, name: itemURL.lastPathComponent,
                                         isDirectory: true, size: nil, itemCount: count,
                                         folderSize: cachedSize))
            } else {
                let fileSize = (values?.totalFileAllocatedSize ?? values?.fileSize).map(Int64.init)
                entries.append(DiskEntry(url: itemURL, name: itemURL.lastPathComponent,
                                         isDirectory: false, size: fileSize, itemCount: nil))
            }
        }

        return entries.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    /// Recursive allocated size of a directory. The scan deliberately yields between small I/O
    /// batches so antivirus/Spotlight and the UI are not starved by a long directory walk.
    func directorySize(_ url: URL, isCancelled: @Sendable () -> Bool = { false }) async -> Int64? {
#if !APPSTORE
        if let size = await directorySizeUsingDU(url, isCancelled: isCancelled) {
            return size
        }
#endif
        guard !isCancelled() else { return nil }

        let keys: Set<URLResourceKey> = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .volumeIdentifierKey]
        let rootVolumeID = (try? url.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
        // Count everything the way Finder's "Get Info" does: include hidden files (e.g.
        // ~/.orbstack, ~/.docker, caches) and the contents of packages/.app bundles. Skipping
        // them badly under-reports folder sizes.
        var incomplete = false
        guard let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: Array(keys),
            options: [],
            errorHandler: { _, _ in
                incomplete = true
                return false
            }
        ) else { return nil }

        var size: Int64 = 0
        var counter = 0
        let maxFiles = 3_000_000
        var stop = false
        while !stop {
            autoreleasepool {
                guard let fileURL = enumerator.nextObject() as? URL else { stop = true; return }
                counter += 1
                if counter > maxFiles || (counter & 0x1FF == 0 && isCancelled()) {
                    incomplete = true
                    stop = true
                    return
                }
                guard let values = try? fileURL.resourceValues(forKeys: keys) else {
                    incomplete = true
                    stop = true
                    return
                }
                if let rootVolumeID,
                   let itemVolumeID = values.volumeIdentifier as? NSObject,
                   !itemVolumeID.isEqual(rootVolumeID) {
                    enumerator.skipDescendants()
                    return
                }
                if values.isRegularFile == true {
                    guard let allocatedSize = values.totalFileAllocatedSize ?? values.fileAllocatedSize else {
                        incomplete = true
                        stop = true
                        return
                    }
                    size += Int64(allocatedSize)
                }
            }
            if (counter & 0x7FF) == 0 {
                try? await Task.sleep(nanoseconds: 5_000_000)
                if isCancelled() { stop = true }
            }
        }
        return incomplete || isCancelled() ? nil : size
    }

#if !APPSTORE
    private func directorySizeUsingDU(_ url: URL, isCancelled: @Sendable () -> Bool) async -> Int64? {
        if isCancelled() { return nil }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/du")
        process.arguments = ["-skx", url.path]

        let output = Pipe()
        process.standardOutput = output
        // A large number of unreadable directories can fill an unread stderr pipe.
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        while process.isRunning {
            if isCancelled() {
                process.terminate()
                process.waitUntilExit()
                return nil
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }

        guard process.terminationStatus == 0 else { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        guard let kilobytesText = text.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).first,
              let kilobytes = Int64(kilobytesText) else {
            return nil
        }
        return kilobytes * 1024
    }
#endif
}
