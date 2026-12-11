import SwiftUI

struct ContentView: View {
    @StateObject private var viewModel = AppListViewModel()
    @StateObject private var cleanupViewModel = CleanupSectionViewModel()
    // Permanent deletion temporarily disabled; ignore any previously saved preference.
    // @AppStorage(AppSettings.permanentlyDeleteItemsKey) private var permanentlyDeleteItems = false
    @State private var showingConfirmation = false
    @State private var confirmedCleanup = false
    // @State private var pendingPermanentDeletion = false

    private var deletionActionTitle: String {
        // pendingPermanentDeletion ? "Delete Permanently" : "Move to Trash"
        "Move to Trash"
    }

    private var cleanupConfirmationMessage: String {
        let selected = viewModel.apps.filter { viewModel.selectedApps.contains($0.id) }
        /* Permanent deletion temporarily disabled.
        var message = pendingPermanentDeletion
            ? "Permanently delete \(selected.count) selected item(s) and their related files, bypassing the Trash? Saved data may be lost. This action cannot be undone."
            : "Move \(selected.count) selected item(s) and their related files to the Trash? You can restore the files until you empty the Trash."
        */
        var message = "Move \(selected.count) selected item(s) and their related files to the Trash? You can restore the files until you empty the Trash."
#if APPSTORE
        if viewModel.relatedLibraryURL == nil {
            message = "Move \(selected.count) selected application(s) to the Trash? App data is not included. You can restore the applications until you empty the Trash."
        }
        message += " macOS will ask you to allow access to their folders if needed."
#endif
        if selected.contains(where: { $0.type == .brew }) {
            message += " Homebrew packages will be uninstalled directly and cannot be restored from the Trash."
        }
        if selected.contains(where: { $0.isDanglingRegistration }) {
            message += " Leftover entries will only be unregistered; they have no files on disk."
        }
        return message
    }
    
