import SwiftUI

struct CleanupSectionView: View {
    let section: CleanupSection
    @ObservedObject var viewModel: CleanupSectionViewModel
    var onAvailabilityChange: ((Bool) -> Void)?

    @State private var showingConfirmation = false
    @State private var confirmedCleanup = false

    private var visibleItems: [CleanupItem] {
        viewModel.items(for: section)
    }

    private var selectedItems: [CleanupItem] {
        viewModel.selectedItems(for: section)
    }

    private var selectedIDs: Set<String> {
        viewModel.selectedIDs(for: section)
    }

    private var allVisibleSelected: Bool {
        !visibleItems.isEmpty && visibleItems.allSatisfy { selectedIDs.contains($0.id) }
    }

    private var totalSizeText: String {
        let total = viewModel.totalSize(for: section)
        return "Total: \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))"
    }

    private var cleanupConfirmationMessage: String {
        let selected = selectedItems
        let totalBytes = viewModel.selectedSize(for: section)
        let sizeString = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
        let hasTrash = selected.contains { $0.action.usesTrash }
        let hasCommand = selected.contains { $0.action.isCommandAction }

        var parts: [String] = []
        if hasTrash && hasCommand {
            parts.append("Clean up \(selected.count) selected item(s) (\(sizeString))? Files moved to the Trash can be restored until you empty the Trash.")
            parts.append("Simulator, npm, and pnpm commands remove data directly and cannot be restored from the Trash.")
        } else if hasCommand {
            parts.append("Clean up \(selected.count) selected item(s) (\(sizeString)) using native cleanup commands? Items removed directly cannot be restored from the Trash.")
        } else {
            parts.append("Move \(selected.count) selected item(s) (\(sizeString)) to the Trash? You can restore them until you empty the Trash.")
        }
        return parts.joined(separator: " ")
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header / Search Bar
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                TextField(section.searchPlaceholder, text: viewModel.searchTextBinding(for: section))
                    .textFieldStyle(.plain)

                if !viewModel.searchText(for: section).isEmpty {
                    Button(action: { viewModel.searchTextBySection[section] = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .pointingHandCursor()
                }

                Spacer()

                Button {
                    Task {
                        await viewModel.scan(section: section, onAvailabilityChange: onAvailabilityChange)
                    }
                } label: {
                    Label(viewModel.isScanning(section) ? "Refreshing..." : "Refresh", systemImage: "arrow.clockwise")
                }
                .pointingHandCursor()
                .disabled(viewModel.isScanning(section) || viewModel.isCleaning || showingConfirmation || confirmedCleanup)
                .help("Rescan \(section.rawValue.lowercased())")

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

                if viewModel.hasScanned(section) {
                    Text(totalSizeText)
                        .foregroundColor(.secondary)
                        .font(.subheadline)
                }
            }
            .padding(10)
            .background(Color(NSColor.controlBackgroundColor).opacity(0.8))
            .cornerRadius(8)
            .padding()

            // Content
            ZStack {
                if viewModel.isScanning(section) && !viewModel.hasScanned(section) {
                    VStack(spacing: 16) {
                        ProgressView()
                        Text(section.scanningMessage)
                            .foregroundColor(.secondary)
                    }
                } else if visibleItems.isEmpty {
                    let query = viewModel.searchText(for: section)
                    VStack(spacing: 16) {
                        Image(systemName: section.iconName)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 56, height: 56)
                            .foregroundColor(.secondary.opacity(0.5))
                        Text(query.isEmpty ? section.emptyTitle : "No matches for '\(query)'")
                            .font(.title3)
                            .foregroundColor(.secondary)
                    }
                } else {
                    VStack(spacing: 0) {
                        if section == .wallpapers {
                            HStack(spacing: 12) {
                                Toggle("Select All", isOn: Binding(
                                    get: { allVisibleSelected },
                                    set: { $0 ? viewModel.selectAll(in: section) : viewModel.deselectAll(in: section) }
                                ))
                                .toggleStyle(CheckboxToggleStyle())
                                .pointingHandCursor()
                                .disabled(viewModel.isCleaning || viewModel.isScanning(section) || confirmedCleanup)

                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)

                            Divider()
                        }

                        ScrollView {
                            LazyVStack(spacing: 1) {
                                ForEach(visibleItems) { item in
                                    CleanupRowView(
                                        item: item,
                                        isSelected: selectedIDs.contains(item.id),
                                        toggleSelection: { viewModel.toggleSelection(for: item.id, in: section) }
                                    )
                                    .disabled(viewModel.isCleaning || confirmedCleanup)
                                    Divider().padding(.leading, 64)
                                }
                            }
                            .padding(.top, 8)
                        }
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
                VStack(alignment: .leading, spacing: 2) {
                    if selectedItems.isEmpty {
                        Text("\(visibleItems.count) item\(visibleItems.count == 1 ? "" : "s")")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    } else {
                        let sizeString = ByteCountFormatter.string(fromByteCount: viewModel.selectedSize(for: section), countStyle: .file)
                        Text("\(selectedItems.count) selected · \(sizeString)")
                            .font(.subheadline)
                    }

                    if !viewModel.progressMessage.isEmpty {
                        Text(viewModel.progressMessage)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                Spacer()

                Button("Select All") {
                    viewModel.selectAll(in: section)
                }
                .buttonStyle(.link)
                .keyboardShortcut("a", modifiers: .command)
                .pointingHandCursor()
                .disabled(visibleItems.isEmpty || allVisibleSelected || viewModel.isCleaning || viewModel.isScanning(section) || confirmedCleanup)

                Button("Deselect All") {
                    viewModel.deselectAll(in: section)
                }
                .buttonStyle(.link)
                .pointingHandCursor()
                .disabled(selectedIDs.isEmpty || viewModel.isCleaning || viewModel.isScanning(section) || confirmedCleanup)

                Button(action: {
                    showingConfirmation = true
                }) {
                    Text("Clean Up")
                        .frame(width: 100)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(.blue)
                .pointingHandCursor()
                .disabled(selectedIDs.isEmpty || viewModel.isCleaning || viewModel.isScanning(section) || confirmedCleanup)
            }
            .padding()
            .background(.ultraThinMaterial)
        }
        .task(id: section) {
            await viewModel.scanIfNeeded(section: section, onAvailabilityChange: onAvailabilityChange)
        }
        .sheet(isPresented: $showingConfirmation, onDismiss: {
            guard confirmedCleanup else { return }
            Task {
                defer { confirmedCleanup = false }
                await viewModel.cleanupSelected(in: section, onAvailabilityChange: onAvailabilityChange)
            }
        }) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Confirm Cleanup")
                    .font(.headline)
                Text(cleanupConfirmationMessage)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { showingConfirmation = false }
                        .keyboardShortcut(.cancelAction)
                    Button("Clean Up", role: .destructive) {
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
