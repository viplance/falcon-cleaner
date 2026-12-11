import SwiftUI
import AppKit

struct CleanupRowView: View {
    let item: CleanupItem
    let isSelected: Bool
    let toggleSelection: () -> Void

    private var symbolColor: Color {
        switch item.symbolColorName {
        case "blue": return .blue
        case "orange": return .orange
        case "purple": return .purple
        case "teal": return .teal
        case "indigo": return .indigo
        case "brown": return .brown
        default: return .secondary
        }
    }

    private var badgeColor: Color {
        switch item.badgeTone {
        case .orange: return .orange
        case .blue: return .blue
        case .secondary: return .secondary
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Toggle("", isOn: Binding(
                get: { isSelected },
                set: { _ in toggleSelection() }
            ))
            .toggleStyle(CheckboxToggleStyle())
            .labelsHidden()
            .pointingHandCursor()

            Image(systemName: item.symbolName)
                .resizable()
                .scaledToFit()
                .frame(width: 24, height: 24)
                .frame(width: 40, height: 40)
                .foregroundColor(symbolColor)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(item.name)
                        .font(.headline)
                        .lineLimit(1)

                    CleanupInfoHint(item: item)
                }

                Text(item.subtitle)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
                    .font(.subheadline)
                    .fontWeight(.medium)

                if let badgeText = item.badgeText {
                    Text(badgeText)
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .background(badgeColor.opacity(0.15))
                        .foregroundColor(badgeColor)
                        .cornerRadius(4)
                }
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .background(isSelected ? Color.accentColor.opacity(0.1) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture {
            toggleSelection()
        }
        .pointingHandCursor()
        .contextMenu {
            if let revealURL = item.revealURL {
                Button("Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([revealURL])
                }
            }
        }
    }
}

private struct CleanupInfoHint: View {
    let item: CleanupItem
    @State private var isHovering = false

    var body: some View {
        Image(systemName: "info.circle")
            .font(.caption)
            .foregroundColor(isHovering ? .primary : .secondary)
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
            .popover(isPresented: $isHovering, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.details)
                        .font(.callout)
                        .frame(maxWidth: 320, alignment: .leading)

                    if let lastModified = item.lastModified {
                        Text("Last modified: \(DateFormatter.localizedString(from: lastModified, dateStyle: .medium, timeStyle: .none))")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    if let revealURL = item.revealURL {
                        Text(revealURL.path)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .frame(maxWidth: 320, alignment: .leading)
                    }
                }
                .padding(12)
                .fixedSize()
            }
    }
}
