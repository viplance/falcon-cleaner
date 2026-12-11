import Foundation

nonisolated enum CleanupSection: String, CaseIterable, Identifiable, Hashable, Sendable {
    case caches = "Caches"
    case xcode = "Xcode"
    case wallpapers = "Wallpapers"
    case leftovers = "Leftovers"
    case projects = "Projects"

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .caches: return "archivebox"
        case .xcode: return "hammer"
        case .wallpapers: return "photo.on.rectangle.angled"
        case .leftovers: return "folder.badge.minus"
        case .projects: return "folder.badge.gearshape"
        }
    }

    var searchPlaceholder: String {
        switch self {
        case .caches: return "Search caches..."
        case .xcode: return "Search Xcode data..."
        case .wallpapers: return "Search wallpapers..."
        case .leftovers: return "Search leftovers..."
        case .projects: return "Search project artifacts..."
        }
    }

    var scanningMessage: String {
        switch self {
        case .caches: return "Scanning caches and package stores..."
        case .xcode: return "Scanning Xcode simulators and caches..."
        case .wallpapers: return "Scanning downloaded aerial wallpapers..."
        case .leftovers: return "Scanning for orphaned app data..."
        case .projects: return "Scanning project dependencies and builds..."
        }
    }

    var emptyTitle: String {
        switch self {
        case .caches: return "No caches found"
        case .xcode: return "No Xcode simulator data found"
        case .wallpapers: return "No downloaded aerial wallpapers found"
        case .leftovers: return "No leftover app data found"
        case .projects: return "No cleanable project artifacts found"
        }
    }
}

nonisolated enum CleanupBadgeTone: Hashable, Sendable {
    case orange
    case blue
    case secondary
}

nonisolated enum CleanupAction: Hashable, Sendable {
    case trash([URL])
    case deleteSimRuntime(uuid: String)
    case deleteSimDevice(udid: String)
    case deleteUnavailableSimDevices
    case deletePreviewSimDevices
    case deleteSimDyldCache(runtimeIdentifier: String, fallbackURL: URL)
    case prunePnpmStore(pnpmPath: String)
    case cleanNpmCache(npmPath: String, fallbackURL: URL)

    var usesTrash: Bool {
        switch self {
        case .trash:
            return true
        case .deleteSimRuntime,
             .deleteSimDevice,
             .deleteUnavailableSimDevices,
             .deletePreviewSimDevices,
             .deleteSimDyldCache,
             .prunePnpmStore,
             .cleanNpmCache:
            return false
        }
    }

    var isCommandAction: Bool {
        !usesTrash
    }

    var requiresRescanAfterCleanup: Bool {
        switch self {
        case .prunePnpmStore, .cleanNpmCache:
            return true
        default:
            return false
        }
    }
}

nonisolated struct CleanupItem: Identifiable, Hashable, Sendable {
    let id: String
    let section: CleanupSection
    let name: String
    let subtitle: String
    let details: String
    let size: Int64
    let lastModified: Date?
    let badgeText: String?
    let badgeTone: CleanupBadgeTone
    let symbolName: String
    let symbolColorName: String
    let revealURL: URL?
    let action: CleanupAction
}