    var body: some View {
        NavigationSplitView {
            List(viewModel.availableCategories, selection: $viewModel.selectedCategory) { category in
                NavigationLink(value: category) {
                    Label(
                        category.rawValue,
                        systemImage: {
                            switch category {
                            case .all: return "circle.grid.2x2.fill"
                            case .standard: return "app.fill"
                            case .other: return "questionmark.folder"
                            case .brew: return "terminal"
                            case .startup: return "bolt.fill"
                            case .caches: return CleanupSection.caches.iconName
                            case .xcode: return CleanupSection.xcode.iconName
                            case .wallpapers: return CleanupSection.wallpapers.iconName
                            case .leftovers: return CleanupSection.leftovers.iconName
                            case .projects: return CleanupSection.projects.iconName
                            case .processes: return "cpu"
                            case .disk: return "internaldrive"
                            }
                        }()
                    )
                    // Indent the sub-categories that "All" aggregates.
                    .padding(.leading, (category == .standard || category == .other || category == .brew || category == .startup) ? 16 : 0)
                }
                .pointingHandCursor()
            }
            .listStyle(.sidebar)
            .navigationTitle("Falcon Cleaner")
            .navigationSplitViewColumnWidth(min: 180, ideal: 185)
        } detail: {
            switch viewModel.selectedCategory {
            case .processes:
                ProcessListView()
            case .disk:
                DiskBrowserView()
            case .caches, .xcode, .wallpapers, .leftovers, .projects:
#if !APPSTORE
                if let section = viewModel.selectedCategory.cleanupSection {
                    CleanupSectionView(section: section, viewModel: cleanupViewModel) { hasItems in
                        viewModel.updateCleanupSectionAvailability(section, hasItems: hasItems)
                    }
                }
#else
                EmptyView()
#endif
            case .all, .standard, .other, .brew, .startup:
            VStack(spacing: 0) {
#if APPSTORE
                if viewModel.selectedCategory == .brew {
                    Text("Use brew uninstall in Terminal to remove packages and their managed links.")
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                } else {
                    HStack {
                        Text(viewModel.relatedLibraryURL == nil
                             ? "App data is not included. Allow access to your Library to find related files."
                             : "Accessible related files in your Library are included. Folder access is remembered.")
                            .font(.callout)
                        Spacer()
                        Button("Include App Data…") {
                            Task { await viewModel.includeAppData() }
                        }
                        .disabled(viewModel.isScanning || viewModel.isCleaning || confirmedCleanup || viewModel.relatedLibraryURL != nil)
                    }
                    .padding()
                }

                if viewModel.selectedCategory == .all, let error = viewModel.homebrewAccessError {
                    Text(error)
                        .font(.callout)
                        .foregroundColor(.secondary)
                        .padding(.horizontal)
                }
#endif
                // Header / Search Bar
                HStack {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(.secondary)
                    TextField("Search applications...", text: $viewModel.searchText)
                        .textFieldStyle(.plain)
                    
                    if !viewModel.searchText.isEmpty {
                        Button(action: { viewModel.searchText = "" }) {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                        .pointingHandCursor()
                    }
                    
                    Spacer()

                    Button {
                        Task { await viewModel.scan() }
                    } label: {
                        Label(viewModel.isScanning ? "Refreshing..." : "Refresh", systemImage: "arrow.clockwise")
                    }
                    .pointingHandCursor()
                    .disabled(viewModel.isScanning || viewModel.isCleaning || showingConfirmation || confirmedCleanup)
                    .help("Rescan applications and their related files")

#if APPSTORE
                    if viewModel.selectedCategory == .all && viewModel.homebrewURL == nil {
                        Button("Choose Homebrew Folder…") {
                            Task { await viewModel.includeHomebrew() }
                        }
                        .pointingHandCursor()
                        .disabled(viewModel.isScanning || viewModel.isCleaning || showingConfirmation || confirmedCleanup)
                    }
#endif

                    if viewModel.selectedCategory != .startup {
                        Menu {
                            ForEach(SortOption.allCases) { option in
                                Button {
                                    viewModel.sortOption = option
                                } label: {
                                    if viewModel.sortOption == option {
                                        Label(option.rawValue, systemImage: "checkmark")
                                    } else {
                                        Text(option.rawValue)
                                    }
                                }
                            }
                        } label: {
                            Label("Sort: \(viewModel.sortOption.rawValue)", systemImage: "arrow.down")
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .pointingHandCursor()
                    }

                    Text(viewModel.diskUsageInfo)
                        .foregroundColor(.secondary)
                        .font(.subheadline)
                }
                .padding(10)
                .background(Color(NSColor.controlBackgroundColor).opacity(0.8))
                .cornerRadius(8)
                .padding()
                
                // Content
                ZStack {
                    if viewModel.isScanning || !viewModel.hasScanned {
                        VStack(spacing: 16) {
                            ProgressView()
                            Text("Scanning your Mac for apps...")
                                .foregroundColor(.secondary)
                        }
                    } else if viewModel.filteredApps.isEmpty {
                        VStack(spacing: 16) {
                            Image(systemName: "sun.max.fill")
                                .resizable()
                                .frame(width: 64, height: 64)
                                .foregroundColor(.secondary.opacity(0.5))
                            Text(viewModel.searchText.isEmpty ? "No applications found" : "No matches for '\(viewModel.searchText)'")
                                .font(.title3)
                                .foregroundColor(.secondary)
                        }
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 1) {
                                ForEach(viewModel.filteredApps) { app in
                                    AppRowView(
                                        app: app,
                                        isSelected: viewModel.selectedApps.contains(app.id),
                                        toggleSelection: { viewModel.toggleSelection(for: app.id) }
                                    )
                                    .disabled(viewModel.isCleaning || confirmedCleanup)
                                    Divider().padding(.leading, 64)
                                }
                            }
                            .padding(.top, 8)
                        }
                    }
                    
                    if viewModel.isCleaning {
                        Color(NSColor.windowBackgroundColor).opacity(0.7)
                            .edgesIgnoringSafeArea(.all)
                        
                        VStack(spacing: 20) {
                            ProgressView()
                                .scaleEffect(1.5)
                            Text(viewModel.progressMessage)
                                .font(.headline)
                        }
                        .padding(40)
                        .background(.ultraThinMaterial)
                        .cornerRadius(16)
                        .shadow(radius: 20)
                    }
                }
                
                Spacer(minLength: 0)
                
                // Footer
                HStack {
                    VStack(alignment: .leading) {
                        Text("\(viewModel.selectedApps.count) selected")
                            .font(.subheadline)
                        Text(viewModel.progressMessage)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    
                    Spacer()

                    Button("Deselect All") {
                        viewModel.deselectAll()
                    }
                    .buttonStyle(.link)
                    .pointingHandCursor()
                    .disabled(viewModel.selectedApps.isEmpty || viewModel.isCleaning || viewModel.isScanning || confirmedCleanup)

                    Button(action: {
                        // pendingPermanentDeletion = permanentlyDeleteItems
                        showingConfirmation = true
                    }) {
                        Text("Clean Up")
                            .frame(width: 100)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .tint(.blue)
                    .pointingHandCursor()
                    .disabled(viewModel.selectedApps.isEmpty || viewModel.isCleaning || viewModel.isScanning || confirmedCleanup)
                }
                .padding()
                .background(.ultraThinMaterial)
            }
            }
        }
        .task {
            CPUAlertMonitor.shared.start()
            await viewModel.scan()
        }
#if !APPSTORE
        .onChange(of: viewModel.selectedCategory) { newCategory in
            viewModel.pruneEmptyCleanupSections(except: newCategory.cleanupSection)
        }
#endif
        .sheet(isPresented: $showingConfirmation, onDismiss: {
            // The folder picker needs the window to be free of the confirmation sheet.
            guard confirmedCleanup else { return }
            Task {
                defer { confirmedCleanup = false }
                await viewModel.cleanupSelected()
            }
        }) {
            VStack(alignment: .leading, spacing: 16) {
                Text(deletionActionTitle)
                    .font(.headline)
                Text(cleanupConfirmationMessage)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { showingConfirmation = false }
                        .keyboardShortcut(.cancelAction)
                    Button(deletionActionTitle, role: .destructive) {
                        confirmedCleanup = true
                        showingConfirmation = false
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(24)
            .frame(width: 420)
        }
        .alert("Cleanup Needs Attention", isPresented: Binding(
            get: { viewModel.cleanupErrorMessage != nil },
            set: { if !$0 { viewModel.cleanupErrorMessage = nil } }
        )) {
            if !viewModel.cleanupFinderURLs.isEmpty {
                Button("Show in Finder") { viewModel.showCleanupItemsInFinder() }
            }
            Button("OK", role: .cancel) { viewModel.cleanupErrorMessage = nil }
        } message: {
            Text(viewModel.cleanupErrorMessage ?? "")
        }
    }
}
