import Foundation
import AppKit
import SwiftUI
import Combine

@MainActor
final class CleanupSectionViewModel: ObservableObject {
    @Published private(set) var itemsBySection: [CleanupSection: [CleanupItem]] = [:]
    @Published private(set) var hasScannedSections: Set<CleanupSection> = []
    @Published private(set) var scanningSections: Set<CleanupSection> = []
    @Published var selectedIDsBySection: [CleanupSection: Set<String>] = [:]
    @Published var searchTextBySection: [CleanupSection: String] = [:]
    @Published var sortOption: SortOption = .size
    @Published var isCleaning: Bool = false
    @Published var progressMessage: String = ""
    @Published var cleanupErrorMessage: String?
    @Published private(set) var cleanupFinderURLs: [URL] = []

    func isScanning(_ section: CleanupSection) -> Bool {
        scanningSections.contains(section)
    }

    func hasScanned(_ section: CleanupSection) -> Bool {
        hasScannedSections.contains(section)
    }

    func allItems(for section: CleanupSection) -> [CleanupItem] {
        itemsBySection[section] ?? []
    }

    func searchText(for section: CleanupSection) -> String {
        searchTextBySection[section] ?? ""
    }

    func searchTextBinding(for section: CleanupSection) -> Binding<String> {
        Binding(
            get: { self.searchTextBySection[section] ?? "" },
            set: { self.searchTextBySection[section] = $0 }
        )
    }

    func items(for section: CleanupSection) -> [CleanupItem] {
        let base = itemsBySection[section] ?? []
        let query = searchText(for: section).trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered: [CleanupItem]
        if query.isEmpty {
            filtered = base
        } else {
            filtered = base.filter { item in
                item.name.localizedCaseInsensitiveContains(query)
                    || item.subtitle.localizedCaseInsensitiveContains(query)
                    || item.details.localizedCaseInsensitiveContains(query)
                    || (item.badgeText?.localizedCaseInsensitiveContains(query) ?? false)
            }
        }

        switch sortOption {
        case .size:
            return filtered.sorted {
                $0.size != $1.size
                    ? $0.size > $1.size
                    : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        case .name:
            return filtered.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        }
    }

    func totalSize(for section: CleanupSection) -> Int64 {
        (itemsBySection[section] ?? []).reduce(0) { $0 + $1.size }
    }

    func selectedIDs(for section: CleanupSection) -> Set<String> {
        selectedIDsBySection[section] ?? []
    }

    func selectedItems(for section: CleanupSection) -> [CleanupItem] {
        let selected = selectedIDs(for: section)
        return (itemsBySection[section] ?? []).filter { selected.contains($0.id) }
    }

    func selectedSize(for section: CleanupSection) -> Int64 {
        selectedItems(for: section).reduce(0) { $0 + $1.size }
    }

    func scanIfNeeded(section: CleanupSection, onAvailabilityChange: ((Bool) -> Void)? = nil) async {
        guard !hasScannedSections.contains(section), !scanningSections.contains(section) else { return }
        await scan(section: section, onAvailabilityChange: onAvailabilityChange)
    }

    func scan(section: CleanupSection, onAvailabilityChange: ((Bool) -> Void)? = nil) async {
        guard !scanningSections.contains(section), !isCleaning else { return }
        scanningSections.insert(section)
        defer { scanningSections.remove(section) }

        let scanned = await Task.detached {
            await CleanupScanner.shared.scan(section: section)
        }.value

        guard !Task.isCancelled else { return }

        let survivingIDs = Set(scanned.map { $0.id })
        let previousSelection = selectedIDsBySection[section] ?? []
        selectedIDsBySection[section] = previousSelection.intersection(survivingIDs)
        itemsBySection[section] = scanned
        hasScannedSections.insert(section)
        onAvailabilityChange?(!scanned.isEmpty)
    }

    func toggleSelection(for id: String, in section: CleanupSection) {
        var set = selectedIDsBySection[section] ?? []
        if set.contains(id) {
            set.remove(id)
        } else {
            set.insert(id)
        }
        selectedIDsBySection[section] = set
    }

    func selectAll(in section: CleanupSection) {
        selectedIDsBySection[section] = Set(items(for: section).map { $0.id })
    }

    func deselectAll(in section: CleanupSection) {
        selectedIDsBySection[section] = []
    }

    func cleanupSelected(in section: CleanupSection, onAvailabilityChange: ((Bool) -> Void)? = nil) async {
        guard !isCleaning, !isScanning(section) else { return }
        let targets = selectedItems(for: section)
        guard !targets.isEmpty else { return }

        isCleaning = true
        cleanupErrorMessage = nil
        cleanupFinderURLs = []

        var failed: [String] = []
        var trashedAny = false
        var removedDirectlyAny = false
        var needsRescan = false

        for item in targets {
            progressMessage = "Cleaning up \(item.name)..."
            do {
                let outcome = try await Task.detached {
                    try await CleanupManager.shared.clean(item: item)
                }.value
                trashedAny = trashedAny || outcome.movedToTrash
                removedDirectlyAny = removedDirectlyAny || outcome.removedDirectly
                needsRescan = needsRescan || outcome.shouldRescan

                var list = itemsBySection[section] ?? []
                list.removeAll { $0.id == item.id }
                itemsBySection[section] = list

                var selected = selectedIDsBySection[section] ?? []
                selected.remove(item.id)
                selectedIDsBySection[section] = selected
            } catch {
                let finderURLs = (error as NSError).userInfo[CleanupFiles.finderURLsKey] as? [URL] ?? []
                for url in finderURLs where !cleanupFinderURLs.contains(url) {
                    cleanupFinderURLs.append(url)
                }
                failed.append("\(item.name): \(error.localizedDescription)")
            }
        }

        isCleaning = false

        if needsRescan {
            await scan(section: section, onAvailabilityChange: onAvailabilityChange)
        } else {
            let remaining = !(itemsBySection[section] ?? []).isEmpty
            onAvailabilityChange?(remaining)
        }

        if !failed.isEmpty {
            progressMessage = "Cleanup needs attention."
            cleanupErrorMessage = failed.joined(separator: "\n\n")
        } else if trashedAny && removedDirectlyAny {
            progressMessage = "Cleanup finished! Moved files to the Trash and ran cleanup commands."
        } else if trashedAny {
            progressMessage = "Moved to the Trash. Empty the Trash to free up the space."
        } else if removedDirectlyAny {
            progressMessage = "Cleanup finished!"
        } else {
            progressMessage = "Selected items were already absent."
        }
    }

    func showCleanupItemsInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting(cleanupFinderURLs)
    }
}
