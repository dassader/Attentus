import SwiftUI

struct HistoryEmptyState: View {
    let content: HistoryEmptyStateContent
    let showsClearSearch: Bool
    let showsResetRange: Bool
    let resetRange: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(content.title)
                .font(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if showsClearSearch {
                HStack(spacing: 8) {
                    Text("Press")
                        .foregroundStyle(.secondary)

                    HistoryKeyboardKeyLabel(title: "Esc")

                    Text("to reset the search input.")
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline)
                .padding(.top, 2)
            }

            if showsResetRange {
                HStack(spacing: 10) {
                    Button("Reset Range") {
                        resetRange()
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.top, 4)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08))
        )
    }
}

struct HistoryKeyboardKeyLabel: View {
    let title: String
    let systemImage: String?

    init(title: String, systemImage: String? = nil) {
        self.title = title
        self.systemImage = systemImage
    }

    var body: some View {
        HStack(spacing: 5) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
            }

            Text(title)
                .font(.caption.weight(.semibold))
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10))
        )
        .fixedSize(horizontal: true, vertical: false)
    }
}
