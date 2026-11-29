import SwiftUI

struct ProcessRowView: View {
    let process: SystemProcess
    let highlight: ProcessSortOption
    let isSelected: Bool
    let toggleSelection: () -> Void

    // Highlight is based on per-core load (top's %CPU), which flags a process pegging a core.
    private var coreCPUColor: Color {
        switch process.coreCPU ?? 0 {
        case 80...: return .red
        case 40..<80: return .orange
        default: return .primary
        }
    }

    private var memoryText: String {
        process.memory.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .memory) } ?? "—"
    }

    var body: some View {
        HStack(spacing: 12) {
#if !APPSTORE
            Toggle("", isOn: Binding(
                get: { isSelected },
                set: { _ in toggleSelection() }
            ))
            .toggleStyle(CheckboxToggleStyle())
            .labelsHidden()
            .pointingHandCursor()
#endif

            if let icon = process.icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 32, height: 32)
            } else {
                Image(systemName: "gearshape.2.fill")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 24, height: 24)
                    .frame(width: 32, height: 32)
                    .foregroundColor(.secondary)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(process.name)
                        .font(.headline)
                        .lineLimit(1)

                    ProcessInfoHint(process: process)
                }
                Text("PID \(process.pid)\(process.isApp ? " · App" : "")")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()

            HStack(spacing: 20) {
                // CPU core — load on a single core (can exceed 100%); drives the highlight.
                VStack(alignment: .trailing, spacing: 2) {
                    Text(process.coreCPU.map { String(format: "%.1f%%", $0) } ?? "—")
                        .font(.subheadline)
                        .fontWeight(highlight == .cpu ? .bold : .medium)
                        .foregroundColor(coreCPUColor)
                    Text("CPU core")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(.secondary)
                }
                .frame(width: 70, alignment: .trailing)

                // CPU — share of the whole machine (normalized across all cores).
                VStack(alignment: .trailing, spacing: 2) {
                    Text(process.cpu.map { String(format: "%.1f%%", $0) } ?? "—")
                        .font(.subheadline)
                        .fontWeight(highlight == .cpu ? .bold : .medium)
                    Text("CPU")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(.secondary)
                }
                .frame(width: 60, alignment: .trailing)

                // Memory
                VStack(alignment: .trailing, spacing: 2) {
                    Text(memoryText)
                        .font(.subheadline)
                        .fontWeight(highlight == .memory ? .bold : .medium)
                    Text("Memory")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(.secondary)
                }
                .frame(width: 80, alignment: .trailing)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 12)
        .background(isSelected ? Color.accentColor.opacity(0.1) : Color.clear)
        .contentShape(Rectangle())
#if !APPSTORE
        .onTapGesture {
            toggleSelection()
        }
        .pointingHandCursor()
#endif
    }
}
