import SwiftUI

struct RootView: View {
    private let highlights: [Highlight] = [
        Highlight(
            title: "Shared household board",
            detail: "Invite family with iCloud sharing.",
            symbol: "person.2.fill"
        ),
        Highlight(
            title: "Live Activity",
            detail: "See the current errand and the next two.",
            symbol: "bolt.fill"
        ),
        Highlight(
            title: "One-tap updates",
            detail: "Claim, start, finish, or snooze from the Lock Screen.",
            symbol: "hand.tap.fill"
        )
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(highlights) { highlight in
                            HighlightRow(highlight: highlight)
                        }
                    }
                    Text("Scaffold build. Household setup arrives in the next milestones.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Errand Pulse")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 56, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            Text("Errands that stay in view.")
                .font(.largeTitle.bold())
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Text("A shared household board for your Lock Screen and Dynamic Island.")
                .font(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct Highlight: Identifiable {
    var id: String { title }

    let title: String
    let detail: String
    let symbol: String
}

private struct HighlightRow: View {
    let highlight: Highlight

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: highlight.symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 32, height: 32)
                .background(
                    Color.accentColor.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(highlight.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(highlight.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            Color(.secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    RootView()
}
