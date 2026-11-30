import Foundation
import SwiftUI
import Combine

@MainActor
final class DiskBrowserViewModel: ObservableObject {
    @Published var currentURL: URL
    @Published var entries: [DiskEntry] = []
    @Published var sortOption: SortOption = .size
    @Published var selected: Set<String> = []

    /// Entries sorted by the chosen option (folders' sizes fill in as they are computed).
    var visibleEntries: [DiskEntry] {
        switch sortOption {
        case .size:
            return entries.sorted {
                let a = sortKey($0), b = sortKey($1)
                return a != b ? a > b : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        case .name:
            return entries.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    private func sortKey(_ entry: DiskEntry) -> Int64 {
        if let folderSize = entry.folderSize { return folderSize }
        if let size = entry.size { return size }
        return -1   // folder size not computed yet — keep at the bottom until it arrives
    }
    @Published var isLoading = false
    @Published var isDeleting = false
    @Published private(set) var isRefreshing = false
    @Published var isCalculatingSizes = false
    @Published var currentSizingFolderID: String?
    @Published var statusMessage = ""
    @Published private(set) var folderReadError: String?
    @Published private(set) var isChoosingFolder = false

    private let homeURL: URL
    private var sizeTask: Task<Void, Never>?
    private var sizeScanID = UUID()
    private var loadTask: Task<Void, Never>?
    private var loadID = UUID()

    init() {
#if APPSTORE
        let home = SandboxFileAccess.userHomeURL
#else
        let home = FileManager.default.homeDirectoryForCurrentUser
#endif
        homeURL = home
        currentURL = home
    }

    var canGoUp: Bool { currentURL.path != "/" }

    var requiresFolderAccess: Bool {
#if APPSTORE
        !SandboxFileAccess.shared.hasAccess(to: currentURL)
#else
        false
#endif
    }

#if APPSTORE
    func chooseFolder() async {
        guard !isChoosingFolder, !isDeleting else { return }
        isChoosingFolder = true
        defer { isChoosingFolder = false }
        do {
            let chosen = try await SandboxFileAccess.shared.chooseDirectory(startingAt: currentURL)
            FolderSizeCache.shared.invalidate(under: chosen)
            navigate(to: chosen)
        } catch is CancellationError {
            return
        } catch {
            statusMessage = error.localizedDescription
        }
    }
#endif

    /// Auto-sizing is limited to the user's home subtree. Elsewhere (/, /System, /Users of
    /// other accounts) recursive sizing scans the entire disk via firmlinks and is anyway
    /// permission-limited, so we only show item counts there.
    var isWithinHome: Bool {
        let home = homeURL.path
        return currentURL.path == home || currentURL.path.hasPrefix(home + "/")
    }

    /// Path components from root to the current folder, for the breadcrumb bar.
    /// Built from `pathComponents` (finite) — a previous while-loop version could spin
    /// forever on some URLs, blowing up memory and hanging the UI.
    var breadcrumbs: [(name: String, url: URL)] {
        let components = currentURL.standardizedFileURL.pathComponents  // ["/", "Users", "me", …]
        var result: [(name: String, url: URL)] = []
        var url = URL(fileURLWithPath: "/")
        for (index, component) in components.enumerated() {
            if index == 0 {
                result.append(("Macintosh HD", url))
            } else {
                url.appendPathComponent(component)
                result.append((component, url))
            }
        }
        return result
    }

    func refresh() {
        guard !isLoading, !isDeleting, !isRefreshing, !isChoosingFolder else { return }
        load(preservingSelection: true, invalidateSizes: true)
    }

    func load(preservingSelection: Bool = false, invalidateSizes: Bool = false) {
        loadTask?.cancel()
        cancelSizeCalculation()
        loadID = UUID()
        let requestID = loadID
        if !preservingSelection { selected.removeAll() }
        statusMessage = ""
        folderReadError = nil
        if requiresFolderAccess {
            entries = []
            selected.removeAll()
            isLoading = false
            loadTask = nil
            return
        }
        isLoading = true
        isRefreshing = invalidateSizes
        let url = currentURL
        if invalidateSizes { FolderSizeCache.shared.invalidate(under: url) }
        loadTask = Task {
            let result = await Task.detached { Result { try DiskScanner.shared.listDirectory(url) } }.value
            guard !Task.isCancelled, self.loadID == requestID else { return }
            self.isLoading = false
            self.loadTask = nil
            switch result {
            case .success(let list):
                self.entries = list
                self.selected.formIntersection(Set(list.map { $0.id }))
                // Keep automatic sizing inside the home tree, where it won't walk the entire disk.
                if self.isWithinHome {
                    self.calculateSizes()
                } else {
                    self.isRefreshing = false
                }
            case .failure(let error):
                self.folderReadError = error.localizedDescription
                self.entries = []
                self.selected.removeAll()
                self.isRefreshing = false
            }
        }
    }

    /// Computes recursive sizes for the folders currently shown automatically in the background.
    /// The task starts after the folder list has had a chance to render, then walks one folder at
    /// a time with throttled I/O in `DiskScanner`.
    func calculateSizes() {
        sizeTask?.cancel()
        sizeScanID = UUID()
        let scanID = sizeScanID
        let folders = entries.filter { $0.itemCount != nil && $0.folderSize == nil }.map { ($0.id, $0.url) }
        guard !folders.isEmpty else {
            isCalculatingSizes = false
            isRefreshing = false
            return
        }
        isCalculatingSizes = true
        sizeTask = Task.detached(priority: .background) { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            if Task.isCancelled { return }
            for (id, url) in folders {
                if Task.isCancelled { break }
                await MainActor.run { [weak self] in
                    guard let self, self.sizeScanID == scanID else { return }
                    self.currentSizingFolderID = id
                }
                let modDate = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                let size = await DiskScanner.shared.directorySize(url, isCancelled: { Task.isCancelled })
                if Task.isCancelled { break }
                await MainActor.run { [weak self] in
                    guard let self, self.sizeScanID == scanID else { return }
                    self.currentSizingFolderID = nil
                    guard let size else { return }
                    // Commit the cache only while this scan is current. A cancelled scan
                    // must not repopulate entries invalidated by a newer refresh.
                    FolderSizeCache.shared.store(size, for: url.path, modDate: modDate)
                    if let index = self.entries.firstIndex(where: { $0.id == id }) {
                        self.entries[index].folderSize = size
                    }
                }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            await MainActor.run { [weak self] in
                guard let self, self.sizeScanID == scanID else { return }
                self.isCalculatingSizes = false
                self.currentSizingFolderID = nil
                self.isRefreshing = false
            }
        }
    }

    func cancelSizeCalculation() {
        sizeTask?.cancel()
        sizeScanID = UUID()
        isCalculatingSizes = false
        currentSizingFolderID = nil
        isRefreshing = false
    }

    func cancelLoading() {
        loadTask?.cancel()
        loadTask = nil
        loadID = UUID()
        isLoading = false
        cancelSizeCalculation()
    }

    func open(_ entry: DiskEntry) {
        guard entry.isDirectory else { return }
        navigate(to: entry.url)
    }

    func navigate(to url: URL) {
        guard !isDeleting else { return }
        currentURL = url
        load()
    }

    func goUp() {
        guard canGoUp else { return }
        navigate(to: currentURL.deletingLastPathComponent())
    }

    func goHome() {
        navigate(to: homeURL)
    }

    func toggleSelection(_ id: String) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }

    func deselectAll() {
        selected.removeAll()
    }

    func deleteSelected(/* permanently: Bool = false */) async {
        guard !isLoading, !isDeleting, !isRefreshing, !isChoosingFolder else { return }
        let targets = entries.filter { selected.contains($0.id) }
        guard !targets.isEmpty else { return }
        isDeleting = true
#if APPSTORE
        do {
            try await SandboxFileAccess.shared.authorize(directory: currentURL)
        } catch is CancellationError {
            isDeleting = false
            statusMessage = "Access cancelled. Selected items were not removed."
            return
        } catch {
            isDeleting = false
            statusMessage = error.localizedDescription
            return
        }
#endif
        var failed: [String] = []
        for entry in targets {
            do {
                /* Permanent deletion temporarily disabled.
                if permanently {
                    try FileManager.default.removeItem(at: entry.url)
                }
                */
                try FileManager.default.trashItem(at: entry.url, resultingItemURL: nil)
            } catch {
                failed.append("\(entry.name): \(error.localizedDescription)")
            }
        }
        isDeleting = false
        load(preservingSelection: true)
        if !failed.isEmpty {
            // let action = permanently ? "delete permanently" : "move to Trash"
            let action = "move to Trash"
            statusMessage = "Could not \(action): \(failed.joined(separator: ", "))"
        }
    }
}
