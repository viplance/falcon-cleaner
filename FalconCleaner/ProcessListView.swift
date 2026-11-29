import SwiftUI
import AppKit

struct ProcessListView: View {
    @StateObject private var viewModel = ProcessListViewModel()
    @State private var showingKillConfirmation = false
    @State private var isWindowActive = false
    @State private var activityMonitorError: String?

    private var shouldAutoRefresh: Bool {
        isWindowActive && !showingKillConfirmation && !viewModel.isKilling
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header: search + sort
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                TextField("Search processes...", text: $viewModel.searchText)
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

                Menu {
                    ForEach(ProcessSortOption.allCases) { option in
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

                if viewModel.hasLoaded {
                    Text(viewModel.load.summary)
                        .foregroundColor(.secondary)
                        .font(.subheadline)
                }
            }
            .padding(10)
            .background(Color(NSColor.controlBackgroundColor).opacity(0.8))
            .cornerRadius(8)
            .padding()

#if APPSTORE
            HStack {
                Text("CPU updates after two samples. — means macOS has restricted access. Use Activity Monitor to force quit processes.")
                    .font(.callout)
                Spacer()
                Button("Open Activity Monitor") {
                    openActivityMonitor()
                }
                .pointingHandCursor()
            }
            .padding(.horizontal)
            .padding(.bottom)
#endif

            // Content
            ZStack {
                if viewModel.isLoading && !viewModel.hasLoaded {
                    VStack(spacing: 16) {
                        ProgressView()
                        Text("Reading running processes...")
                            .foregroundColor(.secondary)
                    }
                } else if let error = viewModel.errorMessage {
                    Text(error)
                        .foregroundColor(.secondary)
                        .padding()
                } else if viewModel.visibleProcesses.isEmpty {
                    VStack(spacing: 16) {
                        Image(systemName: "cpu")
                            .resizable()
                            .frame(width: 56, height: 56)
                            .foregroundColor(.secondary.opacity(0.5))
                        Text(viewModel.searchText.isEmpty ? "No processes found" : "No matches for '\(viewModel.searchText)'")
                            .font(.title3)
                            .foregroundColor(.secondary)
                    }
                } else {
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(viewModel.visibleProcesses) { process in
                                ProcessRowView(
                                    process: process,
                                    highlight: viewModel.sortOption,
                                    isSelected: viewModel.selectedProcesses.contains(process.pid),
                                    toggleSelection: { viewModel.toggleSelection(for: process.pid) }
                                )
                                Divider().padding(.leading, 56)
                            }
                        }
                        .padding(.top, 8)
                    }
                    .onHover { hovering in
                        viewModel.isHoveringList = hovering
                    }
                }
            }

            Spacer(minLength: 0)

            // Footer
            HStack {
                VStack(alignment: .leading, spacing: 2) {
#if APPSTORE
                    Text("\(viewModel.visibleProcesses.count) processes")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
#else
                    Text(viewModel.selectedProcesses.isEmpty
                         ? "\(viewModel.visibleProcesses.count) processes"
                         : "\(viewModel.selectedProcesses.count) selected")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
#endif

                    if viewModel.hasLoaded {
                        Text(shouldAutoRefresh && !viewModel.isHoveringList
                             ? "Live · refreshes automatically" : "Auto-refresh paused")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                Spacer()

#if !APPSTORE
                Button("Deselect All") {
                    viewModel.deselectAll()
                }
                .buttonStyle(.link)
                .pointingHandCursor()
                .disabled(viewModel.selectedProcesses.isEmpty || viewModel.isKilling)

                Button(action: { showingKillConfirmation = true }) {
                    Text("Kill")
                        .frame(width: 80)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(.red)
                .pointingHandCursor()
                .disabled(viewModel.selectedProcesses.isEmpty || viewModel.isKilling)
#endif
            }
            .padding()
            .background(.ultraThinMaterial)
        }
#if !APPSTORE
        .alert("Kill Processes", isPresented: $showingKillConfirmation) {
            Button("Cancel", role: .cancel) { }
            Button("Kill", role: .destructive) {
                Task { await viewModel.killSelected() }
            }
        } message: {
            Text("Force-quit \(viewModel.selectedProcesses.count) selected process(es)? Unsaved work in those processes will be lost. Root-owned processes will ask for your password.")
        }
#endif
        .alert("Could Not Open Activity Monitor", isPresented: Binding(
            get: { activityMonitorError != nil },
            set: { if !$0 { activityMonitorError = nil } }
        )) {
            Button("OK", role: .cancel) { activityMonitorError = nil }
        } message: {
            Text(activityMonitorError ?? "")
        }
        .background(WindowActivityObserver(isActive: $isWindowActive))
        .task(id: shouldAutoRefresh) {
            // Restart on activation and cancel polling when this window loses focus,
            // is minimized, or a destructive action/confirmation is in progress.
            guard shouldAutoRefresh else { return }
            // Each scan already takes ~1s (top -l 2), then we pause before the next.
            while !Task.isCancelled {
                // Pause updates while the pointer is over the list so rows don't
                // reorder out from under the cursor (keeps the info hint stable).
                if !viewModel.isHoveringList || !viewModel.hasLoaded {
                    await viewModel.refresh()
                }
                do {
                    try await Task.sleep(nanoseconds: 3_000_000_000)
                } catch {
                    return
                }
            }
        }
    }

    private func openActivityMonitor() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") else {
            activityMonitorError = "Activity Monitor could not be found. Open it from Applications → Utilities."
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error {
                Task { @MainActor in activityMonitorError = error.localizedDescription }
            }
        }
    }
}
