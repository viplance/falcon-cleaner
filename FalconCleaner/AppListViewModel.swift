import Foundation
import AppKit
import SwiftUI
import Combine

enum AppCategory: String, CaseIterable, Identifiable {
    case all = "All apps"
    case standard = "Applications"
    case other = "Other Locations"
    case brew = "Brew"
    case startup = "Startup"
    case caches = "Caches"
    case xcode = "Xcode"
    case wallpapers = "Wallpapers"
    case leftovers = "Leftovers"
    case projects = "Projects"
    case processes = "Processes"
    case disk = "Disk"
    var id: String { self.rawValue }

    var cleanupSection: CleanupSection? {
        switch self {
        case .caches: return .caches
        case .xcode: return .xcode
        case .wallpapers: return .wallpapers
        case .leftovers: return .leftovers
        case .projects: return .projects
        default: return nil
        }
    }
}

enum SortOption: String, CaseIterable, Identifiable {
    case size = "Size"
    case name = "Name"
    var id: String { self.rawValue }
}

@MainActor
class AppListViewModel: ObservableObject {
    @Published var apps: [AppInfo] = []
    @Published var selectedApps: Set<UUID> = []
    @Published var isScanning: Bool = false
    @Published var hasScanned: Bool = false
    @Published var isCleaning: Bool = false
    @Published var progressMessage: String = ""
    @Published var cleanupErrorMessage: String?
    @Published private(set) var cleanupFinderURLs: [URL] = []

    func showCleanupItemsInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting(cleanupFinderURLs)
    }
#if APPSTORE
    @Published private(set) var relatedLibraryURL: URL?
    @Published private(set) var homebrewURL: URL?
    @Published private(set) var homebrewAccessError: String?
    private var didRequestHomebrewAccess = false

    func includeHomebrew() async {
        guard !isScanning, !isCleaning, homebrewURL == nil else { return }
        isCleaning = true
        let prefix = AppScanner.detectedHomebrewPrefix() ?? AppScanner.defaultHomebrewPrefix
        await requestHomebrewAccess(at: prefix)
        isCleaning = false
        progressMessage = ""
        if homebrewURL != nil { await scan() }
    }

    private func requestHomebrewAccess(at prefix: URL) async {
        didRequestHomebrewAccess = true
        homebrewAccessError = nil
        progressMessage = "Waiting for access to Homebrew…"
        do {
            homebrewURL = try await SandboxFileAccess.shared.authorize(directory: prefix, choosingHomebrew: true)
        } catch is CancellationError {
        } catch {
            homebrewAccessError = error.localizedDescription
        }
    }

    func includeAppData() async {
        guard !isScanning, !isCleaning else { return }
        isCleaning = true
        progressMessage = "Waiting for access to app data…"
        do {
            try await SandboxFileAccess.shared.authorize(directory: SandboxFileAccess.userLibraryURL)
            relatedLibraryURL = SandboxFileAccess.userLibraryURL
            isCleaning = false
            await scan()
        } catch is CancellationError {
            progressMessage = "Access cancelled. App data will not be included."
        } catch {
            cleanupErrorMessage = error.localizedDescription
            progressMessage = "Could not access app data."
        }
        isCleaning = false
    }
#endif
    @Published var searchText: String = ""
    @Published var selectedCategory: AppCategory = .all
    @Published var sortOption: SortOption = .size
#if !APPSTORE
    @Published private(set) var isHomebrewInstalled = AppScanner.isHomebrewInstalled()
    @Published private(set) var availableCleanupSections: Set<CleanupSection> = []
    private var pendingHideCleanupSections: Set<CleanupSection> = []

    func refreshCleanupAvailability() async {
        let detected = await Task.detached {
            await CleanupScanner.shared.detectAvailableSections()
        }.value
        guard !Task.isCancelled else { return }

        let activeSection = selectedCategory.cleanupSection
        for section in CleanupSection.allCases {
            if detected.contains(section) {
                availableCleanupSections.insert(section)
                pendingHideCleanupSections.remove(section)
            } else if activeSection == section {
                pendingHideCleanupSections.insert(section)
            } else {
                availableCleanupSections.remove(section)
                pendingHideCleanupSections.remove(section)
            }
        }
    }

    func updateCleanupSectionAvailability(_ section: CleanupSection, hasItems: Bool) {
        if hasItems {
            availableCleanupSections.insert(section)
            pendingHideCleanupSections.remove(section)
        } else if selectedCategory.cleanupSection == section {
            pendingHideCleanupSections.insert(section)
        } else {
            availableCleanupSections.remove(section)
            pendingHideCleanupSections.remove(section)
        }
    }

    func pruneEmptyCleanupSections(except active: CleanupSection?) {
        let toRemove = pendingHideCleanupSections.filter { $0 != active }
        for section in toRemove {
            availableCleanupSections.remove(section)
            pendingHideCleanupSections.remove(section)
        }
    }
