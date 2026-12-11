import Foundation
import AppKit

nonisolated final class CleanupScanner: Sendable {
    static let shared = CleanupScanner()

    private init() {}

    // MARK: - Section Availability Probe

    /// Fast, non-blocking probe to decide which conditional sections have cleanable items
    /// on this Mac. Only sections returning true are shown in the sidebar.
    func detectAvailableSections() async -> Set<CleanupSection> {
        async let hasCaches = probeCachesAvailable()
        async let hasXcode = probeXcodeAvailable()
        async let hasWallpapers = probeWallpapersAvailable()
        async let hasLeftovers = probeLeftoversAvailable()
        async let hasProjects = probeProjectsAvailable()

        var available: Set<CleanupSection> = []
        if await hasCaches { available.insert(.caches) }
        if await hasXcode { available.insert(.xcode) }
        if await hasWallpapers { available.insert(.wallpapers) }
        if await hasLeftovers { available.insert(.leftovers) }
        if await hasProjects { available.insert(.projects) }
        return available
    }

    func scan(section: CleanupSection) async -> [CleanupItem] {
        switch section {
        case .caches:
            return scanCaches()
        case .xcode:
            return scanXcode()
        case .wallpapers:
            return scanWallpapers()
        case .leftovers:
            return scanLeftovers()
        case .projects:
            return scanProjects()
        }
    }

    // MARK: - Fast Probes

    private func probeCachesAvailable() -> Bool {
        let home = homeDirectoryURL
        for entry in curatedCacheDefinitions(home: home) {
            for url in entry.urls where directoryHasContent(url) {
                return true
            }
        }
        let cachesDir = home.appendingPathComponent("Library/Caches", isDirectory: true)
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: cachesDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return false
        }
        for child in children {
            let name = child.lastPathComponent
            if isAppleCacheName(name) { continue }
            if directoryHasContent(child) { return true }
        }
        return false
    }

    private func probeXcodeAvailable() -> Bool {
        let fm = FileManager.default
        let home = homeDirectoryURL
        let candidateRoots: [URL] = [
            home.appendingPathComponent("Library/Developer/CoreSimulator/Devices", isDirectory: true),
            home.appendingPathComponent("Library/Developer/Xcode/DerivedData", isDirectory: true),
            home.appendingPathComponent("Library/Developer/Xcode/UserData/Previews/Simulator Devices", isDirectory: true),
            URL(fileURLWithPath: "/Library/Developer/CoreSimulator/Caches/dyld", isDirectory: true),
            URL(fileURLWithPath: "/System/Library/AssetsV2/com_apple_MobileAsset_iOSSimulatorRuntime", isDirectory: true),
            URL(fileURLWithPath: "/System/Library/AssetsV2/com_apple_MobileAsset_watchOSSimulatorRuntime", isDirectory: true),
            URL(fileURLWithPath: "/System/Library/AssetsV2/com_apple_MobileAsset_tvOSSimulatorRuntime", isDirectory: true),
            URL(fileURLWithPath: "/System/Library/AssetsV2/com_apple_MobileAsset_xrOSSimulatorRuntime", isDirectory: true)
        ]
        if candidateRoots.contains(where: { directoryHasContent($0) }) {
            return true
        }
        let xcodeDir = home.appendingPathComponent("Library/Developer/Xcode", isDirectory: true)
        if let contents = try? fm.contentsOfDirectory(at: xcodeDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for url in contents where url.lastPathComponent.hasSuffix("DeviceSupport") {
                if directoryHasContent(url) { return true }
            }
        }
        return false
    }

    private func probeWallpapersAvailable() -> Bool {
        for dir in aerialWallpaperDirectories() {
            if let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]),
               items.contains(where: { $0.pathExtension.caseInsensitiveCompare("mov") == .orderedSame }) {
                return true
            }
        }
        return false
    }

    private func probeLeftoversAvailable() -> Bool {
        !scanLeftovers().isEmpty
    }

    private func probeProjectsAvailable() -> Bool {
        Self.hasProjectArtifacts(in: projectSearchRoots(home: homeDirectoryURL))
    }

    private func directoryHasContent(_ url: URL) -> Bool {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return false
        }
        return !entries.isEmpty
    }

    // MARK: - Caches

    private struct CuratedCacheDefinition {
        let id: String
        let name: String
        let subtitle: String
        let details: String
        let urls: [URL]
        let symbolName: String
        let symbolColorName: String
        let kind: Kind

        enum Kind {
            case standard
            case pnpm
            case npm
        }
    }

    private func curatedCacheDefinitions(home: URL) -> [CuratedCacheDefinition] {
        let libraryCaches = home.appendingPathComponent("Library/Caches", isDirectory: true)
        let dotCache = home.appendingPathComponent(".cache", isDirectory: true)

        return [
            CuratedCacheDefinition(
                id: "cache:yarn",
                name: "Yarn Cache",
                subtitle: "~/Library/Caches/Yarn",
                details: "Downloaded Yarn package tarballs. Safe to delete; Yarn re-downloads packages if needed.",
                urls: [libraryCaches.appendingPathComponent("Yarn", isDirectory: true)],
                symbolName: "shippingbox",
                symbolColorName: "blue",
                kind: .standard
            ),
            CuratedCacheDefinition(
                id: "cache:pnpm",
                name: "pnpm Store & Cache",
                subtitle: "~/Library/pnpm · ~/Library/Caches/pnpm",
                details: "Content-addressable pnpm store and cache. Uses `pnpm store prune` when pnpm is installed to remove unreferenced packages safely.",
                urls: [
                    home.appendingPathComponent("Library/pnpm", isDirectory: true),
                    libraryCaches.appendingPathComponent("pnpm", isDirectory: true)
                ],
                symbolName: "shippingbox",
                symbolColorName: "orange",
                kind: .pnpm
            ),
            CuratedCacheDefinition(
                id: "cache:npm",
                name: "npm Cache",
                subtitle: "~/.npm",
                details: "Cached npm packages and metadata. Cleared cleanly with `npm cache clean --force` when npm is available.",
                urls: [home.appendingPathComponent(".npm", isDirectory: true)],
                symbolName: "shippingbox",
                symbolColorName: "orange",
                kind: .npm
            ),
            CuratedCacheDefinition(
                id: "cache:swiftpm",
                name: "Swift Package Manager Cache",
                subtitle: "~/Library/Caches/org.swift.swiftpm",
                details: "Cached SwiftPM repositories and artifacts. Safe to remove; Xcode/SwiftPM will re-fetch on demand.",
                urls: [libraryCaches.appendingPathComponent("org.swift.swiftpm", isDirectory: true)],
                symbolName: "swift",
                symbolColorName: "orange",
                kind: .standard
            ),
            CuratedCacheDefinition(
                id: "cache:homebrew",
                name: "Homebrew Download Cache",
                subtitle: "~/Library/Caches/Homebrew",
                details: "Downloaded bottles and installers kept by Homebrew after installation.",
                urls: [libraryCaches.appendingPathComponent("Homebrew", isDirectory: true)],
                symbolName: "mug.fill",
                symbolColorName: "brown",
                kind: .standard
            ),
            CuratedCacheDefinition(
                id: "cache:cocoapods",
                name: "CocoaPods Cache",
                subtitle: "~/Library/Caches/CocoaPods",
                details: "Cached CocoaPods specs and pod archives.",
                urls: [libraryCaches.appendingPathComponent("CocoaPods", isDirectory: true)],
                symbolName: "shippingbox",
                symbolColorName: "indigo",
                kind: .standard
            ),
            CuratedCacheDefinition(
                id: "cache:pip",
                name: "Python pip Cache",
                subtitle: "~/Library/Caches/pip",
                details: "Cached Python wheels and source archives downloaded by pip.",
                urls: [libraryCaches.appendingPathComponent("pip", isDirectory: true)],
                symbolName: "shippingbox",
                symbolColorName: "blue",
                kind: .standard
            ),
            CuratedCacheDefinition(
                id: "cache:uv",
                name: "Python uv Cache",
                subtitle: "~/.cache/uv",
                details: "Cached wheels and environments managed by uv.",
                urls: [dotCache.appendingPathComponent("uv", isDirectory: true)],
                symbolName: "shippingbox",
                symbolColorName: "purple",
                kind: .standard
            ),
            CuratedCacheDefinition(
                id: "cache:typescript",
                name: "TypeScript Cache",
                subtitle: "~/Library/Caches/typescript",
                details: "TypeScript language server and automatic type acquisition cache.",
                urls: [libraryCaches.appendingPathComponent("typescript", isDirectory: true)],
                symbolName: "chevron.left.forwardslash.chevron.right",
                symbolColorName: "blue",
                kind: .standard
            ),
            CuratedCacheDefinition(
                id: "cache:node-gyp",
                name: "node-gyp Cache",
                subtitle: "~/Library/Caches/node-gyp",
                details: "Cached Node.js C/C++ headers for native addon compilation.",
                urls: [libraryCaches.appendingPathComponent("node-gyp", isDirectory: true)],
                symbolName: "wrench.and.screwdriver",
                symbolColorName: "secondary",
                kind: .standard
            ),
            CuratedCacheDefinition(
                id: "cache:gradle",
                name: "Gradle Cache",
                subtitle: "~/.gradle/caches",
                details: "Downloaded Gradle dependencies and build cache.",
                urls: [home.appendingPathComponent(".gradle/caches", isDirectory: true)],
                symbolName: "shippingbox",
                symbolColorName: "teal",
                kind: .standard
            ),
            CuratedCacheDefinition(
                id: "cache:cargo",
                name: "Cargo Registry Cache",
                subtitle: "~/.cargo/registry/cache",
                details: "Downloaded Rust crate archives in Cargo's registry cache.",
                urls: [home.appendingPathComponent(".cargo/registry/cache", isDirectory: true)],
                symbolName: "shippingbox",
                symbolColorName: "orange",
                kind: .standard
            ),
            CuratedCacheDefinition(
                id: "cache:gobuild",
                name: "Go Build Cache",
                subtitle: "~/Library/Caches/go-build",
                details: "Go compiler build cache. Automatically regenerated on next `go build`.",
                urls: [libraryCaches.appendingPathComponent("go-build", isDirectory: true)],
                symbolName: "shippingbox",
                symbolColorName: "teal",
                kind: .standard
            ),
            CuratedCacheDefinition(
                id: "cache:bun",
                name: "Bun Install Cache",
                subtitle: "~/.bun/install/cache",
                details: "Cached npm packages downloaded by Bun.",
                urls: [home.appendingPathComponent(".bun/install/cache", isDirectory: true)],
                symbolName: "shippingbox",
                symbolColorName: "orange",
                kind: .standard
            ),
            CuratedCacheDefinition(
                id: "cache:composer",
                name: "Composer Cache",
                subtitle: "~/Library/Caches/composer",
                details: "Cached PHP Composer packages.",
                urls: [libraryCaches.appendingPathComponent("composer", isDirectory: true)],
                symbolName: "shippingbox",
                symbolColorName: "indigo",
                kind: .standard
            ),
            // Test browser & tool binaries
            CuratedCacheDefinition(
                id: "cache:puppeteer",
                name: "Puppeteer Browsers",
                subtitle: "~/.cache/puppeteer",
                details: "Headless Chromium binaries downloaded for Puppeteer automation.",
                urls: [dotCache.appendingPathComponent("puppeteer", isDirectory: true)],
                symbolName: "globe",
                symbolColorName: "teal",
                kind: .standard
            ),
            CuratedCacheDefinition(
                id: "cache:playwright",
                name: "Playwright Browsers",
                subtitle: "~/Library/Caches/ms-playwright",
                details: "Downloaded browser binaries for Playwright tests.",
                urls: [
                    libraryCaches.appendingPathComponent("ms-playwright", isDirectory: true),
                    libraryCaches.appendingPathComponent("ms-playwright-go", isDirectory: true)
                ],
                symbolName: "globe",
                symbolColorName: "purple",
                kind: .standard
            ),
            CuratedCacheDefinition(
                id: "cache:cypress",
                name: "Cypress Binaries",
                subtitle: "~/Library/Caches/Cypress",
                details: "Cached Cypress test runner binaries across versions.",
                urls: [libraryCaches.appendingPathComponent("Cypress", isDirectory: true)],
                symbolName: "globe",
                symbolColorName: "teal",
                kind: .standard
            ),
            CuratedCacheDefinition(
                id: "cache:prisma",
                name: "Prisma Engine Binaries",
                subtitle: "~/.cache/prisma",
                details: "Cached Prisma query/migration engine binaries.",
                urls: [dotCache.appendingPathComponent("prisma", isDirectory: true)],
                symbolName: "cylinder.split.1x2",
                symbolColorName: "indigo",
                kind: .standard
            ),
            CuratedCacheDefinition(
                id: "cache:mongodb",
                name: "MongoDB Test Binaries",
                subtitle: "~/.cache/mongodb-binaries",
                details: "Downloaded mongod binaries used by mongodb-memory-server or tests.",
                urls: [dotCache.appendingPathComponent("mongodb-binaries", isDirectory: true)],
                symbolName: "cylinder.split.1x2",
                symbolColorName: "teal",
                kind: .standard
            ),
            CuratedCacheDefinition(
                id: "cache:selenium",
                name: "Selenium Cache",
                subtitle: "~/.cache/selenium",
                details: "Browser drivers and binaries cached by Selenium Manager.",
                urls: [dotCache.appendingPathComponent("selenium", isDirectory: true)],
                symbolName: "globe",
                symbolColorName: "teal",
                kind: .standard
            ),
            CuratedCacheDefinition(
                id: "cache:electron",
                name: "Electron Binary Cache",
                subtitle: "~/Library/Caches/electron",
                details: "Downloaded Electron runtime zips kept after builds.",
                urls: [libraryCaches.appendingPathComponent("electron", isDirectory: true)],
                symbolName: "atom",
                symbolColorName: "blue",
                kind: .standard
            ),
            // Browsers
            CuratedCacheDefinition(
                id: "cache:chrome",
                name: "Google Chrome Cache",
                subtitle: "~/Library/Caches/Google/Chrome",
                details: "Browser HTTP, media, and shader caches for Google Chrome.",
                urls: [libraryCaches.appendingPathComponent("Google/Chrome", isDirectory: true)],
                symbolName: "globe",
                symbolColorName: "blue",
                kind: .standard
            ),
            CuratedCacheDefinition(
                id: "cache:firefox",
                name: "Firefox Cache",
                subtitle: "~/Library/Caches/Firefox",
                details: "Browser cache for Mozilla Firefox.",
                urls: [libraryCaches.appendingPathComponent("Firefox", isDirectory: true)],
                symbolName: "globe",
                symbolColorName: "orange",
                kind: .standard
            ),
            CuratedCacheDefinition(
                id: "cache:brave",
                name: "Brave Browser Cache",
                subtitle: "~/Library/Caches/BraveSoftware/Brave-Browser",
                details: "Browser cache for Brave.",
                urls: [libraryCaches.appendingPathComponent("BraveSoftware/Brave-Browser", isDirectory: true)],
                symbolName: "globe",
                symbolColorName: "orange",
                kind: .standard
            ),
            CuratedCacheDefinition(
                id: "cache:edge",
                name: "Microsoft Edge Cache",
                subtitle: "~/Library/Caches/Microsoft Edge",
                details: "Browser cache for Microsoft Edge.",
                urls: [libraryCaches.appendingPathComponent("Microsoft Edge", isDirectory: true)],
                symbolName: "globe",
                symbolColorName: "blue",
                kind: .standard
            ),
            CuratedCacheDefinition(
                id: "cache:arc",
                name: "Arc Browser Cache",
                subtitle: "~/Library/Caches/Arc",
                details: "Browser cache for Arc.",
                urls: [libraryCaches.appendingPathComponent("Arc", isDirectory: true)],
                symbolName: "globe",
                symbolColorName: "purple",
                kind: .standard
            ),
            CuratedCacheDefinition(
                id: "cache:vivaldi",
                name: "Vivaldi Cache",
                subtitle: "~/Library/Caches/Vivaldi",
                details: "Browser cache for Vivaldi.",
                urls: [libraryCaches.appendingPathComponent("Vivaldi", isDirectory: true)],
                symbolName: "globe",
                symbolColorName: "orange",
                kind: .standard
            ),
            CuratedCacheDefinition(
                id: "cache:opera",
                name: "Opera Cache",
                subtitle: "~/Library/Caches/com.operasoftware.Opera",
                details: "Browser cache for Opera.",
                urls: [libraryCaches.appendingPathComponent("com.operasoftware.Opera", isDirectory: true)],
                symbolName: "globe",
                symbolColorName: "orange",
                kind: .standard
            ),
            // Re-downloadable App VM caches
            CuratedCacheDefinition(
                id: "cache:claude-vm",
                name: "Claude Desktop VM Cache",
                subtitle: "~/Library/Application Support/Claude/vm_bundles",
                details: "Local Linux VM images downloaded by Claude Desktop / Claude Code. Re-downloaded automatically when needed.",
                urls: [
                    home.appendingPathComponent("Library/Application Support/Claude/vm_bundles", isDirectory: true),
                    home.appendingPathComponent("Library/Application Support/Claude/claude-code-vm", isDirectory: true)
                ],
                symbolName: "cpu",
                symbolColorName: "purple",
                kind: .standard
            )
        ]
    }

    private func scanCaches() -> [CleanupItem] {
        let fm = FileManager.default
        let home = homeDirectoryURL
        let now = Date()
        var items: [CleanupItem] = []
        var coveredPaths = Set<String>()

        let pnpmBin = resolveBinary(named: "pnpm", extraCandidates: [
            home.appendingPathComponent(".local/share/pnpm/pnpm").path,
            home.appendingPathComponent("Library/pnpm/pnpm").path
        ])
        let npmBin = resolveBinary(named: "npm")

        for def in curatedCacheDefinitions(home: home) {
            let existingURLs = def.urls.filter { fm.fileExists(atPath: $0.path) }
            guard !existingURLs.isEmpty else { continue }
            for url in existingURLs {
                coveredPaths.insert(url.standardizedFileURL.path)
            }

            let totalSize = existingURLs.reduce(Int64(0)) { $0 + directorySizeSameFilesystem($1) }
            guard totalSize >= 1_000_000 else { continue }

            let lastMod = existingURLs.compactMap { modificationDate(of: $0) }.max()
            let (badgeText, badgeTone) = staleBadge(for: lastMod, now: now)

            let action: CleanupAction
            let details: String
            switch def.kind {
            case .standard:
                action = .trash(existingURLs)
                details = def.details
            case .pnpm:
                if let pnpmBin {
                    action = .prunePnpmStore(pnpmPath: pnpmBin)
                    details = def.details
                } else {
                    let cacheOnly = home.appendingPathComponent("Library/Caches/pnpm", isDirectory: true)
                    if existingURLs.contains(where: { $0.standardizedFileURL.path == cacheOnly.standardizedFileURL.path }) {
                        action = .trash([cacheOnly])
                        details = "pnpm cache folder. `pnpm` binary was not found, so only ~/Library/Caches/pnpm will be moved to Trash."
                    } else {
                        action = .trash(existingURLs)
                        details = def.details
                    }
                }
            case .npm:
                if let npmBin {
                    action = .cleanNpmCache(npmPath: npmBin, fallbackURL: existingURLs[0])
                    details = def.details
                } else {
                    action = .trash(existingURLs)
                    details = def.details
                }
            }

            items.append(CleanupItem(
                id: def.id,
                section: .caches,
                name: def.name,
                subtitle: def.subtitle,
                details: details,
                size: totalSize,
                lastModified: lastMod,
                badgeText: badgeText,
                badgeTone: badgeTone,
                symbolName: def.symbolName,
                symbolColorName: def.symbolColorName,
                revealURL: existingURLs.first,
                action: action
            ))
        }

        // Auto-discover large third-party caches & installed-app updater caches in ~/Library/Caches
        let installedIndex = buildInstalledAppIndex()
        let cachesDir = home.appendingPathComponent("Library/Caches", isDirectory: true)
        if let children = try? fm.contentsOfDirectory(
            at: cachesDir,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) {
            let ownBundleID = Bundle.main.bundleIdentifier?.lowercased()
            for child in children {
                let stdPath = child.standardizedFileURL.path
                if coveredPaths.contains(where: { $0 == stdPath || $0.hasPrefix(stdPath + "/") || stdPath.hasPrefix($0 + "/") }) {
                    continue
                }
                let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                if values?.isSymbolicLink == true { continue }

                let folderName = child.lastPathComponent
                if isAppleCacheName(folderName) { continue }
                if let ownBundleID, folderName.lowercased() == ownBundleID { continue }

                let isUpdater = Self.hasUpdaterSuffix(folderName)
                if isUpdater {
                    let isOrphan = Self.isOrphanedUpdaterCache(
                        folderName,
                        installedBundleIDs: installedIndex.bundleIDs,
                        installedAppNames: installedIndex.appNames,
                        workspaceAppExists: workspaceApplicationExists
                    )
                    // Orphaned updater caches belong to Leftovers, not Caches.
                    if isOrphan { continue }
                }

                let size = directorySizeSameFilesystem(child)
                let minThreshold: Int64 = isUpdater ? 20_000_000 : 50_000_000
                guard size >= minThreshold else { continue }

                let lastMod = modificationDate(of: child)
                let (badgeText, badgeTone) = isUpdater
                    ? ("Updater Cache", CleanupBadgeTone.secondary)
                    : staleBadge(for: lastMod, now: now)

                items.append(CleanupItem(
                    id: "cache:dir:\(stdPath)",
                    section: .caches,
                    name: isUpdater ? "\(folderName) (Updater)" : folderName,
                    subtitle: abbreviateHomePath(stdPath),
                    details: isUpdater
                        ? "Cached installer/updater download for an installed application. Safe to remove."
                        : "Third-party application cache in ~/Library/Caches. Safe to remove; the app will rebuild it if needed.",
                    size: size,
                    lastModified: lastMod,
                    badgeText: badgeText,
                    badgeTone: badgeTone,
                    symbolName: isUpdater ? "arrow.down.circle" : "archivebox",
                    symbolColorName: isUpdater ? "teal" : "blue",
                    revealURL: child,
                    action: .trash([child])
                ))
            }
        }

        return items.sorted { $0.size > $1.size }
    }

    // MARK: - Xcode

    private func scanXcode() -> [CleanupItem] {
        let fm = FileManager.default
        let home = homeDirectoryURL
        let now = Date()
        var items: [CleanupItem] = []

        if let simctl = Self.resolveSimctlPath() {
            if let runtimeData = runCommand(executable: simctl, arguments: ["runtime", "list", "-j"]) {
                items.append(contentsOf: Self.parseSimctlRuntimes(from: runtimeData, now: now))
            }

            let devicesRoot = home.appendingPathComponent("Library/Developer/CoreSimulator/Devices", isDirectory: true)
            if let deviceData = runCommand(executable: simctl, arguments: ["list", "devices", "-j"]) {
                items.append(contentsOf: Self.parseSimctlDevices(
                    from: deviceData,
                    devicesRootURL: devicesRoot,
                    sizeProvider: { [self] url in self.directorySizeSameFilesystem(url) }
                ))
            }
        }

        // Simulator dyld shared caches (/Library/Developer/CoreSimulator/Caches/dyld/<hostBuild>/<runtimeId>)
        let dyldRoot = URL(fileURLWithPath: "/Library/Developer/CoreSimulator/Caches/dyld", isDirectory: true)
        if let buildDirs = try? fm.contentsOfDirectory(at: dyldRoot, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for buildDir in buildDirs {
                guard let runtimeDirs = try? fm.contentsOfDirectory(at: buildDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
                    continue
                }
                for runtimeDir in runtimeDirs {
                    let size = directorySizeSameFilesystem(runtimeDir)
                    guard size >= 10_000_000 else { continue }
                    let runtimeID = runtimeDir.lastPathComponent
                    let displayName = Self.prettyDyldRuntimeName(runtimeID)
                    items.append(CleanupItem(
                        id: "xcode:dyld:\(runtimeDir.standardizedFileURL.path)",
                        section: .xcode,
                        name: "Simulator dyld Cache — \(displayName)",
                        subtitle: runtimeDir.path,
                        details: "Precompiled dyld shared cache for \(displayName). Xcode regenerates it automatically when launching that simulator runtime.",
                        size: size,
                        lastModified: modificationDate(of: runtimeDir),
                        badgeText: "dyld Cache",
                        badgeTone: .secondary,
                        symbolName: "memorychip",
                        symbolColorName: "purple",
                        revealURL: runtimeDir,
                        action: .deleteSimDyldCache(runtimeIdentifier: runtimeID, fallbackURL: runtimeDir)
                    ))
                }
            }
        }

        // Xcode DerivedData
        let derivedDataRoot = home.appendingPathComponent("Library/Developer/Xcode/DerivedData", isDirectory: true)
        if let projectDirs = try? fm.contentsOfDirectory(at: derivedDataRoot, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for dir in projectDirs {
                let name = dir.lastPathComponent
                if name == "ModuleCache.noindex" { continue }
                let size = directorySizeSameFilesystem(dir)
                guard size >= 10_000_000 else { continue }
                let lastMod = modificationDate(of: dir)
                let (badgeText, badgeTone) = staleBadge(for: lastMod, now: now)
                items.append(CleanupItem(
                    id: "xcode:derived:\(dir.standardizedFileURL.path)",
                    section: .xcode,
                    name: "DerivedData — \(Self.cleanDerivedDataName(name))",
                    subtitle: abbreviateHomePath(dir.path),
                    details: "Intermediate build artifacts and indexes for \(Self.cleanDerivedDataName(name)). Safe to delete; Xcode rebuilds on next build.",
                    size: size,
                    lastModified: lastMod,
                    badgeText: badgeText ?? "DerivedData",
                    badgeTone: badgeText == nil ? .secondary : badgeTone,
                    symbolName: "hammer",
                    symbolColorName: "blue",
                    revealURL: dir,
                    action: .trash([dir])
                ))
            }
        }

        // DeviceSupport folders (iOS DeviceSupport, watchOS DeviceSupport, tvOS DeviceSupport, visionOS DeviceSupport)
        let xcodeRoot = home.appendingPathComponent("Library/Developer/Xcode", isDirectory: true)
        if let xcodeChildren = try? fm.contentsOfDirectory(at: xcodeRoot, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for supportFolder in xcodeChildren where supportFolder.lastPathComponent.hasSuffix("DeviceSupport") {
                guard let versionDirs = try? fm.contentsOfDirectory(at: supportFolder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
                    continue
                }
                let platformLabel = supportFolder.lastPathComponent.replacingOccurrences(of: "DeviceSupport", with: "").trimmingCharacters(in: .whitespaces)
                for versionDir in versionDirs {
                    let size = directorySizeSameFilesystem(versionDir)
                    guard size >= 10_000_000 else { continue }
                    let lastMod = modificationDate(of: versionDir)
                    let (badgeText, badgeTone) = staleBadge(for: lastMod, now: now)
                    items.append(CleanupItem(
                        id: "xcode:devicesupport:\(versionDir.standardizedFileURL.path)",
                        section: .xcode,
                        name: "\(platformLabel) DeviceSupport \(versionDir.lastPathComponent)",
                        subtitle: abbreviateHomePath(versionDir.path),
                        details: "Debug symbols extracted from physical \(platformLabel) devices running \(versionDir.lastPathComponent). Safe to remove for versions you no longer debug.",
                        size: size,
                        lastModified: lastMod,
                        badgeText: badgeText ?? "Symbols",
                        badgeTone: badgeText == nil ? .secondary : badgeTone,
                        symbolName: "iphone",
                        symbolColorName: "indigo",
                        revealURL: versionDir,
                        action: .trash([versionDir])
                    ))
                }
            }
        }

        // SwiftUI Previews simulators
        let previewsDir = home.appendingPathComponent("Library/Developer/Xcode/UserData/Previews/Simulator Devices", isDirectory: true)
        if fm.fileExists(atPath: previewsDir.path) {
            let size = directorySizeSameFilesystem(previewsDir)
            if size >= 50_000_000 {
                items.append(CleanupItem(
                    id: "xcode:previews",
                    section: .xcode,
                    name: "SwiftUI Previews Simulators",
                    subtitle: abbreviateHomePath(previewsDir.path),
                    details: "Dedicated simulator devices created for Xcode SwiftUI Previews. Xcode recreates them automatically when Previews run.",
                    size: size,
                    lastModified: modificationDate(of: previewsDir),
                    badgeText: "Previews",
                    badgeTone: .secondary,
                    symbolName: "rectangle.on.rectangle",
                    symbolColorName: "blue",
                    revealURL: previewsDir,
                    action: .deletePreviewSimDevices
                ))
            }
        }

        return items.sorted { $0.size > $1.size }
    }

    // MARK: - Wallpapers

    private func aerialWallpaperDirectories() -> [URL] {
        let home = homeDirectoryURL
        return [
            home.appendingPathComponent("Library/Application Support/com.apple.wallpaper/aerials/videos", isDirectory: true),
            URL(fileURLWithPath: "/Library/Application Support/com.apple.idleassetsd/Customer/4KSDR240FPS", isDirectory: true)
        ]
    }

    private func loadAerialTitles() -> [String: String] {
        let home = homeDirectoryURL
        let candidates = [
            home.appendingPathComponent("Library/Application Support/com.apple.wallpaper/aerials/manifest/entries.json"),
            URL(fileURLWithPath: "/Library/Application Support/com.apple.idleassetsd/Customer/entries.json")
        ]
        var titles: [String: String] = [:]
        for url in candidates {
            guard let data = try? Data(contentsOf: url) else { continue }
            for (k, v) in Self.parseAerialManifest(from: data) {
                titles[k] = v
            }
        }
        return titles
    }

    private func scanWallpapers() -> [CleanupItem] {
        let fm = FileManager.default
        let titles = loadAerialTitles()
        var items: [CleanupItem] = []

        for dir in aerialWallpaperDirectories() {
            guard let files = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }

            for fileURL in files where fileURL.pathExtension.caseInsensitiveCompare("mov") == .orderedSame {
                let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .contentModificationDateKey])
                guard values?.isRegularFile == true else { continue }
                let size = Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
                guard size > 0 else { continue }

                let assetID = fileURL.deletingPathExtension().lastPathComponent
                let displayName = titles[assetID] ?? "Aerial Video (\(assetID.prefix(8)))"
                let isSystemLocation = fileURL.path.hasPrefix("/Library/")

                items.append(CleanupItem(
                    id: "wallpaper:\(fileURL.standardizedFileURL.path)",
                    section: .wallpapers,
                    name: displayName,
                    subtitle: abbreviateHomePath(fileURL.path),
                    details: "Downloaded 4K macOS Aerial screen saver / wallpaper video. macOS re-downloads it automatically if selected again.",
                    size: size,
                    lastModified: values?.contentModificationDate,
                    badgeText: isSystemLocation ? "System Aerial" : "4K Video",
                    badgeTone: .blue,
                    symbolName: "photo.on.rectangle.angled",
                    symbolColorName: "purple",
                    revealURL: fileURL,
                    action: .trash([fileURL])
                ))
            }
        }

        return items.sorted { $0.size > $1.size }
    }

    // MARK: - Leftovers

    private struct InstalledAppIndex {
        let bundleIDs: Set<String>
        let appNames: Set<String>
    }

    private func buildInstalledAppIndex() -> InstalledAppIndex {
        let fm = FileManager.default
        let home = homeDirectoryURL
        var bundleIDs = Set<String>()
        var appNames = Set<String>()

        func recordAppBundle(at url: URL) {
            let baseName = url.deletingPathExtension().lastPathComponent.lowercased()
            if !baseName.isEmpty { appNames.insert(baseName) }
            if let bundle = Bundle(url: url) {
                if let bid = bundle.bundleIdentifier?.lowercased(), !bid.isEmpty {
                    bundleIDs.insert(bid)
                }
                if let cfName = (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)?.lowercased(), !cfName.isEmpty {
                    appNames.insert(cfName)
                }
                if let displayName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)?.lowercased(), !displayName.isEmpty {
                    appNames.insert(displayName)
                }
            }
            // Scan embedded PlugIns / LoginItems / Helpers so extensions don't look orphaned.
            let embeddedDirs = [
                url.appendingPathComponent("Contents/PlugIns", isDirectory: true),
                url.appendingPathComponent("Contents/Library/LoginItems", isDirectory: true),
                url.appendingPathComponent("Contents/Library/QuickLook", isDirectory: true),
                url.appendingPathComponent("Contents/Helpers", isDirectory: true)
            ]
            for embDir in embeddedDirs {
                guard let items = try? fm.contentsOfDirectory(at: embDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
                for item in items {
                    if let embBundle = Bundle(url: item), let bid = embBundle.bundleIdentifier?.lowercased(), !bid.isEmpty {
                        bundleIDs.insert(bid)
                    }
                }
            }
        }

        let appRoots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Library/CoreServices", isDirectory: true),
            URL(fileURLWithPath: "/Library/Application Support", isDirectory: true)
        ]

        for root in appRoots {
            guard let topLevel = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
                continue
            }
            for entry in topLevel {
                if entry.pathExtension.caseInsensitiveCompare("app") == .orderedSame {
                    recordAppBundle(at: entry)
                } else {
                    // Check one subfolder deep (e.g. /Applications/Utilities, /Library/Application Support/Microsoft/MAU2.0)
                    guard let subEntries = try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
                    for sub in subEntries where sub.pathExtension.caseInsensitiveCompare("app") == .orderedSame {
                        recordAppBundle(at: sub)
                    }
                }
            }
        }

        // Running apps (in case an app runs from outside standard folders)
        for running in NSWorkspace.shared.runningApplications {
            if let bid = running.bundleIdentifier?.lowercased(), !bid.isEmpty {
                bundleIDs.insert(bid)
            }
            if let name = running.localizedName?.lowercased(), !name.isEmpty {
                appNames.insert(name)
            }
        }

        return InstalledAppIndex(bundleIDs: bundleIDs, appNames: appNames)
    }

    private func workspaceApplicationExists(_ bundleID: String) -> Bool {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return false
        }
        return FileManager.default.fileExists(atPath: url.path)
    }

    private func scanLeftovers() -> [CleanupItem] {
        let fm = FileManager.default
        let home = homeDirectoryURL
        let library = home.appendingPathComponent("Library", isDirectory: true)
        let index = buildInstalledAppIndex()

        struct CandidateGroup {
            let key: String
            var displayName: String
            var kindLabel: String
            var urls: [URL]
        }

        var groupsByKey: [String: CandidateGroup] = [:]

        func appendCandidate(key: String, displayName: String, kindLabel: String, url: URL) {
            if var existing = groupsByKey[key] {
                existing.urls.append(url)
                if !existing.kindLabel.contains(kindLabel) {
                    existing.kindLabel += " · \(kindLabel)"
                }
                groupsByKey[key] = existing
            } else {
                groupsByKey[key] = CandidateGroup(key: key, displayName: displayName, kindLabel: kindLabel, urls: [url])
            }
        }

        // 1. ~/Library/Containers/<bundleID>
        let containersDir = library.appendingPathComponent("Containers", isDirectory: true)
        if let entries = try? fm.contentsOfDirectory(at: containersDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for url in entries {
                let name = url.lastPathComponent
                guard Self.isOrphanedBundleID(name, installedBundleIDs: index.bundleIDs, workspaceAppExists: workspaceApplicationExists) else {
                    continue
                }
                appendCandidate(key: "bundle:\(name.lowercased())", displayName: name, kindLabel: "Container", url: url)
            }
        }

        // 2. ~/Library/Saved Application State/<bundleID>.savedState
        let savedStateDir = library.appendingPathComponent("Saved Application State", isDirectory: true)
        if let entries = try? fm.contentsOfDirectory(at: savedStateDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for url in entries where url.pathExtension == "savedState" {
                let bundleID = url.deletingPathExtension().lastPathComponent
                guard Self.isOrphanedBundleID(bundleID, installedBundleIDs: index.bundleIDs, workspaceAppExists: workspaceApplicationExists) else {
                    continue
                }
                appendCandidate(key: "bundle:\(bundleID.lowercased())", displayName: bundleID, kindLabel: "Saved State", url: url)
            }
        }

        // 3. ~/Library/HTTPStorages/<bundleID> & ~/Library/WebKit/<bundleID>
        for (folder, label) in [("HTTPStorages", "HTTP Storage"), ("WebKit", "WebKit Data")] {
            let dir = library.appendingPathComponent(folder, isDirectory: true)
            guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
                continue
            }
            for url in entries {
                let name = url.lastPathComponent
                guard Self.isReverseDNSIdentifier(name) else { continue }
                guard Self.isOrphanedBundleID(name, installedBundleIDs: index.bundleIDs, workspaceAppExists: workspaceApplicationExists) else {
                    continue
                }
                appendCandidate(key: "bundle:\(name.lowercased())", displayName: name, kindLabel: label, url: url)
            }
        }

        // 4. ~/Library/Application Support/<bundleID> (strictly reverse-DNS only)
        let appSupportDir = library.appendingPathComponent("Application Support", isDirectory: true)
        if let entries = try? fm.contentsOfDirectory(at: appSupportDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for url in entries {
                let name = url.lastPathComponent
                guard Self.isReverseDNSIdentifier(name) else { continue }
                guard Self.isOrphanedBundleID(name, installedBundleIDs: index.bundleIDs, workspaceAppExists: workspaceApplicationExists) else {
                    continue
                }
                appendCandidate(key: "bundle:\(name.lowercased())", displayName: name, kindLabel: "Application Support", url: url)
            }
        }

        // 5. ~/Library/Caches/*-updater / *.ShipIt / *-update / *.update
        let cachesDir = library.appendingPathComponent("Caches", isDirectory: true)
        if let entries = try? fm.contentsOfDirectory(at: cachesDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for url in entries {
                let name = url.lastPathComponent
                guard Self.hasUpdaterSuffix(name) else { continue }
                guard Self.isOrphanedUpdaterCache(
                    name,
                    installedBundleIDs: index.bundleIDs,
                    installedAppNames: index.appNames,
                    workspaceAppExists: workspaceApplicationExists
                ) else {
                    continue
                }
                appendCandidate(key: "updater:\(name.lowercased())", displayName: name, kindLabel: "Updater Cache", url: url)
            }
        }

        var results: [CleanupItem] = []
        for group in groupsByKey.values {
            let uniqueURLs = CleanupFiles.uniqueTargets(group.urls)
            let size = uniqueURLs.reduce(Int64(0)) { $0 + directorySizeSameFilesystem($1) }
            guard size >= 1_000_000 else { continue }
            let primaryPath = uniqueURLs.first.map { abbreviateHomePath($0.path) } ?? ""
            let subtitle = uniqueURLs.count > 1
                ? "\(primaryPath) (+\(uniqueURLs.count - 1) more)"
                : primaryPath
            let lastMod = uniqueURLs.compactMap { modificationDate(of: $0) }.max()

            results.append(CleanupItem(
                id: "leftover:\(group.key)",
                section: .leftovers,
                name: group.displayName,
                subtitle: subtitle,
                details: "Orphaned \(group.kindLabel.lowercased()) from an application that is no longer installed on this Mac.",
                size: size,
                lastModified: lastMod,
                badgeText: group.kindLabel.contains("Updater") ? "Orphaned Updater" : "Orphaned",
                badgeTone: .orange,
                symbolName: "folder.badge.minus",
                symbolColorName: "orange",
                revealURL: uniqueURLs.first,
                action: .trash(uniqueURLs)
            ))
        }

        return results.sorted { $0.size > $1.size }
    }

    // MARK: - Projects

    private func projectSearchRoots(home: URL) -> [URL] {
        let names = ["Projects", "Developer", "Code", "Workspace", "Work", "Repos", "GitHub", "src", "dev"]
        return names.map { home.appendingPathComponent($0, isDirectory: true) }
    }

    private func scanProjects() -> [CleanupItem] {
        let roots = projectSearchRoots(home: homeDirectoryURL)
        return Self.scanProjectArtifacts(
            in: roots,
            maxDepth: 5,
            minBytes: 10_000_000,
            sizeProvider: { [self] url in self.directorySizeSameFilesystem(url) }
        )
    }

    // MARK: - Testable Static Parsing & Classification Helpers

    /// Resolves `simctl` directly without invoking `/usr/bin/xcrun`, which triggers a GUI
    /// Command Line Tools install prompt on Macs without Xcode.
    static func resolveSimctlPath() -> String? {
        let fm = FileManager.default
        var candidates: [String] = []

        let selectLink = "/var/db/xcode_select_link"
        if let dest = try? fm.destinationOfSymbolicLink(atPath: selectLink) {
            let resolvedURL: URL
            if dest.hasPrefix("/") {
                resolvedURL = URL(fileURLWithPath: dest, isDirectory: true)
            } else {
                resolvedURL = URL(fileURLWithPath: selectLink).deletingLastPathComponent().appendingPathComponent(dest, isDirectory: true)
            }
            candidates.append(resolvedURL.appendingPathComponent("usr/bin/simctl").path)
        }

        candidates.append("/Applications/Xcode.app/Contents/Developer/usr/bin/simctl")

        if let apps = try? fm.contentsOfDirectory(atPath: "/Applications") {
            for app in apps.sorted() where app.hasPrefix("Xcode") && app.hasSuffix(".app") {
                candidates.append("/Applications/\(app)/Contents/Developer/usr/bin/simctl")
            }
        }

        for path in candidates {
            if fm.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    static func parseSimctlRuntimes(from data: Data, now: Date = Date()) -> [CleanupItem] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }

        // `simctl runtime list -j` returns { "<UUID>": { ... }, ... }
        var items: [CleanupItem] = []
        for (key, value) in root {
            guard let info = value as? [String: Any] else { continue }
            let uuid = (info["identifier"] as? String) ?? key
            let platformIdentifier = info["platformIdentifier"] as? String ?? ""
            let runtimeIdentifier = info["runtimeIdentifier"] as? String ?? ""
            let version = info["version"] as? String ?? ""
            let build = info["build"] as? String ?? ""
            let sizeBytes = (info["sizeBytes"] as? NSNumber)?.int64Value ?? 0
            let lastUsedString = info["lastUsedAt"] as? String
            let lastUsedDate = lastUsedString.flatMap { parseISO8601($0) }

            let platformName = prettySimulatorPlatform(platformIdentifier: platformIdentifier, runtimeIdentifier: runtimeIdentifier)
            let nameParts = [platformName, version].filter { !$0.isEmpty }
            let displayName = nameParts.isEmpty ? "Simulator Runtime \(uuid.prefix(8))" : "\(nameParts.joined(separator: " ")) Simulator"
            let subtitle = build.isEmpty ? uuid : "Build \(build) · \(uuid)"

            let badgeText: String?
            let badgeTone: CleanupBadgeTone
            if let lastUsedDate {
                let days = Int(now.timeIntervalSince(lastUsedDate) / 86_400)
                if days > 90 {
                    let months = max(3, days / 30)
                    badgeText = "Unused \(months) mo"
                    badgeTone = .orange
                } else {
                    badgeText = nil
                    badgeTone = .secondary
                }
            } else {
                badgeText = "Never Used"
                badgeTone = .orange
            }

            let detailsLines = [
                "Xcode simulator disk image (\(displayName)).",
                build.isEmpty ? nil : "Build: \(build)",
                lastUsedDate.map { "Last used: \(DateFormatter.localizedString(from: $0, dateStyle: .medium, timeStyle: .none))" } ?? "Last used: Never",
                "Removed via `xcrun simctl runtime delete \(uuid)`."
            ].compactMap { $0 }

            items.append(CleanupItem(
                id: "simctl:runtime:\(uuid)",
                section: .xcode,
                name: displayName,
                subtitle: subtitle,
                details: detailsLines.joined(separator: "\n"),
                size: sizeBytes,
                lastModified: lastUsedDate,
                badgeText: badgeText,
                badgeTone: badgeTone,
                symbolName: "opticaldiscdrive",
                symbolColorName: "blue",
                revealURL: nil,
                action: .deleteSimRuntime(uuid: uuid)
            ))
        }

        return items.sorted { $0.size > $1.size }
    }

    static func parseSimctlDevices(
        from data: Data,
        devicesRootURL: URL,
        sizeProvider: (URL) -> Int64
    ) -> [CleanupItem] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let devicesByRuntime = root["devices"] as? [String: [[String: Any]]] else {
            return []
        }

        var unavailableCount = 0
        var unavailableSize: Int64 = 0
        var availableItems: [CleanupItem] = []

        for (runtimeKey, deviceList) in devicesByRuntime {
            let runtimeLabel = prettyDyldRuntimeName(runtimeKey)
            for device in deviceList {
                guard let udid = device["udid"] as? String else { continue }
                let isAvailable = (device["isAvailable"] as? Bool) ?? true
                let dataPathSize = (device["dataPathSize"] as? NSNumber)?.int64Value ?? 0
                let size: Int64
                if dataPathSize > 0 {
                    size = dataPathSize
                } else {
                    let fallbackPath: URL
                    if let dataPath = device["dataPath"] as? String {
                        fallbackPath = URL(fileURLWithPath: dataPath, isDirectory: true).deletingLastPathComponent()
                    } else {
                        fallbackPath = devicesRootURL.appendingPathComponent(udid, isDirectory: true)
                    }
                    size = sizeProvider(fallbackPath)
                }

                if !isAvailable {
                    unavailableCount += 1
                    unavailableSize += size
                } else if size >= 500_000_000 {
                    let deviceName = (device["name"] as? String) ?? "Simulator"
                    let deviceURL = devicesRootURL.appendingPathComponent(udid, isDirectory: true)
                    let state = device["state"] as? String ?? ""
                    availableItems.append(CleanupItem(
                        id: "simctl:device:\(udid)",
                        section: .xcode,
                        name: "\(deviceName) (\(runtimeLabel))",
                        subtitle: udid,
                        details: "Virtual simulator device data\(state.isEmpty ? "" : " (\(state))"). Removed via `simctl delete \(udid)`.",
                        size: size,
                        lastModified: nil,
                        badgeText: "Simulator Device",
                        badgeTone: .secondary,
                        symbolName: "iphone",
                        symbolColorName: "teal",
                        revealURL: FileManager.default.fileExists(atPath: deviceURL.path) ? deviceURL : nil,
                        action: .deleteSimDevice(udid: udid)
                    ))
                }
            }
        }

        var results: [CleanupItem] = []
        if unavailableCount > 0 || unavailableSize > 0 {
            let unit = unavailableCount == 1 ? "device" : "devices"
            results.append(CleanupItem(
                id: "simctl:devices:unavailable",
                section: .xcode,
                name: "Unavailable Simulators (\(unavailableCount) \(unit))",
                subtitle: "~/Library/Developer/CoreSimulator/Devices",
                details: "Orphaned simulator devices whose runtimes were already deleted. Safely removed via `simctl delete unavailable`.",
                size: unavailableSize,
                lastModified: nil,
                badgeText: "Unavailable",
                badgeTone: .orange,
                symbolName: "iphone.slash",
                symbolColorName: "orange",
                revealURL: FileManager.default.fileExists(atPath: devicesRootURL.path) ? devicesRootURL : nil,
                action: .deleteUnavailableSimDevices
            ))
        }

        results.append(contentsOf: availableItems.sorted { $0.size > $1.size })
        return results
    }

    static func parseAerialManifest(from data: Data) -> [String: String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let assets = root["assets"] as? [[String: Any]] else {
            return [:]
        }
        var map: [String: String] = [:]
        for asset in assets {
            guard let id = asset["id"] as? String, !id.isEmpty,
                  let label = asset["accessibilityLabel"] as? String else {
                continue
            }
            let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                map[id] = trimmed
            }
        }
        return map
    }

    static func isReverseDNSIdentifier(_ name: String) -> Bool {
        guard !name.isEmpty, !name.contains(" "), !name.contains("/") else { return false }
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3, parts.allSatisfy({ !$0.isEmpty }) else { return false }

        let lower = name.lowercased()
        let tldPrefixes = [
            "com.", "org.", "io.", "net.", "app.", "dev.", "ai.", "co.", "me.",
            "us.", "uk.", "de.", "ru.", "jp.", "ch.", "fr.", "eu.", "tv.", "gg.",
            "so.", "to.", "in.", "sh.", "cc.", "xyz.", "info.", "biz.", "edu.",
            "gov.", "pro."
        ]
        return tldPrefixes.contains { lower.hasPrefix($0) }
    }

    static func isOrphanedBundleID(
        _ bundleID: String,
        installedBundleIDs: Set<String>,
        workspaceAppExists: (String) -> Bool
    ) -> Bool {
        let lower = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }

        if lower.hasPrefix("com.apple.")
            || lower.hasPrefix("apple.")
            || lower.hasPrefix("group.com.apple.")
            || lower.hasPrefix("com.macos.") {
            return false
        }

        if let ownBundleID = Bundle.main.bundleIdentifier?.lowercased(), lower == ownBundleID {
            return false
        }

        for installed in installedBundleIDs {
            if lower == installed || lower.hasPrefix(installed + ".") || installed.hasPrefix(lower + ".") {
                return false
            }
        }

        if workspaceAppExists(bundleID) {
            return false
        }

        return true
    }

    static func hasUpdaterSuffix(_ folderName: String) -> Bool {
        let lower = folderName.lowercased()
        return ["-updater", ".updater", ".shipit", "-update", ".update"].contains { lower.hasSuffix($0) }
    }

    static func isOrphanedUpdaterCache(
        _ folderName: String,
        installedBundleIDs: Set<String>,
        installedAppNames: Set<String>,
        workspaceAppExists: (String) -> Bool
    ) -> Bool {
        let suffixes = ["-updater", ".updater", ".shipit", "-update", ".update"]
        let lower = folderName.lowercased()
        guard let matchedSuffix = suffixes.first(where: { lower.hasSuffix($0) }) else {
            return false
        }

        let base = String(folderName.dropLast(matchedSuffix.count))
        let lowerBase = base.lowercased()
        guard !lowerBase.isEmpty else { return false }
        if lowerBase.hasPrefix("com.apple.") || lowerBase.hasPrefix("apple.") {
            return false
        }

        if base.contains(".") {
            if !isOrphanedBundleID(base, installedBundleIDs: installedBundleIDs, workspaceAppExists: workspaceAppExists) {
                return false
            }
        }

        var normalizedBase = normalizeToken(base)
        for trailing in ["desktop", "app", "mac"] {
            if normalizedBase.count > trailing.count + 2 && normalizedBase.hasSuffix(trailing) {
                normalizedBase = String(normalizedBase.dropLast(trailing.count))
            }
        }
        guard !normalizedBase.isEmpty else { return false }

        let baseComponents = Set(base.lowercased().split(separator: ".").map { normalizeToken(String($0)) })
        for appName in installedAppNames {
            let normApp = normalizeToken(appName)
            guard !normApp.isEmpty else { continue }
            if normApp == normalizedBase
                || (normalizedBase.count >= 4 && normApp.contains(normalizedBase))
                || (normApp.count >= 4 && baseComponents.contains(normApp)) {
                return false
            }
        }
        for bid in installedBundleIDs {
            let normBid = normalizeToken(bid)
            if normBid == normalizedBase || (normalizedBase.count >= 4 && normBid.contains(normalizedBase)) {
                return false
            }
        }

        return true
    }

    private struct ArtifactSpec {
        let dirName: String
        let requiredMarkers: [String]
        let label: String
    }

    private static let projectArtifactSpecs: [ArtifactSpec] = [
        ArtifactSpec(dirName: "node_modules", requiredMarkers: ["package.json"], label: "Node.js Dependencies"),
        ArtifactSpec(dirName: ".build", requiredMarkers: ["Package.swift"], label: "SwiftPM Build"),
        ArtifactSpec(dirName: "Pods", requiredMarkers: ["Podfile"], label: "CocoaPods"),
        ArtifactSpec(dirName: "target", requiredMarkers: ["Cargo.toml", "pom.xml"], label: "Rust / Maven Build"),
        ArtifactSpec(dirName: ".aws-sam", requiredMarkers: ["template.yaml", "template.yml", "samconfig.toml"], label: "AWS SAM Build"),
        ArtifactSpec(dirName: ".next", requiredMarkers: ["package.json"], label: "Next.js Build"),
        ArtifactSpec(dirName: ".nuxt", requiredMarkers: ["package.json"], label: "Nuxt Build"),
        ArtifactSpec(dirName: ".gradle", requiredMarkers: ["build.gradle", "build.gradle.kts"], label: "Gradle Build"),
        ArtifactSpec(dirName: ".venv", requiredMarkers: ["pyproject.toml", "requirements.txt", "setup.py"], label: "Python Virtualenv"),
        ArtifactSpec(dirName: "venv", requiredMarkers: ["pyproject.toml", "requirements.txt", "setup.py"], label: "Python Virtualenv")
    ]

    private static let allowedHiddenProjectDirs: Set<String> = [
        ".build", ".aws-sam", ".next", ".nuxt", ".gradle", ".venv"
    ]

    static func scanProjectArtifacts(
        in roots: [URL],
        maxDepth: Int = 5,
        minBytes: Int64 = 10_000_000,
        sizeProvider: (URL) -> Int64,
        now: Date = Date()
    ) -> [CleanupItem] {
        let fm = FileManager.default
        var results: [CleanupItem] = []
        var visitedPaths = Set<String>()

        func walk(dir: URL, depth: Int) {
            guard depth <= maxDepth else { return }
            let stdPath = dir.standardizedFileURL.path
            guard visitedPaths.insert(stdPath).inserted else { return }

            guard let children = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: []
            ) else {
                return
            }

            let childNames = Set(children.map { $0.lastPathComponent })

            for child in children {
                let name = child.lastPathComponent
                let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard values?.isDirectory == true, values?.isSymbolicLink != true else { continue }

                if name == ".git" || name == ".hg" || name == ".svn" || name == ".Trash" || name == "DerivedData" {
                    continue
                }
                if name.hasPrefix(".") && !allowedHiddenProjectDirs.contains(name) {
                    continue
                }

                if let spec = projectArtifactSpecs.first(where: { spec in
                    spec.dirName == name && spec.requiredMarkers.contains(where: { childNames.contains($0) })
                }) {
                    let size = sizeProvider(child)
                    if size >= minBytes {
                        let projectName = dir.lastPathComponent
                        let markerDates = spec.requiredMarkers.compactMap { marker -> Date? in
                            let markerURL = dir.appendingPathComponent(marker)
                            return (try? markerURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                        }
                        let artifactDate = (try? child.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                        let lastMod = (markerDates + [artifactDate]).compactMap { $0 }.max()
                        let (badgeText, badgeTone) = projectActivityBadge(for: lastMod, now: now, fallbackLabel: spec.label)

                        results.append(CleanupItem(
                            id: "project:\(child.standardizedFileURL.path)",
                            section: .projects,
                            name: "\(projectName) / \(name)",
                            subtitle: abbreviateHomePathStatic(child.path),
                            details: "\(spec.label) folder inside \(projectName). Can be regenerated by your package manager or build tool.",
                            size: size,
                            lastModified: lastMod,
                            badgeText: badgeText,
                            badgeTone: badgeTone,
                            symbolName: "folder.badge.gearshape",
                            symbolColorName: badgeTone == .orange ? "orange" : "indigo",
                            revealURL: child,
                            action: .trash([child])
                        ))
                    }
                    // Never descend into a matched artifact directory (e.g. nested node_modules).
                    continue
                }

                walk(dir: child, depth: depth + 1)
            }
        }

        for root in roots where fm.fileExists(atPath: root.path) {
            walk(dir: root, depth: 0)
        }

        return results.sorted { $0.size > $1.size }
    }

    private static func hasProjectArtifacts(in roots: [URL], maxDepth: Int = 5) -> Bool {
        let fm = FileManager.default
        var visitedPaths = Set<String>()

        func walk(dir: URL, depth: Int) -> Bool {
            guard depth <= maxDepth else { return false }
            let stdPath = dir.standardizedFileURL.path
            guard visitedPaths.insert(stdPath).inserted else { return false }

            guard let children = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: []
            ) else {
                return false
            }

            let childNames = Set(children.map { $0.lastPathComponent })
            for child in children {
                let name = child.lastPathComponent
                let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard values?.isDirectory == true, values?.isSymbolicLink != true else { continue }
                if name == ".git" || name == ".hg" || name == ".svn" || name == ".Trash" || name == "DerivedData" {
                    continue
                }
                if name.hasPrefix(".") && !allowedHiddenProjectDirs.contains(name) {
                    continue
                }
                if projectArtifactSpecs.contains(where: { spec in
                    spec.dirName == name && spec.requiredMarkers.contains(where: { childNames.contains($0) })
                }) {
                    if let inner = try? fm.contentsOfDirectory(atPath: child.path), !inner.isEmpty {
                        return true
                    }
                    continue
                }
                if walk(dir: child, depth: depth + 1) {
                    return true
                }
            }
            return false
        }

        for root in roots where fm.fileExists(atPath: root.path) {
            if walk(dir: root, depth: 0) {
                return true
            }
        }
        return false
    }

    // MARK: - Same-Filesystem Sizing & Utilities

    func directorySizeSameFilesystem(_ url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }

        if !isDir.boolValue {
            let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey])
            return Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
        }

        if let duSize = directorySizeUsingDU(url) {
            return duSize
        }

        return directorySizeEnumeratedSameFS(url)
    }

    private func directorySizeUsingDU(_ url: URL) -> Int64? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/du")
        process.arguments = ["-skx", url.path]

        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0 || process.terminationStatus == 1 else { return nil }
        guard let text = String(data: data, encoding: .utf8),
              let kbText = text.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).first,
              let kb = Int64(kbText),
              kb > 0 else {
            return nil
        }
        return kb * 1024
    }

    private func directorySizeEnumeratedSameFS(_ url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .totalFileAllocatedSizeKey,
            .fileAllocatedSizeKey,
            .volumeIdentifierKey
        ]
        let rootVolumeID = (try? url.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: Array(keys),
            options: []
        ) else {
            return 0
        }

        var size: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: keys) else { continue }
            if let rootVolumeID,
               let itemVolumeID = values.volumeIdentifier as? NSObject,
               !itemVolumeID.isEqual(rootVolumeID) {
                enumerator.skipDescendants()
                continue
            }
            if values.isRegularFile == true {
                size += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
            }
        }
        return size
    }

    private func runCommand(executable: String, arguments: [String]) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        var env = ProcessInfo.processInfo.environment
        if env["HOME"] == nil { env["HOME"] = NSHomeDirectory() }
        process.environment = env

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? data : nil
    }

    private func resolveBinary(named name: String, extraCandidates: [String] = []) -> String? {
        var candidates = [
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "/usr/bin/\(name)"
        ]
        candidates.append(contentsOf: extraCandidates)
        let fm = FileManager.default
        return candidates.first { fm.isExecutableFile(atPath: $0) }
    }

    private var homeDirectoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
    }

    private func isAppleCacheName(_ name: String) -> Bool {
        let lower = name.lowercased()
        let exactExclusions: Set<String> = [
            "cloudkit", "familycircle", "geoservices", "metadata",
            "passkit", "siritts", "voicetrigger", ".ds_store"
        ]
        if exactExclusions.contains(lower) { return true }
        return lower.hasPrefix("com.apple.")
            || lower.hasPrefix("com.crashlytics.")
            || lower.hasPrefix("com.plausiblelabs.")
    }

    private func modificationDate(of url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    private func abbreviateHomePath(_ path: String) -> String {
        Self.abbreviateHomePathStatic(path)
    }

    private static func abbreviateHomePathStatic(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + String(path.dropFirst(home.count))
        }
        return path
    }

    private func staleBadge(for date: Date?, now: Date) -> (String?, CleanupBadgeTone) {
        guard let date else { return (nil, .secondary) }
        let days = Int(now.timeIntervalSince(date) / 86_400)
        if days >= 365 {
            let years = days / 365
            return ("Inactive \(years) yr", .orange)
        }
        if days >= 90 {
            let months = days / 30
            return ("Inactive \(months) mo", .orange)
        }
        return (nil, .secondary)
    }

    private static func projectActivityBadge(for date: Date?, now: Date, fallbackLabel: String) -> (String?, CleanupBadgeTone) {
        guard let date else { return (fallbackLabel, .secondary) }
        let days = Int(now.timeIntervalSince(date) / 86_400)
        if days >= 365 {
            return ("Inactive \(days / 365) yr", .orange)
        }
        if days >= 90 {
            return ("Inactive \(days / 30) mo", .orange)
        }
        return (fallbackLabel, .secondary)
    }

    private static func normalizeToken(_ raw: String) -> String {
        raw.lowercased()
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: ".", with: "")
            .replacingOccurrences(of: " ", with: "")
    }

    private static func parseISO8601(_ raw: String) -> Date? {
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFrac.date(from: raw) { return d }

        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: raw)
    }

    private static func prettySimulatorPlatform(platformIdentifier: String, runtimeIdentifier: String) -> String {
        let p = platformIdentifier.lowercased()
        if p.contains("iphonesimulator") { return "iOS" }
        if p.contains("watchsimulator") { return "watchOS" }
        if p.contains("appletvsimulator") { return "tvOS" }
        if p.contains("xrsimulator") { return "visionOS" }

        let r = runtimeIdentifier.lowercased()
        if r.contains("ios") { return "iOS" }
        if r.contains("watchos") { return "watchOS" }
        if r.contains("tvos") { return "tvOS" }
        if r.contains("xros") || r.contains("visionos") { return "visionOS" }
        return ""
    }

    private static func prettyDyldRuntimeName(_ identifier: String) -> String {
        // e.g. "com.apple.CoreSimulator.SimRuntime.iOS-26-2.23C54" or "com.apple.CoreSimulator.SimRuntime.iOS-18-5"
        let prefix = "com.apple.CoreSimulator.SimRuntime."
        var tail = identifier.hasPrefix(prefix) ? String(identifier.dropFirst(prefix.count)) : identifier
        // Drop trailing build segment if present (e.g. ".23C54")
        if let dotIndex = tail.firstIndex(of: ".") {
            tail = String(tail[..<dotIndex])
        }
        let parts = tail.split(separator: "-")
        guard let os = parts.first else { return identifier }
        if parts.count >= 2 {
            let version = parts.dropFirst().joined(separator: ".")
            return "\(os) \(version)"
        }
        return String(os)
    }

    private static func cleanDerivedDataName(_ folderName: String) -> String {
        // Folder names are usually "<ProjectName>-<28-char-hash>"
        guard let dash = folderName.lastIndex(of: "-") else { return folderName }
        let suffix = folderName[folderName.index(after: dash)...]
        if suffix.count >= 20 && suffix.allSatisfy({ $0.isLetter }) {
            let prefix = String(folderName[..<dash])
            return prefix.isEmpty ? folderName : prefix
        }
        return folderName
    }
}
