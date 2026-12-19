import SwiftUI

struct VisitRowView: View {
    let visit: VisitSnapshot
    let isSyncing: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    details
                    time
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    details
                    Spacer(minLength: 8)
                    time
                }
            }
            status
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.background, in: RoundedRectangle(cornerRadius: 18))
        .accessibilityElement(children: .combine)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(visit.shopName)
                .font(.headline)
                .foregroundStyle(.primary)
            Text(visit.outcome.title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var time: some View {
        Text(visit.createdAt, format: .dateTime.hour().minute())
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(.secondary)
    }

    private var status: some View {
        let title = isSyncing ? "Syncing" : visit.syncStatus.title
        let tint = isSyncing ? Color.blue : visit.syncStatus.tint
        return Label(title, systemImage: isSyncing ? "arrow.triangle.2.circlepath" : visit.syncStatus.symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(tint.opacity(0.16), in: Capsule())
            .accessibilityLabel("Sync status: \(title)")
    }
}