#endif

    var availableCategories: [AppCategory] {
        AppCategory.allCases.filter { category in
            switch category {
#if APPSTORE
            case .startup: return false
            case .brew: return homebrewURL != nil
            case .caches, .xcode, .wallpapers, .leftovers, .projects: return false
#else
            case .brew: return isHomebrewInstalled
            case .caches: return availableCleanupSections.contains(.caches)
            case .xcode: return availableCleanupSections.contains(.xcode)
            case .wallpapers: return availableCleanupSections.contains(.wallpapers)
            case .leftovers: return availableCleanupSections.contains(.leftovers)
            case .projects: return availableCleanupSections.contains(.projects)
#endif
            // Most Macs have no apps outside the standard folders; hide the empty tab.
            case .other: return apps.contains { $0.type == .registered }
            default: return true
            }
        }
    }

    var filteredApps: [AppInfo] {
        let categoryApps: [AppInfo]
        switch selectedCategory {
        case .all:
            categoryApps = apps
        case .standard:
            categoryApps = apps.filter { $0.type == .standard }
        case .other:
            categoryApps = apps.filter { $0.type == .registered }
        case .brew:
            categoryApps = apps.filter { $0.type == .brew }
        case .startup:
            categoryApps = apps.filter { $0.type == .startup }
        case .caches, .xcode, .wallpapers, .leftovers, .projects:
            categoryApps = [] // handled by CleanupSectionView, not the app list
        case .processes:
            categoryApps = [] // handled by a dedicated Processes view, not the app list
        case .disk:
            categoryApps = [] // handled by a dedicated Disk browser, not the app list
        }

        let searchedApps: [AppInfo]
        if searchText.isEmpty {
            searchedApps = categoryApps
        } else {
            searchedApps = categoryApps.filter { $0.name.localizedCaseInsensitiveContains(searchText) || ($0.bundleIdentifier?.localizedCaseInsensitiveContains(searchText) ?? false) }
        }

        return sorted(searchedApps)
    }

    private func sorted(_ apps: [AppInfo]) -> [AppInfo] {
        // Startup items have no meaningful size, so they are always sorted by name.
        let option: SortOption = selectedCategory == .startup ? .name : sortOption
        switch option {
        case .size:
            // Largest to smallest; tie-break by name for stable ordering.
            return apps.sorted {
                $0.totalSize != $1.totalSize
                    ? $0.totalSize > $1.totalSize
                    : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        case .name:
            return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }
    
    func scan() async {
        guard !isScanning, !isCleaning else { return }
        isScanning = true
        progressMessage = "Scanning for applications..."
        defer {
            isScanning = false
            progressMessage = ""
        }
#if APPSTORE
        let access = SandboxFileAccess.shared
        if homebrewURL == nil, let saved = access.homebrewURL {
            homebrewURL = saved
            didRequestHomebrewAccess = true
        }
        if access.hasAccess(to: SandboxFileAccess.userLibraryURL) {
            relatedLibraryURL = SandboxFileAccess.userLibraryURL
        }
        if selectedCategory == .all, !didRequestHomebrewAccess {
            let prefix = await Task.detached { AppScanner.detectedHomebrewPrefix() }.value
            guard !Task.isCancelled else { return }
            if let prefix, selectedCategory == .all {
                await requestHomebrewAccess(at: prefix)
                guard !Task.isCancelled else { return }
                progressMessage = "Scanning for applications..."
            }
        }
#else
        isHomebrewInstalled = await Task.detached { AppScanner.isHomebrewInstalled() }.value
        if !isHomebrewInstalled, selectedCategory == .brew {
            selectedCategory = .all
        }
        Task { await self.refreshCleanupAvailability() }
#endif
        // Task.detached guarantees the whole scan (incl. its heavy synchronous prologue)
        // runs off the main thread, so the UI never freezes.
#if APPSTORE
        let libraryURL = relatedLibraryURL
        let brewURL = homebrewURL
        let scannedApps = await Task.detached {
            await AppScanner.shared.scanInstalledApps(relatedLibraryURL: libraryURL, homebrewURL: brewURL)
        }.value
#else
        let scannedApps = await Task.detached { await AppScanner.shared.scanInstalledApps() }.value
#endif
        guard !Task.isCancelled else { return }
        // Scanning creates new UUIDs. Remap the surviving selection by bundle path.
        let selectedPaths = Set(apps.filter { selectedApps.contains($0.id) }
            .map { $0.path.standardizedFileURL.path })
        apps = scannedApps
        selectedApps = Set(scannedApps.filter { selectedPaths.contains($0.path.standardizedFileURL.path) }
            .map { $0.id })
        // Prefetch Homebrew descriptions once so hovering a package is instant.
#if !APPSTORE
        if isHomebrewInstalled {
            BrewInspector.shared.prefetchAll(apps.filter { $0.type == .brew }.map { $0.name })
        }
#endif
        // The Other Locations tab disappears when nothing is found there; fall back to All
        // so the list is never left showing an empty category.
        if selectedCategory == .other, !apps.contains(where: { $0.type == .registered }) {
            selectedCategory = .all
        }
        hasScanned = true
    }
    
    func cleanupSelected(/* permanently: Bool = false */) async {
        guard !isCleaning, !isScanning else { return }
        let appsToCleanup = apps.filter { selectedApps.contains($0.id) }
        guard !appsToCleanup.isEmpty else { return }
        isCleaning = true
        cleanupErrorMessage = nil
        cleanupFinderURLs = []
        var failed: [String] = []
        var cancelled = false

        // Only bundles and their files reach the Trash. Homebrew packages are removed by
        // `brew uninstall` and leftover entries are just unregistered, so neither can be
        // restored — the summary must not promise otherwise.
        var trashedAny = false

        for app in appsToCleanup {
            progressMessage = "Cleaning up \(app.name)..."
            do {
                // try await AppManager.shared.cleanup(app: app, permanently: permanently)
                let movedToTrash = try await AppManager.shared.cleanup(app: app)
                trashedAny = trashedAny || movedToTrash
                apps.removeAll { $0.id == app.id }
                selectedApps.remove(app.id)
            } catch is CancellationError {
                cancelled = true
                break
            } catch {
                let finderURLs = (error as NSError).userInfo[CleanupFiles.finderURLsKey] as? [URL] ?? []
                cleanupFinderURLs.append(contentsOf: finderURLs.filter { !cleanupFinderURLs.contains($0) })
                failed.append("\(app.name): \(error.localizedDescription)")
                print("Failed to clean up \(app.name): \(error)")
            }
        }

        isCleaning = false
        if !failed.isEmpty {
            progressMessage = "Cleanup needs attention."
            cleanupErrorMessage = failed.joined(separator: "\n\n")
        } else if cancelled {
            progressMessage = trashedAny
                ? "Cleanup stopped. Earlier items were moved to the Trash; remaining items are still selected."
                : "Access cancelled. Selected items were not removed."
        } else if trashedAny {
            progressMessage = "Moved to the Trash. Empty the Trash to free up the space."
        /* Permanent deletion temporarily disabled.
        } else if permanently {
            progressMessage = "Permanent deletion finished."
        */
        } else {
#if APPSTORE
            progressMessage = "The selected items were already absent."
#else
            progressMessage = "Cleanup finished!"
#endif
        }
    }
    
    func toggleSelection(for id: UUID) {
#if APPSTORE
        guard apps.first(where: { $0.id == id })?.type != .brew else { return }
#endif
        if selectedApps.contains(id) {
            selectedApps.remove(id)
        } else {
            selectedApps.insert(id)
        }
    }
    
    func selectAll() {
#if APPSTORE
        selectedApps = Set(filteredApps.filter { $0.type != .brew }.map { $0.id })
#else
        selectedApps = Set(filteredApps.map { $0.id })
#endif
    }
    
    func deselectAll() {
        selectedApps.removeAll()
    }
    
    var diskUsageInfo: String {
        let fileURL = URL(fileURLWithPath: "/")
        do {
            let values = try fileURL.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeTotalCapacityKey])
            if let capacity = values.volumeTotalCapacity, let available = values.volumeAvailableCapacity {
                let used = capacity - available
                let usedGB = Double(used) / 1_000_000_000.0
                let totalGB = Double(capacity) / 1_000_000_000.0
                return String(format: "Disk usage: %.1f from %.0f GB", usedGB, totalGB)
            }
        } catch {
            print("Error retrieving capacity: \(error.localizedDescription)")
        }
        return ""
    }
}
